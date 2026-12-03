// Photo orders end to end on a device, plus the Manager's category switch and
// the forced-update screen. Same local emulators and seed as e2e_test.dart.
// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:integration_test/integration_test.dart';

import 'package:foodiebell/main.dart' as app;

import 'e2e_test.dart' hide main;

const _host = String.fromEnvironment('EMU_HOST', defaultValue: '10.0.2.2');
const _docs = 'http://$_host:8080/v1/projects/demo-quickmandi/databases/(default)/documents';

/// Stands in for the phone's camera.
class _FakeCamera extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) async {
    final f = File('${Directory.systemTemp.path}/list_${DateTime.now().microsecondsSinceEpoch}.png');
    await f.writeAsBytes(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
    return XFile(f.path);
  }
}

Future<Map<String, dynamic>> _send(String method, String url, [Object? body]) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, Uri.parse(url));
    req.headers.set('Authorization', 'Bearer owner');
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(body));
    }
    final text = await (await req.close()).transform(utf8.decoder).join();
    return text.trim().isEmpty ? {} : jsonDecode(text) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

Future<List<Map<String, dynamic>>> _all(String collection) async => ((await _send('GET', '$_docs/$collection'))['documents'] as List? ?? const []).cast();

Future<void> _until(WidgetTester tester, String what, Future<bool> Function() ok) async {
  final by = DateTime.now().add(const Duration(seconds: 40));
  while (!await ok()) {
    if (DateTime.now().isAfter(by)) throw TestFailure('Timed out waiting for: $what');
    await tester.pump(const Duration(milliseconds: 500));
  }
}

Future<void> _dismissPopup(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  if (find.text('Later').hitTestable().evaluate().isNotEmpty) await tapWhenReady(tester, find.text('Later').hitTestable());
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('photo order end to end', (tester) async {
    ImagePickerPlatform.instance = _FakeCamera();
    app.main();
    await tester.pump(const Duration(seconds: 1));
    final original = FlutterError.onError;
    final errors = <String>{};
    FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
    try {
      await _run(tester);
    } catch (e, st) {
      // ignore: avoid_print
      print('E2E FAILED: $e\n${st.toString().split('\n').where((l) => l.contains('photo_order_test')).take(3).join('\n')}');
      rethrow;
    } finally {
      // ignore: avoid_print
      print('E2E PROBLEMS: ${errors.length}\n${errors.map((e) => ' ! $e').join('\n')}');
      FlutterError.onError = original;
    }
    expect(errors, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 20)));
}

