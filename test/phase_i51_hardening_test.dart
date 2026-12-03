import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodiebell/core/session/session_controller.dart';
import 'package:foodiebell/data/models/account.dart';
import 'package:foodiebell/data/models/category.dart';
import 'package:foodiebell/data/models/territory.dart';
import 'package:foodiebell/data/providers/firestore_categories_provider.dart';
import 'package:foodiebell/data/providers/firestore_territories_provider.dart';
import 'package:foodiebell/features/manager/categories/manager_categories_screen.dart';

/// A Manager turns categories on or off in their own territory (2026-12-03);
/// only the admin adds them.
const _me = Account(id: 'mA', role: AppRole.manager, name: 'Manager A', phone: '9000000001', territoryId: 't1', territory: 'Chityal');

class _SignedIn extends SessionController {
  _SignedIn(super.ref) {
    state = const SessionState(role: AppRole.manager, stage: AuthStage.active, account: _me);
  }
}

void main() {
  testWidgets('Manager turns a category on at once, and off only after confirming', (tester) async {
    final writes = <String>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionControllerProvider.overrideWith((ref) => _SignedIn(ref)),
        firestoreTerritoriesProvider.overrideWith((ref) => Stream.value(const [
          // Found by id, never by name.
          Territory(id: 'other', name: 'Chityal', zipcodes: []),
          Territory(id: 't1', name: 'Chityal', zipcodes: [], disabledCategoryIds: ['meat']),
        ])),
        activeCategoriesProvider.overrideWithValue(const AsyncData([
          Category(id: 'grocery', name: 'Grocery', iconKey: 'store'),
          Category(id: 'meat', name: 'Meat', iconKey: 'store'),
        ])),
        setTerritoryCategoryProvider.overrideWithValue((t, c, on) async => writes.add('$t/$c/$on')),
      ],
      child: const MaterialApp(home: ManagerCategoriesScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Off in this territory'), findsOneWidget);
    await tester.tap(find.byKey(const Key('category_meat')));
    await tester.pumpAndSettle();
    expect(writes, ['t1/meat/true']);
    await tester.tap(find.byKey(const Key('category_grocery')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(writes, hasLength(1), reason: 'cancelled');
    await tester.tap(find.byKey(const Key('category_grocery')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirmTurnOff')));
    await tester.pumpAndSettle();
    expect(writes.last, 't1/grocery/false');
  });
}
