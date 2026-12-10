import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'properties_repository.dart';
import 'property_models.dart';

Color bedStatusColor(BedStatus s) => switch (s) {
      BedStatus.available => AppColors.available,
      BedStatus.occupied => AppColors.occupied,
      BedStatus.reserved => AppColors.pending,
      BedStatus.maintenance => AppColors.maintenance,
    };

/// Square tile showing a bed's label and status colour, with the occupant's initials when occupied.
class BedTile extends StatelessWidget {
  const BedTile({super.key, required this.bed, this.onTap, this.caption});
  final Bed bed;
  final VoidCallback? onTap;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final color = bedStatusColor(bed.status);
    return Semantics(
      label: 'Bed ${bed.label}, ${bedStatusLabel(bed.status)}${bed.occupant != null ? ', ${bed.occupant!.fullName}' : ''}',
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(bed.status == BedStatus.occupied ? Icons.person_rounded : Icons.bed_rounded, color: color, size: 22),
            const SizedBox(height: 2),
            Text(caption ?? bed.label, style: TextStyle(fontWeight: FontWeight.w800, color: color)),
            Text(
              bed.occupant?.initials ?? bedStatusLabel(bed.status).split(' ').first,
              style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w500),
            ),
          ]),
        ),
      ),
    );
  }
}

class StatusLegend extends StatelessWidget {
  const StatusLegend({super.key});

  @override
  Widget build(BuildContext context) => Wrap(spacing: 16, runSpacing: 8, children: [
        for (final s in BedStatus.values)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 12, height: 12, decoration: BoxDecoration(color: bedStatusColor(s), shape: BoxShape.circle)),
            const SizedBox(width: 6),
            Text(bedStatusLabel(s), style: Theme.of(context).textTheme.bodySmall),
          ]),
      ]);
}

/// Bottom sheet for a bed: change its status by hand, or remove it. Occupied beds are changed by check-out
/// or move only. Returns true when something changed.
Future<bool> manageBed(BuildContext context, WidgetRef ref, Bed bed) async {
  if (bed.status == BedStatus.occupied) {
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Bed ${bed.label} is occupied by ${bed.occupant?.fullName ?? 'a tenant'}. '
          'Check the tenant out or move them to free it.',
        ),
      ),
    );
    return false;
  }
  const remove = 'remove';
  final choice = await showModalBottomSheet<Object>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(title: Text('Bed ${bed.label}', style: Theme.of(ctx).textTheme.titleMedium)),
        for (final s in [BedStatus.available, BedStatus.reserved, BedStatus.maintenance])
          ListTile(
            leading: Icon(Icons.circle, color: bedStatusColor(s), size: 16),
            title: Text(bedStatusLabel(s)),
            trailing: s == bed.status ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(ctx, s),
          ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.delete_outline, color: AppColors.overdue),
          title: const Text('Remove this bed', style: TextStyle(color: AppColors.overdue)),
          onTap: () => Navigator.pop(ctx, remove),
        ),
      ]),
    ),
  );
  if (choice == null || choice == bed.status || !context.mounted) return false;
  final repo = ref.read(propertiesRepositoryProvider);
  try {
    if (choice == remove) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Remove bed ${bed.label}?'),
          content: const Text('The bed is removed from the room. This cannot be undone.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.overdue),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (ok != true) return false;
      await repo.deleteBed(bed.id);
    } else {
      await repo.setBedStatus(bed.id, choice as BedStatus);
    }
    return true;
  } catch (e) {
    if (context.mounted) showError(context, e);
    return false;
  }
}
