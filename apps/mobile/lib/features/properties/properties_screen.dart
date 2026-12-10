import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'properties_repository.dart';
import 'property_models.dart';

class PropertiesScreen extends ConsumerWidget {
  const PropertiesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(propertiesListProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Properties'), actions: [
        IconButton(
          tooltip: 'Bed availability',
          icon: const Icon(Icons.grid_view),
          onPressed: () => context.push('/owner/properties/beds'),
        ),
      ]),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final id = await context.push<String>('/owner/properties/new');
          ref.invalidate(propertiesListProvider);
          if (id != null && context.mounted) context.push('/owner/properties/$id');
        },
        icon: const Icon(Icons.add),
        label: const Text('Add property'),
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(propertiesListProvider.future),
        child: AsyncView(
          value: list,
          onRetry: () => ref.invalidate(propertiesListProvider),
          builder: (items) => items.isEmpty
              ? ListView(children: const [
                  SizedBox(height: 120),
                  Center(child: Text('Add your first property to start adding rooms and beds.')),
                ])
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => _PropertyCard(items[i]),
                ),
        ),
      ),
    );
  }
}

class _PropertyCard extends StatelessWidget {
  const _PropertyCard(this.p);
  final PropertySummary p;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final occupied = p.beds.total == 0 ? 0.0 : p.beds.occupied / p.beds.total;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => context.push('/owner/properties/${p.id}'),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            Text(p.city, style: text.bodySmall),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: occupied, minHeight: 8, color: AppColors.occupied),
            ),
            const SizedBox(height: 8),
            Text('${p.beds.occupied} of ${p.beds.total} beds occupied · ${p.beds.available} available · ${p.roomCount} rooms'),
            if (p.upiVpa == null) ...[
              const SizedBox(height: 8),
              Row(children: [
                const Icon(Icons.info_outline, size: 16, color: AppColors.pending),
                const SizedBox(width: 6),
                Text('Add a UPI ID to collect rent', style: text.bodySmall),
              ]),
            ],
          ]),
        ),
      ),
    );
  }
}
