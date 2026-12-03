import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../data/models/category.dart';
import '../../../data/models/territory.dart';
import '../../../data/providers/firestore_categories_provider.dart';
import '../../../data/providers/firestore_territories_provider.dart';
import '../../../shared/error_reporting.dart';
import '../../../shared/widgets/empty_state.dart';
import '../manager_session.dart';

/// Writes one switch; a provider so tests can swap it.
final setTerritoryCategoryProvider = Provider<Future<void> Function(String territoryId, String categoryId, bool enabled)>((ref) => setTerritoryCategoryEnabled);

/// Territory Categories — the Manager turns a category on or off in their
/// territory (2026-12-03). Off: it stops showing on customer Home there, its
/// shops can't be ordered from (the server refuses too), and it drops out of
/// the "Add Vendor" picker. Only the admin adds categories or sub-categories.
class ManagerCategoriesScreen extends ConsumerStatefulWidget {
  const ManagerCategoriesScreen({super.key});

  @override
  ConsumerState<ManagerCategoriesScreen> createState() => _ManagerCategoriesScreenState();
}

class _ManagerCategoriesScreenState extends ConsumerState<ManagerCategoriesScreen> {
  String? _saving;

  Future<void> _set(Territory territory, Category category, bool enabled) async {
    if (!enabled) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          title: Text('Turn off ${category.name}?'),
          content: Text('Customers in ${territory.name} will stop seeing ${category.name} shops and can\'t order from them. This applies to every shop in the territory.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
            TextButton(key: const Key('confirmTurnOff'), onPressed: () => Navigator.pop(d, true), child: const Text('Turn off')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _saving = category.id);
    try {
      await ref.read(setTerritoryCategoryProvider)(territory.id, category.id, enabled);
    } catch (e, st) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e, action: 'Updating the category', stackTrace: st))));
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.colors;
    final me = ref.watch(currentManagerAccountProvider);
    final territoriesAsync = ref.watch(firestoreTerritoriesProvider);
    final categoriesAsync = ref.watch(activeCategoriesProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Territory Categories')),
      body: territoriesAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, st) => Center(child: Text(friendlyError(e, action: 'Loading territory', stackTrace: st))),
        data: (territories) {
          final territory = territories.where((t) => t.id == me.territoryId).firstOrNull;
          if (territory == null) {
            return const EmptyState(icon: Icons.map_outlined, title: 'No territory found', subtitle: "This account isn't assigned to an active territory yet.");
          }
          return categoriesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, st) => Center(child: Text(friendlyError(e, action: 'Loading categories', stackTrace: st))),
            data: (categories) {
              if (categories.isEmpty) {
                return const EmptyState(icon: Icons.category_outlined, title: 'No categories yet', subtitle: 'Ask QuickMandi to add or activate a category first.');
              }
              return ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    'Turn a category on or off in ${territory.name}. Only QuickMandi can add new categories.',
                    style: TextStyle(color: palette.textSecondary, fontSize: 12.5),
                  ),
                  const SizedBox(height: 16),
                  for (final category in categories) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                      decoration: BoxDecoration(color: palette.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: palette.border)),
                      child: Material(
                        type: MaterialType.transparency,
                        child: SwitchListTile(
                          key: Key('category_${category.id}'),
                          contentPadding: EdgeInsets.zero,
                          secondary: Icon(category.icon, color: palette.primary),
                          title: Text(category.name, style: TextStyle(fontWeight: FontWeight.w700, color: palette.textPrimary)),
                          subtitle: Text(territory.disabledCategoryIds.contains(category.id) ? 'Off in this territory' : 'Available'),
                          value: !territory.disabledCategoryIds.contains(category.id),
                          activeThumbColor: palette.primary,
                          onChanged: _saving != null ? null : (v) => _set(territory, category, v),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                ],
              );
            },
          );
        },
      ),
    );
  }
}
