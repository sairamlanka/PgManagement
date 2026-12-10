import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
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
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            border: Border.all(color: color, width: 1.5),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(caption ?? bed.label, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
            const SizedBox(height: 4),
            Text(
              bed.occupant?.initials ?? bedStatusLabel(bed.status).split(' ').first,
              style: TextStyle(fontSize: 11, color: color),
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

/// Bottom sheet for changing a bed's status by hand. Occupied beds are changed by check-out or move only.
Future<BedStatus?> pickBedStatus(BuildContext context, Bed bed) {
  if (bed.status == BedStatus.occupied) {
    return showModalBottomSheet<BedStatus>(
      context: context,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Bed ${bed.label} is occupied by ${bed.occupant?.fullName ?? 'a tenant'}. '
          'Check the tenant out or move them to free it.',
        ),
      ),
    );
  }
  return showModalBottomSheet<BedStatus>(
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
      ]),
    ),
  );
}
