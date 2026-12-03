// The Manager's orders switch (2026-12-03): one tap stops new orders for all
// of that Manager's shops, one tap starts them again.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodiebell/data/providers/firestore_managers_provider.dart';
import 'package:foodiebell/features/manager/dashboard/manager_dashboard_screen.dart';

void main() {
  for (final paused in [false, true]) {
    testWidgets('orders ${paused ? 'off' : 'on'}: the card says so and one tap changes it', (tester) async {
      (String, bool)? saved;
      await tester.pumpWidget(ProviderScope(
        overrides: [myOrdersPausedProvider.overrideWith((ref, id) => Stream.value(paused))],
        child: MaterialApp(
          home: Scaffold(body: ManagerOrdersSwitch(managerId: 'm1', save: (id, p) async => saved = (id, p))),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text(paused ? 'Orders are OFF' : 'Orders are ON'), findsOneWidget);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(saved, ('m1', !paused));
    });
  }
}
