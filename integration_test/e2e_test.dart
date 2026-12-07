// End-to-end test on an Android device/emulator, through the real UI, from
// OTP login to logout for every app role, against the local Firebase
// Emulator Suite — never the real project. See integration_test/README.md.
//
// One continuous session (the app connects to the emulators once per
// launch): customer orders → vendor accepts → driver delivers with the
// pickup and delivery codes → Manager sees the day's settlement →
// customer sees the order delivered. Each role logs in with an OTP read
// from the Auth emulator and logs out at the end of its part.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pin_code_fields/pin_code_fields.dart';

import 'package:foodiebell/core/dev/firebase_target.dart';
import 'package:foodiebell/core/router/app_router.dart';
import 'package:foodiebell/data/models/order.dart';
import 'package:foodiebell/data/providers/firestore_orders_provider.dart';
import 'package:foodiebell/features/user/orders/order_invoice_pdf.dart';
import 'package:foodiebell/features/vendor/orders/vendor_cancellation_sheets.dart';
import 'package:foodiebell/main.dart' as app;
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _host = String.fromEnvironment('EMU_HOST', defaultValue: '10.0.2.2');
const _authPort = int.fromEnvironment('EMU_AUTH_PORT', defaultValue: 9099);
const _firestorePort = int.fromEnvironment('EMU_FS_PORT', defaultValue: 8080);
// The app runs emulator builds as the `demo-quickmandi` project (Phase I.8
// Batch 1.1, lib/core/dev/firebase_target.dart), so its emulator data lives
// there. Start the emulators with `--project demo-quickmandi` and run with
// `--dart-define=FIREBASE_TARGET=emulator --dart-define=EMU_HOST=10.0.2.2`.
const _project = String.fromEnvironment('EMU_PROJECT', defaultValue: emulatorProjectId);

final _steps = <String>[];

/// Records a step that passed (printed at the end as the run's evidence).
void step(String s) {
  _steps.add(s);
  // ignore: avoid_print
  print('E2E STEP OK: $s');
}

/// Pumps until [finder] matches (or fails after [timeout]).
Future<void> pumpUntil(WidgetTester tester, Finder finder, {Duration timeout = const Duration(seconds: 60), String? what, bool gone = false}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty != gone) return;
  }
  // Show what is on screen, so a failure says where the app actually is.
  final texts = <String>{
    for (final e in find.byType(Text).evaluate())
      if ((e.widget as Text).data case final d? when d.trim().isNotEmpty) d.trim(),
  }.take(40).join(' | ');
  throw TestFailure('Timed out waiting for ${what ?? finder.toString()}. On screen: $texts');
}

Future<void> tapWhenReady(WidgetTester tester, Finder finder, {String? what, Duration timeout = const Duration(seconds: 60)}) async {
  await pumpUntil(tester, finder, what: what, timeout: timeout);
  // Let a sheet, dialog or page finish sliding in, then find it again.
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  await pumpUntil(tester, finder, what: what, timeout: timeout);
  await tester.ensureVisible(finder.first);
  await tester.pump(const Duration(milliseconds: 300));
  await pumpUntil(tester, finder, what: what, timeout: timeout);
  await tester.tap(finder.first, warnIfMissed: false);
  await tester.pump(const Duration(milliseconds: 600));
}

/// Swipes up the middle of the screen, as a finger would, until [finder] shows.
Future<void> swipeTo(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 25; i++) {
    for (var j = 0; j < 4; j++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    if (finder.hitTestable().evaluate().isNotEmpty) return;
    final size = tester.view.physicalSize / tester.view.devicePixelRatio;
    await tester.dragFrom(Offset(size.width / 2, size.height * 0.65), const Offset(0, -220));
  }
  await pumpUntil(tester, finder.hitTestable(), timeout: const Duration(seconds: 2));
}

final _errors = <String>[];
String _where = 'start';

