import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/personal_notification.dart';

/// Written by the `onOrderStatusChange` Cloud Function — this app only ever
/// reads and deletes from it, never writes a new one itself.
const personalNotificationsCollectionPath = 'personal_notifications';

CollectionReference<Map<String, dynamic>> get personalNotificationsCollection =>
    FirebaseFirestore.instance.collection(personalNotificationsCollectionPath);

PersonalNotification? _fromDoc(
  QueryDocumentSnapshot<Map<String, dynamic>> doc,
) {
  final data = doc.data();
  final recipientId = data['recipientId'] as String?;
  final title = data['title'] as String?;
  if (recipientId == null || title == null) return null;
  return PersonalNotification(
    id: doc.id,
    recipientId: recipientId,
    title: title,
    body: data['body'] as String? ?? '',
    orderId: data['orderId'] as String?,
    type: data['type'] as String?,
    requestId: data['requestId'] as String?,
    createdAt: (data['createdAt'] as Timestamp?)?.toDate(),
  );
}

/// Every personal notification for [accountId], newest first — feeds every
/// role's Notifications screen (`notification_wall.dart`). A `family`
/// provider since each role watches their own account's id, not a fixed one.
///
/// Self-healing (2026-11-17): a Vendor saw pushes arrive but their
/// Notifications screen didn't update. The stream used to live for the
/// whole session, so one failure (say, a permission error from a sign-in
/// token that didn't carry the account's role yet) left it dead until the
/// app restarted. Now it's dropped when no screen watches it, and after a
/// failure it refreshes the sign-in token and listens again.
final firestorePersonalNotificationsProvider = StreamProvider.autoDispose
    .family<List<PersonalNotification>, String>((ref, accountId) {
      Timer? retry;
      ref.onDispose(() => retry?.cancel());
      return personalNotificationsCollection
          .where('recipientId', isEqualTo: accountId)
          .orderBy('createdAt', descending: true)
          .limit(100)
          .snapshots()
          .map(
            (snap) => snap.docs
                .map(_fromDoc)
                .whereType<PersonalNotification>()
                .toList(),
          )
          .handleError((Object e, StackTrace st) {
            debugPrint('personal notifications ($accountId) failed: $e');
            retry ??= Timer(const Duration(seconds: 4), () async {
              try {
                await FirebaseAuth.instance.currentUser?.getIdToken(true);
              } catch (_) {}
              ref.invalidateSelf();
            });
            Error.throwWithStackTrace(e, st);
          });
    });

/// Deletes one recipient's own notification (`notification_wall.dart`'s
/// delete button) — only ever their own doc, so this can never remove
/// anyone else's copy of the same event.
Future<void> deletePersonalNotification(String id) =>
    personalNotificationsCollection.doc(id).delete();

/// Deletes every personal notification of [accountId] ("Delete all" on the
/// Notifications screen) — all of them, not only the newest 100 the wall
/// shows, a few hundred per batch. Only the recipient's own docs, which the
/// rules let them delete.
Future<int> deleteAllPersonalNotifications(String accountId) async {
  var deleted = 0;
  while (true) {
    final page = await personalNotificationsCollection.where('recipientId', isEqualTo: accountId).limit(300).get();
    if (page.docs.isEmpty) return deleted;
    final batch = FirebaseFirestore.instance.batch();
    for (final d in page.docs) {
      batch.delete(d.reference);
    }
    await batch.commit();
    deleted += page.docs.length;
    if (page.docs.length < 300) return deleted;
  }
}
