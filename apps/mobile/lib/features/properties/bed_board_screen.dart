import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/async_view.dart';
import 'bed_widgets.dart';
import 'properties_repository.dart';
import 'property_models.dart';

/// Owner's bed availability board across all properties, filterable by property and status.
class BedBoardScreen extends ConsumerStatefulWidget {
  const BedBoardScreen({super.key});

  @override
  ConsumerState<BedBoardScreen> createState() => _BedBoardScreenState();
}

class _BedBoardScreenState extends ConsumerState<BedBoardScreen> {
  String? _propertyId;
  BedStatus? _status;

  BoardFilter get _filter => (propertyId: _propertyId, status: _status);

  @override
  Widget build(BuildContext context) {
    final board = ref.watch(bedBoardProvider(_filter));
    final properties = ref.watch(propertiesListProvider).value ?? const <PropertySummary>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Bed availability')),
      body: Column(children: [
        if (properties.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: DropdownButtonFormField<String?>(
              initialValue: _propertyId,
              decoration: const InputDecoration(labelText: 'Property', isDense: true),
              items: [
                const DropdownMenuItem(value: null, child: Text('All properties')),
                for (final p in properties) DropdownMenuItem(value: p.id, child: Text(p.name)),
              ],
              onChanged: (v) => setState(() => _propertyId = v),
            ),
          ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(label: const Text('All'), selected: _status == null, onSelected: (_) => setState(() => _status = null)),
            ),
            for (final s in BedStatus.values)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  avatar: Icon(Icons.circle, size: 12, color: bedStatusColor(s)),
                  label: Text(
                    '${bedStatusLabel(s)}${board.value == null ? '' : ' ${_count(board.value!.summary, s)}'}',
                  ),
                  selected: _status == s,
                  onSelected: (_) => setState(() => _status = _status == s ? null : s),
                ),
              ),
          ]),
        ),
        Expanded(
          child: AsyncView(
            value: board,
            onRetry: () => ref.invalidate(bedBoardProvider(_filter)),
            builder: (b) => b.beds.isEmpty
                ? const Center(child: Text('No beds match this filter.'))
                : _BoardGrid(beds: b.beds, onChanged: () => ref.invalidate(bedBoardProvider)),
          ),
        ),
      ]),
    );
  }

  int _count(BedCounts c, BedStatus s) => switch (s) {
        BedStatus.available => c.available,
        BedStatus.occupied => c.occupied,
        BedStatus.reserved => c.reserved,
        BedStatus.maintenance => c.maintenance,
      };
}

class _BoardGrid extends ConsumerWidget {
  const _BoardGrid({required this.beds, required this.onChanged});
  final List<Bed> beds;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Group by "Property · Room".
    final groups = <String, List<Bed>>{};
    for (final b in beds) {
      groups.putIfAbsent('${b.propertyName} · Room ${b.roomNumber}', () => []).add(b);
    }
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
      for (final entry in groups.entries) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 8),
          child: Text(entry.key, style: Theme.of(context).textTheme.titleSmall),
        ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final bed in entry.value)
            BedTile(
              bed: bed,
              onTap: () async {
                final status = await pickBedStatus(context, bed);
                if (status == null || status == bed.status) return;
                try {
                  await ref.read(propertiesRepositoryProvider).setBedStatus(bed.id, status);
                  onChanged();
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
            ),
        ]),
      ],
    ]);
  }
}