void go(String path) {
  _where = path;
  final context = find.byType(Scaffold, skipOffstage: false).evaluate().first;
  ProviderScope.containerOf(context).read(appRouterProvider).go(path);
}

/// Opens every screen in [paths]; any exception, red error box or endless
/// spinner is recorded (the run carries on so all problems are listed).
Future<void> sweep(WidgetTester tester, String who, List<String> paths) async {
  for (final p in paths) {
    final before = _errors.length;
    go(p);
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    if (find.byType(ErrorWidget).evaluate().isNotEmpty) _errors.add('$who $p: red error box');
    if (find.byType(CircularProgressIndicator).hitTestable().evaluate().isNotEmpty) _errors.add('$who $p: still loading after 4 s');
    final text = <String>{
      for (final e in find.byType(Text).hitTestable().evaluate())
        if ((e.widget as Text).data case final d? when d.trim().isNotEmpty) d.trim(),
    };
    for (final t in text) {
      if (RegExp(r'Exception|\[cloud_|permission-denied|Page Not Found|\bnull\b|something went wrong', caseSensitive: false).hasMatch(t)) _errors.add('$who $p: shows "$t"');
    }
    // Search is empty on purpose when nothing is trending or recent.
    if (text.isEmpty && p != '/user/search') _errors.add('$who $p: blank screen');
    // ignore: avoid_print
    print('E2E SCREEN $who $p ${_errors.length == before ? 'OK' : 'PROBLEM'} :: ${text.take(9).join(' | ')}');
  }
  step('$who: opened ${paths.length} screens');
}

Future<dynamic> _getJson(String url, {Map<String, String> headers = const {}}) async {
  final client = HttpClient();
  try {
    final req = await client.getUrl(Uri.parse(url));
    headers.forEach(req.headers.set);
    return jsonDecode(await (await req.close()).transform(utf8.decoder).join());
  } finally {
    client.close();
  }
}

/// The latest code the Auth emulator "sent" to [phone] (no real SMS).
Future<String> latestOtp(String phone) async {
  // The emulator may list the code a moment after the app asks for it.
  var codes = const [];
  for (var i = 0; i < 20 && codes.isEmpty; i++) {
    final body = await _getJson('http://$_host:$_authPort/emulator/v1/projects/$_project/verificationCodes');
    codes = (body['verificationCodes'] as List? ?? const []).where((c) => c['phoneNumber'] == phone).toList();
    if (codes.isEmpty) await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  if (codes.isEmpty) throw TestFailure('No OTP was sent to $phone');
  return codes.last['code'] as String;
}

/// Reads a Firestore document from the emulator as admin (test-only
/// `Bearer owner`), e.g. an order's pickup/delivery code that the vendor
/// and the customer would read out to the driver.
Future<Map<String, dynamic>> emulatorDoc(String path) async {
  final body = await _getJson(
    'http://$_host:$_firestorePort/v1/projects/$_project/databases/(default)/documents/$path',
    headers: {'Authorization': 'Bearer owner'},
  ) as Map<String, dynamic>;
  return (body['fields'] as Map<String, dynamic>?) ?? const {};
}


/// The test Manager's orders switch, set in the emulator.
Future<void> setOrdersPaused(bool paused) async {
  final client = HttpClient();
  try {
    final req = await client.patchUrl(Uri.parse('http://$_host:$_firestorePort/v1/projects/$_project/databases/(default)/documents/managers/e2e_mg?updateMask.fieldPaths=ordersPaused'));
    req.headers.set('Authorization', 'Bearer owner');
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'fields': {'ordersPaused': {'booleanValue': paused}}}));
    await (await req.close()).drain<void>();
  } finally {
    client.close();
  }
}