Future<void> _run(WidgetTester tester) async {
  await tapWhenReady(tester, find.textContaining('E2E Town').hitTestable());

  // Customer sends photos.
  await logIn(tester, '9000000004', 'Customer');
  go('/user/search');
  await tester.pump(const Duration(seconds: 3));
  expect(find.text('Trending'), findsNothing);
  expect(find.textContaining('Biryani'), findsNothing);
  step('Search: empty when there is nothing trending or recent');
  Future<void> sendPhotos() async {
    go('/user/vendor/e2e_k');
    await tester.pump(const Duration(seconds: 2));
    await swipeTo(tester, find.text('Order via Photo'));
    await tapWhenReady(tester, find.text('Order via Photo').hitTestable());
    await tapWhenReady(tester, find.byIcon(Icons.add_a_photo_outlined).hitTestable());
    await tapWhenReady(tester, find.text('Camera').hitTestable());
    await tapWhenReady(tester, find.text('Choose a delivery address').hitTestable());
    await tapWhenReady(tester, find.text('2 Home Street').hitTestable());
    await tapWhenReady(tester, find.text('Send to vendor').hitTestable());
  }

  await sendPhotos();
  await pumpUntil(tester, find.textContaining('Waiting for E2E Kirana'), what: 'the waiting screen');
  final requestId = (await _all('list_order_requests')).single['name'].toString().split('/').last;
  step('Customer: photo sent to the shop');
  await _until(tester, 'a notification to the shop', () async => (await _all('personal_notifications')).any((n) => jsonEncode(n).contains(requestId)));
  step('Shop: alerted about the photo order');
  await logOut(tester, 'Customer');

  // Shop sends a price.
  await logIn(tester, '9000000005', 'Vendor');
  await _dismissPopup(tester);
  go('/vendor/notifications');
  await tapWhenReady(tester, find.text('New photo order').hitTestable(), what: 'the photo order alert');
  await pumpUntil(tester, find.text('Send price').hitTestable());
  step('Shop: sees the photo request');
  await tapWhenReady(tester, find.text('Send price').hitTestable());
  await tester.enterText(find.byType(EditableText).last, '120');
  await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Send price').hitTestable().last);
  await _until(tester, 'quoted', () async => (await emulatorDoc('list_order_requests/$requestId'))['status']?['stringValue'] == 'quoted');
  step('Shop: price sent (server adds delivery and platform fee)');
  await logOut(tester, 'Vendor');

  // Customer pays.
  await logIn(tester, '9000000004', 'Customer');
  go('/user/notifications');
  await tapWhenReady(tester, find.text('Your photo order has a price').hitTestable(), what: 'the price alert');
  await pumpUntil(tester, find.text('Amount to pay'));
  step('Customer: alerted about the price; tapping it opens the order');
  await pumpUntil(tester, find.text('Platform fee'));
  step('Customer: sees the price, delivery fee and platform fee');
  await pumpUntil(tester, find.byKey(const Key('shopUpiId')), what: 'the shop\'s UPI ID');
  step('Customer: sees the shop\'s UPI ID');
  await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Pay ₹145').hitTestable());
  await tapWhenReady(tester, find.textContaining('I have paid ₹').hitTestable());
  await _until(tester, 'paid', () async => (await emulatorDoc('list_order_requests/$requestId'))['status']?['stringValue'] == 'paid');
  step('Customer: said they paid');
  await logOut(tester, 'Customer');

  // Shop confirms with a receipt photo.
  await logIn(tester, '9000000005', 'Vendor');
  await _dismissPopup(tester);
  go('/vendor/notifications');
  await tapWhenReady(tester, find.text('Photo order paid').hitTestable(), what: 'the paid alert');
  step('Shop: alerted that the customer paid; tapping it opens photo orders');
  await tapWhenReady(tester, find.textContaining('Money received').hitTestable());
  await tapWhenReady(tester, find.text('Camera').hitTestable());
  await _until(tester, 'accepted', () async => (await emulatorDoc('list_order_requests/$requestId'))['status']?['stringValue'] == 'accepted');
  final orderId = (await emulatorDoc('list_order_requests/$requestId'))['orderId']!['stringValue'] as String;
  expect((await emulatorDoc('orders/$orderId'))['status']?['stringValue'], 'vendorAccepted');
  step('Shop: confirmed with a receipt; the request became order $orderId');
  await sweep(tester, 'Vendor photo', ['/vendor/order/$orderId', '/vendor/order/$orderId/handover']);
  await logOut(tester, 'Vendor');

  // Driver delivers (paid by UPI: no cash step).
  await logIn(tester, '9000000003', 'Driver');
  await _dismissPopup(tester);
  await swipeTo(tester, find.text('View & Accept'));
  await tapWhenReady(tester, find.text('View & Accept').hitTestable());
  await tapWhenReady(tester, find.text('Accept order'));
  await tapWhenReady(tester, find.text('Arrived at Vendor'));
  final button = find.widgetWithText(ElevatedButton, 'Confirm pickup');
  await pumpUntil(tester, button);
  await tester.enterText(find.byType(EditableText).first, (await emulatorDoc('orders/$orderId/codes/handover'))['code']!['stringValue'] as String);
  await tapWhenReady(tester, button.hitTestable());
  await waitStatus(tester, orderId, 'pickedUp');
  await tapWhenReady(tester, find.text('Arrived at Customer'));
  final deliver = find.widgetWithText(ElevatedButton, 'Mark Delivered');
  await pumpUntil(tester, deliver);
  await tester.enterText(find.byType(EditableText).first, (await emulatorDoc('orders/$orderId/codes/delivery'))['code']!['stringValue'] as String);
  await tapWhenReady(tester, deliver.hitTestable());
  await waitStatus(tester, orderId, 'delivered');
  step('Driver: photo order delivered');
  await tester.pump(const Duration(seconds: 2));
  await logOut(tester, 'Driver');

  // Customer sees it delivered; a second request is cancelled.
  await logIn(tester, '9000000004', 'Customer');
  await sweep(tester, 'Customer photo', ['/user/order/$orderId', '/user/orders', '/user/list-order/$requestId']);
  await sendPhotos();
  await tapWhenReady(tester, find.text('Cancel request').hitTestable());
  await _until(tester, 'cancelled', () async => (await _all('list_order_requests')).any((r) => r['fields']['status']['stringValue'] == 'cancelled'));
  step('Customer: cancelled a photo request');
  await sendPhotos();
  await pumpUntil(tester, find.textContaining('Waiting for E2E Kirana'));
  await logOut(tester, 'Customer');
  await logIn(tester, '9000000005', 'Vendor');
  await _dismissPopup(tester);
  go('/vendor/orders');
  await tapWhenReady(tester, find.textContaining('Photo').hitTestable());
  await tapWhenReady(tester, find.text('Decline').hitTestable());
  await _until(tester, 'rejected', () async => (await _all('list_order_requests')).any((r) => r['fields']['status']['stringValue'] == 'rejected'));
  step('Shop: declined a photo request');
  go('/vendor/catalogue');
  await pumpUntil(tester, find.text('Rice'));
  expect(find.text('Rice'), findsOneWidget);
  expect(find.text('Add Product'), findsNothing);
  expect(find.textContaining('Global Catalogue'), findsNothing);
  expect(find.byTooltip('More options'), findsNothing);
  step('Shop: a kirana shop sees its products but can\'t add any');
  await logOut(tester, 'Vendor');

  // Manager switches Kirana off and on.
  await logIn(tester, '9000000001', 'Manager');
  go('/manager/categories');
  await tapWhenReady(tester, find.byKey(const Key('category_kirana')).hitTestable());
  await tapWhenReady(tester, find.byKey(const Key('confirmTurnOff')).hitTestable());
  await _until(tester, 'kirana off', () async => jsonEncode((await emulatorDoc('territories/e2e_t'))['disabledCategoryIds'] ?? '').contains('kirana'));
  step('Manager: turned Kirana off in the territory');
  await logOut(tester, 'Manager');
  await logIn(tester, '9000000004', 'Customer');
  go('/user/home');
  await pumpUntil(tester, find.text('E2E Tiffins'));
  expect(find.text('E2E Kirana').hitTestable(), findsNothing);
  step('Customer: the Kirana shop is gone from Home');
  await logOut(tester, 'Customer');
  await logIn(tester, '9000000001', 'Manager');
  go('/manager/categories');
  await tester.pump(const Duration(seconds: 2));
  await tapWhenReady(tester, find.byKey(const Key('category_kirana')).hitTestable());
  await _until(tester, 'kirana on', () async => !jsonEncode((await emulatorDoc('territories/e2e_t'))['disabledCategoryIds'] ?? '').contains('kirana'));
  step('Manager: turned Kirana back on');

  // Forced update.
  await _send('PATCH', '$_docs/app_config/app_version', {
    'fields': {'minimumBuild': {'mapValue': {'fields': {'android': {'integerValue': '9999'}}}}},
  });
  await pumpUntil(tester, find.text('Update required'));
  expect(find.byKey(const Key('updateNow')), findsOneWidget);
  step('Forced update: an old build sees the update screen with the Play button');
  await _send('DELETE', '$_docs/app_config/app_version');
  await tester.pump(const Duration(seconds: 3));
  await pumpUntil(tester, find.byKey(const Key('category_kirana'), skipOffstage: false), what: 'the app back after the minimum is removed');
  step('Forced update: removing the minimum lets people back in');
}
