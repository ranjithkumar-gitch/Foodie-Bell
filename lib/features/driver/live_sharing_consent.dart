import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_colors.dart';
import 'driver_location_tracker.dart';

/// The Driver's own choice about sharing their live location with the
/// customer during a delivery (2026-12-03): null until asked, then true or
/// false, kept on this phone per Driver. Nothing is shared without a yes
/// (the Privacy Policy promises to ask first).
class LiveSharingConsent extends StateNotifier<bool?> {
  LiveSharingConsent(this._driverId) : super(null) {
    _load();
  }

  final String? _driverId;
  bool _chosen = false;
  String get _key => 'live_sharing_consent_$_driverId';

  Future<void> _load() async {
    if (_driverId == null) return;
    try {
      final saved = (await SharedPreferences.getInstance()).getBool(_key);
      if (mounted && !_chosen) state = saved;
    } catch (_) {
      // Unreadable: stays "not asked", so nothing is shared.
    }
  }

  Future<void> set(bool value) async {
    if (_driverId == null) return;
    _chosen = true;
    state = value;
    try {
      await (await SharedPreferences.getInstance()).setBool(_key, value);
    } catch (_) {
      // Applies for this session; asked again next time.
    }
  }
}

final liveSharingConsentProvider = StateNotifierProvider<LiveSharingConsent, bool?>(
  (ref) => LiveSharingConsent(ref.watch(trackedDriverIdProvider)),
);

/// Driver Home: asks once, then stays as a switch so the choice can be
/// changed at any time.
class LiveSharingCard extends ConsumerWidget {
  const LiveSharingCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = context.colors;
    final choice = ref.watch(liveSharingConsentProvider);
    void choose(bool v) => ref.read(liveSharingConsentProvider.notifier).set(v);
    return Material(
      key: const Key('liveSharingCard'),
      color: palette.surface,
      borderRadius: BorderRadius.circular(16),
      child: choice != null
          ? SwitchListTile(
              value: choice,
              onChanged: choose,
              title: const Text('Share live location'),
              subtitle: const Text('Only during a delivery, while this app is open'),
            )
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Share your live location during deliveries?', style: TextStyle(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 4),
                  Text(
                    'The customer sees you on the map while you deliver their order. It stops when the delivery ends or you leave the app.',
                    style: TextStyle(color: palette.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: () => choose(false), child: const Text('Not now')),
                      TextButton(key: const Key('allowLiveSharing'), onPressed: () => choose(true), child: const Text('Allow')),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