/// The test customer's order (the emulator starts empty, so it is the only one).
Future<String> customerOrderId(String userId) async {
  final body = await _getJson(
    'http://$_host:$_firestorePort/v1/projects/$_project/databases/(default)/documents/orders?pageSize=50',
    headers: {'Authorization': 'Bearer owner'},
  ) as Map<String, dynamic>;
  for (final d in (body['documents'] as List? ?? const [])) {
    if (d['fields']?['userId']?['stringValue'] == userId) return (d['name'] as String).split('/').last;
  }
  throw TestFailure('No order found for $userId: ${jsonEncode(body).substring(0, 200)}');
}

/// Taps [button] until [orderId] reaches [status] (at most 3 taps).
Future<void> statusAfterTaps(WidgetTester tester, String orderId, String status, Finder button, String what) async {
  for (var attempt = 1; attempt <= 3; attempt++) {
    await tapWhenReady(tester, button, what: what);
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (DateTime.now().isBefore(deadline)) {
      if ((await emulatorDoc('orders/$orderId'))['status']?['stringValue'] == status) return;
      await tester.pump(const Duration(milliseconds: 500));
    }
  }
  throw TestFailure('Order $orderId did not reach $status after 3 taps of $what');
}

/// From the login screen: enters [digits], sends the OTP, reads it from the
/// emulator and types it in.
Future<void> logIn(WidgetTester tester, String digits, String who) async {
  // A signed-out person starts on the guest Home; staff log out to login.
  final ready = DateTime.now().add(const Duration(seconds: 30));
  while (find.text('Send OTP').evaluate().isEmpty && find.byKey(const Key('homeProfileButton')).evaluate().isEmpty && DateTime.now().isBefore(ready)) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  await tester.pump(const Duration(seconds: 3));
  if (find.text('Send OTP').evaluate().isEmpty) go(who.startsWith('Customer') ? '/user/profile' : '/auth/login');
  await pumpUntil(tester, find.text('Send OTP'), what: 'the login screen');
  await tester.enterText(find.byType(EditableText).first, digits);
  await tester.pump();
  await tapWhenReady(tester, find.text('Send OTP'));
  // The emulator's link to the local Auth emulator sometimes drops a send
  // ("Software caused connection abort", 2026-12-07): press Send OTP again once.
  final sent = DateTime.now().add(const Duration(seconds: 20));
  while (find.byType(PinCodeTextField).evaluate().isEmpty && find.text('Verification failed. Please try again.').evaluate().isEmpty && DateTime.now().isBefore(sent)) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  if (find.text('Verification failed. Please try again.').evaluate().isNotEmpty) {
    debugPrint('E2E NOTE: $who: sending the code failed once; trying again');
    await tapWhenReady(tester, find.text('Send OTP'));
  }
  await pumpUntil(tester, find.byType(PinCodeTextField), what: 'the OTP screen');
  await tester.pump(const Duration(seconds: 1));
  final code = await latestOtp('+91$digits');
  await tester.enterText(find.descendant(of: find.byType(PinCodeTextField), matching: find.byType(EditableText)).first, code);
  await tester.pump();
  // The code is checked only when Verify is tapped (2026-12-07).
  await tapWhenReady(tester, find.byKey(const Key('otpVerifyButton')));
  final done = DateTime.now().add(const Duration(seconds: 45));
  while (find.byType(PinCodeTextField).evaluate().isNotEmpty) {
    if (DateTime.now().isAfter(done)) throw TestFailure('$who: still on the OTP screen 45 s after entering the code');
    await tester.pump(const Duration(milliseconds: 250));
  }
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
  step('$who: logged in with OTP');
}

Future<Order> deliveredOrder(WidgetTester tester, String id) async {
  final container = ProviderScope.containerOf(find.byType(Scaffold).evaluate().first);
  return container.read(orderByIdProvider(id)).requireValue!;
}

