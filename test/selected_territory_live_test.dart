import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodiebell/data/models/territory.dart';
import 'package:foodiebell/data/providers/firestore_territories_provider.dart';
import 'package:foodiebell/features/user/home/selected_territory_provider.dart';

/// A category switched off while the app is open reaches the picked town.
void main() {
  testWidgets('the picked territory follows live changes', (tester) async {
    final live = StreamController<List<Territory>>();
    addTearDown(live.close);
    late WidgetRef ref;
    await tester.pumpWidget(ProviderScope(
      overrides: [firestoreTerritoriesProvider.overrideWith((ref) => live.stream)],
      child: Consumer(builder: (context, r, _) {
        ref = r;
        hydrateSelectedTerritoryFromCache(r);
        return const SizedBox();
      }),
    ));
    const before = Territory(id: 't1', name: 'Town', zipcodes: []);
    live.add(const [before]);
    await tester.pump();
    ref.read(selectedTerritoryProvider.notifier).state = before;
    live.add(const [Territory(id: 't1', name: 'Town', zipcodes: [], disabledCategoryIds: ['kirana'])]);
    await tester.pump();
    await tester.pump();
    expect(ref.read(selectedTerritoryProvider)!.disabledCategoryIds, ['kirana']);
  });
}