/// Profile → Log Out → confirm; ends back on the login screen.
Future<void> logOut(WidgetTester tester, String who) async {
  // Customers open Profile from the Home avatar; Managers from the side menu.
  if (who.startsWith('Customer')) {
    go('/user/home');
    await tester.pump(const Duration(seconds: 2));
    await tapWhenReady(tester, find.byKey(const Key('homeProfileButton')), what: 'the Home profile button');
  } else {
    go('/${who.toLowerCase()}/profile');
  }
  // Profile screens are long lists: scroll the item into view first.
  await tester.pump(const Duration(seconds: 1));
  await swipeTo(tester, find.text('Log Out'));
  await tapWhenReady(tester, find.text('Log Out'), what: '$who log-out item');
  await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Log out').hitTestable(), what: 'the log-out confirmation');
  if (who.startsWith('Customer')) {
    await pumpUntil(tester, find.byKey(const Key('homeProfileButton')).hitTestable(), what: 'guest Home after logging out');
  } else {
    await pumpUntil(tester, find.text('Send OTP'), what: 'the login screen after logging out');
  }
  step('$who: logged out');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('every role, OTP login to logout: order → accept → deliver → settle', (tester) async {
    app.main();
    await tester.pump(const Duration(seconds: 1));
    final original = FlutterError.onError;
    FlutterError.onError = (d) => _errors.add('$_where: ${d.exceptionAsString().split('\n').first}');
    try {
      await _run(tester);
    } catch (e, st) {
      // ignore: avoid_print
      print('E2E FAILED: $e\n${st.toString().split('\n').where((l) => l.contains('e2e_test')).take(4).join('\n')}');
      rethrow;
    } finally {
      // ignore: avoid_print
      print('E2E PROBLEMS: ${_errors.toSet().length}\n${_errors.toSet().map((s) => ' ! $s').join('\n')}');
      // ignore: avoid_print
      print('E2E SUMMARY: ${_steps.length} steps passed\n${_steps.map((s) => ' - $s').join('\n')}');
      FlutterError.onError = original;
    }
    expect(_errors.toSet(), isEmpty);
  }, timeout: const Timeout(Duration(minutes: 30)));
}

Future<void> _run(WidgetTester tester) async {

    // ---------------------------------------------------- guest browses
    await tapWhenReady(tester, find.textContaining('E2E Town').hitTestable(), what: 'the town list a new customer sees first');
    await pumpUntil(tester, find.text('E2E Tiffins').hitTestable(), what: 'the shop on guest Home');
    step('Guest: picked a town and sees its shop without signing in');
    await sweep(tester, 'Guest', ['/user/home', '/user/vendor/e2e_v', '/user/cart', '/user/search', '/user/help', '/legal/privacy', '/legal/terms', '/user/home']);

    // ---------------------------------------------------- customer orders
    await logIn(tester, '9000000004', 'Customer');
    await tester.pump(const Duration(seconds: 2));
    go('/user/home');
    await tapWhenReady(tester, find.text('E2E Tiffins'), what: 'the shop on Home');
    step('Customer: sees the territory shop on Home');
    await pumpUntil(tester, find.text('ADD'));
    expect(find.text('Order via Photo', skipOffstage: false), findsNothing);
    step('Customer: a food shop offers no photo order');
    await tapWhenReady(tester, find.text('ADD'), what: 'an ADD button');
    await tapWhenReady(tester, find.text('View Cart'));
    await tapWhenReady(tester, find.text('Proceed to Checkout'));
    await tapWhenReady(tester, find.text('Deliver Here'), what: 'the address step');
    await pumpUntil(tester, find.text('Platform fee'), what: 'the platform fee line at checkout');
    step('Customer: checkout shows the server quote with the platform fee');
    expect(find.text('Cash on Delivery'), findsNothing);
    step('Customer: checkout offers UPI only, no cash on delivery');
    await tapWhenReady(tester, find.textContaining('Place Order'));
    await pumpUntil(tester, find.textContaining('Platform fee'), what: 'the platform fee on the order-placed screen');
    step('Customer: order placed (UPI only); fee shown with the total');
    final orderId = await customerOrderId('e2e_c1');
    final order = await emulatorDoc('orders/$orderId');
    final total = order['total']?['doubleValue'] ?? order['total']?['integerValue'];
    expect(order['status']?['stringValue'], 'placed');
    step('Server: order $orderId stored, status placed, total ₹$total');
    await tapWhenReady(tester, find.text('Back to Home'));
    await sweep(tester, 'Customer', ['/user/home', '/user/orders', '/user/cart', '/user/profile', '/user/profile/edit', '/user/addresses', '/user/search', '/user/notifications', '/user/wallet', '/user/transactions', '/user/help', '/user/vendor/e2e_v', '/user/vendor/e2e_v/reviews', '/user/order/$orderId', '/user/order/$orderId/chat', '/legal/privacy', '/legal/terms']);
    await logOut(tester, 'Customer');

    // ---------------------------------------------------- vendor accepts
    await logIn(tester, '9000000002', 'Vendor');
    // The dashboard's "new order waiting" card opens the order queue.
    // The app pops up "New order!" over the dashboard.
    await tapWhenReady(tester, find.text('View order').hitTestable(), what: 'the new-order pop-up');
    step('Vendor: new-order pop-up shown');
    await tapWhenReady(tester, find.text('Money received?').hitTestable(), what: 'Money received? on the new order');
    await tapWhenReady(tester, find.text('Yes, received').hitTestable());
    step('Vendor: confirmed the UPI money arrived');
    await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Accept').hitTestable(), what: 'Accept on the new order');
    final availability = find.byType(AvailabilityConfirmSheet);
    await tapWhenReady(tester, find.descendant(of: availability, matching: find.byType(CheckboxListTile)), what: 'the "I have every item" tick box');
    await statusAfterTaps(tester, orderId, 'vendorAccepted', find.descendant(of: availability, matching: find.byType(ElevatedButton)), 'Accept after confirming the items');
    step('Vendor: accepted the order (server status vendorAccepted)');
    go('/vendor/orders?tab=photo');
    await pumpUntil(tester, find.text('History').hitTestable());
    expect(find.textContaining('Photo orders'), findsNothing);
    step('Vendor: a food shop has no photo orders tab');
    go('/vendor/catalogue');
    await pumpUntil(tester, find.text('Add Product').hitTestable());
    go('/vendor/catalogue/product/add');
    await pumpUntil(tester, find.byType(DropdownButtonFormField<String>), what: 'the sub-category list');
    step('Vendor: a food shop can add products, with a sub-category from the admin list');
    await sweep(tester, 'Vendor', ['/vendor/dashboard', '/vendor/orders', '/vendor/catalogue', '/vendor/profile', '/vendor/profile/edit', '/vendor/profile/hours', '/vendor/profile/upi', '/vendor/profile/documents', '/vendor/catalogue/product/add', '/vendor/catalogue/global', '/vendor/earnings', '/vendor/settlement-payments', '/vendor/refunds', '/vendor/reviews', '/vendor/promotions', '/vendor/notifications', '/vendor/help', '/vendor/order/$orderId', '/vendor/order/$orderId/handover', '/legal/privacy?role=vendor', '/legal/terms?role=vendor']);
    await logOut(tester, 'Vendor');

    // ------------------------------------- driver claims and delivers
    await logIn(tester, '9000000003', 'Driver');
    await tapWhenReady(tester, find.text('Later').hitTestable(), what: 'the driver new-order pop-up');
    step('Driver: new-order pop-up shown');
    await tapWhenReady(tester, find.byKey(const Key('allowLiveSharing')).hitTestable(), what: 'the live location question');
    final answered = DateTime.now().add(const Duration(seconds: 10));
    while (find.byKey(const Key('allowLiveSharing')).evaluate().isNotEmpty) {
      if (DateTime.now().isAfter(answered)) throw TestFailure('The live location question did not go away after Allow');
      await tester.pump(const Duration(milliseconds: 250));
    }
    step('Driver: asked before sharing location');
    await swipeTo(tester, find.text('View & Accept'));
    await tapWhenReady(tester, find.text('View & Accept').hitTestable(), what: 'the open offer on driver Home');
    await tapWhenReady(tester, find.text('Accept order'));
    step('Driver: claimed the delivery');
    await tapWhenReady(tester, find.text('Arrived at Vendor'), what: 'Arrived at Vendor (GPS at the shop)');
    final trackedBy = DateTime.now().add(const Duration(seconds: 40));
    while ((await emulatorDoc('order_tracking/$orderId'))['latitude']?['doubleValue'] == null) {
      if (DateTime.now().isAfter(trackedBy)) throw TestFailure('No driver position reached order_tracking');
      await tester.pump(const Duration(milliseconds: 500));
    }
    expect((await emulatorDoc('drivers/e2e_d')).containsKey('latitude'), isFalse);
    step('Driver: live position reached the order, and not the Driver record');
    final handover = (await emulatorDoc('orders/$orderId/codes/handover'))['code']?['stringValue'] as String;
    await pumpUntil(tester, find.text('Confirm pickup'));
    await tester.enterText(find.byType(EditableText).first, handover);
    await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Confirm pickup').hitTestable());
    final pickedBy = DateTime.now().add(const Duration(seconds: 30));
    while (!const ['pickedUp', 'outForDelivery', 'onTheWay'].contains((await emulatorDoc('orders/$orderId'))['status']?['stringValue'])) {
      if (DateTime.now().isAfter(pickedBy)) throw TestFailure('Pickup was not confirmed: ${(await emulatorDoc('orders/$orderId'))['status']}');
      await tester.pump(const Duration(milliseconds: 500));
    }
    step('Driver: confirmed pickup with the shop\'s handover code (server agrees)');
    await tapWhenReady(tester, find.text('Arrived at Customer'), what: 'Arrived at Customer (GPS at the drop-off)');
    final delivery = (await emulatorDoc('orders/$orderId/codes/delivery'))['code']?['stringValue'] as String;
    await pumpUntil(tester, find.text('Mark Delivered'));
    await tester.enterText(find.byType(EditableText).first, delivery);
    await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Mark Delivered').hitTestable());
    final deliveredBy = DateTime.now().add(const Duration(seconds: 30));
    while ((await emulatorDoc('orders/$orderId'))['status']?['stringValue'] != 'delivered') {
      if (DateTime.now().isAfter(deliveredBy)) throw TestFailure('Order was not delivered');
      await tester.pump(const Duration(milliseconds: 500));
    }
    step('Driver: delivered with the customer\'s code (server status delivered)');
    await tester.pump(const Duration(seconds: 2));
    await sweep(tester, 'Driver', ['/driver/home', '/driver/earnings', '/driver/history', '/driver/profile', '/driver/profile/documents', '/driver/settlement-payments', '/driver/reviews', '/driver/notifications', '/driver/help', '/legal/privacy?role=driver', '/legal/terms?role=driver']);
    await logOut(tester, 'Driver');

    // ------------------------------------------------ Manager settles
    await logIn(tester, '9000000001', 'Manager');
    go('/manager/settlement');
    await swipeTo(tester, find.text('Details'));
    await tapWhenReady(tester, find.text('Details').hitTestable());
    await pumpUntil(tester, find.text('Platform fees (100% QuickMandi)', skipOffstage: false), what: 'platform fees in the daily settlement');
    await pumpUntil(tester, find.text('Total to pay QuickMandi', skipOffstage: false));
    step('Manager: daily settlement shows the delivery, platform fees and the total to pay Quicky');
    await tapWhenReady(tester, find.text('Hide details'));
    // One button per person, then Cash or UPI: two taps each.
    for (final button in ['Received', 'Paid']) {
      await tapWhenReady(tester, find.widgetWithText(ElevatedButton, button), what: button);
      await tapWhenReady(tester, find.byKey(Key(button == 'Received' ? 'settleUpi' : 'settleCash')).hitTestable());
      await pumpUntil(tester, find.textContaining('Settled. They can report'), what: 'the settled message');
      await pumpUntil(tester, find.widgetWithText(ElevatedButton, button), gone: true, what: '$button gone once settled');
      step('Manager: "$button" settled in two taps');
    }
    await sweep(tester, 'Manager', ['/manager/dashboard', '/manager/vendors', '/manager/vendors/e2e_v', '/manager/vendors/new', '/manager/drivers', '/manager/drivers/e2e_d', '/manager/drivers/new', '/manager/settlement', '/manager/settlement/history', '/manager/orders', '/manager/incidents', '/manager/refunds', '/manager/promotions', '/manager/categories', '/manager/reports/earnings', '/manager/code', '/manager/notifications', '/manager/support', '/manager/profile', '/legal/privacy?role=manager', '/legal/terms?role=manager']);
    // ------------------------------------ Manager turns orders off
    go('/manager/dashboard');
    await pumpUntil(tester, find.text('Orders are ON').hitTestable(), what: 'the orders switch');
    await tapWhenReady(tester, find.byType(Switch).hitTestable());
    await pumpUntil(tester, find.text('Orders are OFF').hitTestable());
    step('Manager: turned orders off in one tap');
    await logOut(tester, 'Manager');

    // ------------------------------------- customer sees it delivered
    await logIn(tester, '9000000004', 'Customer');
    go('/user/vendor/e2e_v');
    await pumpUntil(tester, find.text('This vendor is currently closed and not accepting orders.'), what: 'the shop closed for the customer');
    step('Customer: the shop shows closed while the Manager has orders off');
    await setOrdersPaused(false);
    await pumpUntil(tester, find.text('This vendor is currently closed and not accepting orders.'), gone: true, what: 'the shop open again');
    step('Customer: the shop opens again by itself when orders are back on');
    go('/user/home');
    await tapWhenReady(tester, find.text('Orders').hitTestable(), what: 'the customer Orders tab');
    await pumpUntil(tester, find.text('E2E Tiffins'), what: 'the order in My Orders');
    await pumpUntil(tester, find.textContaining('Delivered'), what: 'the delivered status');
    step('Customer: My Orders shows the order delivered');
    go('/user/order/$orderId');
    await pumpUntil(tester, find.byKey(const Key('downloadInvoiceButton'), skipOffstage: false), what: 'the invoice button');
    step('Customer: delivered order offers the invoice');
    final pdf = await buildOrderInvoicePdf(await deliveredOrder(tester, orderId));
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    step('Customer: invoice PDF builds (${pdf.length} bytes)');
    // Profile → Order History used to freeze the app (fixed 2026-11-20).
    go('/user/home');
    await tester.pump(const Duration(seconds: 2));
    await tapWhenReady(tester, find.byKey(const Key('homeProfileButton')));
    await tester.pump(const Duration(seconds: 1));
    await swipeTo(tester, find.text('Order History'));
    await tapWhenReady(tester, find.text('Order History').hitTestable());
    await pumpUntil(tester, find.text('E2E Tiffins').hitTestable(), what: 'Orders tab after Order History');
    step('Customer: Profile → Order History keeps working');
    // ------------------------------------------ customer cancels
    final cancelId = await placeOrder(tester);
    go('/user/order/$cancelId');
    await swipeTo(tester, find.text('Cancel order'));
    await tapWhenReady(tester, find.text('Cancel order').hitTestable());
    await tapWhenReady(tester, find.widgetWithText(ElevatedButton, 'Cancel order').hitTestable(), what: 'the cancel confirmation');
    await waitStatus(tester, cancelId, 'cancelled');
    step('Customer: cancelled a new order (server status cancelled)');

    // ------------------------------------------ shop rejects; UPI order
    final rejectId = await placeOrder(tester);
    final upiId = await placeOrder(tester);
    go('/user/order/$upiId');
    final utr = find.widgetWithText(TextField, 'Already paid? Enter the UPI reference (UTR)');
    await pumpUntil(tester, utr, what: 'the UPI reference box');
    await sweep(tester, 'Customer UPI', ['/user/order/$upiId', '/user/orders', '/user/wallet']);
    await logOut(tester, 'Customer');
    await logIn(tester, '9000000002', 'Vendor');
    await tester.pump(const Duration(seconds: 3));
    if (find.text('Later').hitTestable().evaluate().isNotEmpty) await tapWhenReady(tester, find.text('Later').hitTestable());
    go('/vendor/order/$rejectId');
    await tapWhenReady(tester, find.widgetWithText(OutlinedButton, 'Reject').hitTestable());
    final sheet = find.byType(RejectReasonSheet);
    await tapWhenReady(tester, find.descendant(of: sheet, matching: find.byType(RadioListTile<String>)).hitTestable(), what: 'a reject reason');
    await tapWhenReady(tester, find.descendant(of: sheet, matching: find.byType(ElevatedButton)));
    await waitStatus(tester, rejectId, 'rejected');
    step('Vendor: rejected an order with a reason (server status rejected)');
    go('/vendor/order/$upiId');
    await tapWhenReady(tester, find.text('Money received?').hitTestable());
    await tapWhenReady(tester, find.text('Yes, received').hitTestable());
    final paidBy = DateTime.now().add(const Duration(seconds: 25));
    while (!jsonEncode(await emulatorDoc('orders/$upiId')).contains('verified')) {
      if (DateTime.now().isAfter(paidBy)) throw TestFailure('UPI payment was not verified');
      await tester.pump(const Duration(milliseconds: 500));
    }
    step('Vendor: confirmed the UPI money arrived (server says verified)');
    await setOrdersPaused(true);
    go('/vendor/dashboard');
    await pumpUntil(tester, find.textContaining('Your Manager has turned off orders'), what: 'the shop told why');
    await setOrdersPaused(false);
    await pumpUntil(tester, find.textContaining('Your Manager has turned off orders'), gone: true);
    step('Vendor: told when the Manager turns orders off, and the notice goes when they are on');
    await logOut(tester, 'Vendor');
}

Future<void> waitStatus(WidgetTester tester, String id, String status) async {
  final by = DateTime.now().add(const Duration(seconds: 30));
  while ((await emulatorDoc('orders/$id'))['status']?['stringValue'] != status) {
    if (DateTime.now().isAfter(by)) throw TestFailure('Order $id did not become $status');
    await tester.pump(const Duration(milliseconds: 500));
  }
}

/// Places one more order from the shop as the signed-in customer.
Future<String> placeOrder(WidgetTester tester, {String what = 'another'}) async {
  Future<Set<String>> ids() async {
    final body = await _getJson('http://$_host:$_firestorePort/v1/projects/$_project/databases/(default)/documents/orders?pageSize=50', headers: {'Authorization': 'Bearer owner'});
    return {for (final d in (body['documents'] as List? ?? const [])) (d['name'] as String).split('/').last};
  }

  final before = await ids();
  go('/user/vendor/e2e_v');
  await tester.pump(const Duration(seconds: 2));
  await tapWhenReady(tester, find.text('ADD'), what: 'an ADD button');
  await tapWhenReady(tester, find.text('View Cart'));
  await tapWhenReady(tester, find.text('Proceed to Checkout'));
  await tapWhenReady(tester, find.text('Deliver Here'));
  await pumpUntil(tester, find.text('Platform fee'));
  await tapWhenReady(tester, find.textContaining('Place Order'));
  final by = DateTime.now().add(const Duration(seconds: 40));
  while (true) {
    final fresh = (await ids()).difference(before);
    if (fresh.isNotEmpty) {
      await tester.pump(const Duration(seconds: 3));
      step('Customer: placed $what UPI order');
      return fresh.first;
    }
    if (DateTime.now().isAfter(by)) throw TestFailure('The $what UPI order was not placed');
    await tester.pump(const Duration(milliseconds: 500));
  }
}
