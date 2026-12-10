import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import 'bed_widgets.dart';
import 'properties_repository.dart';
import 'property_models.dart';

class PropertyDetailScreen extends ConsumerWidget {
  const PropertyDetailScreen({super.key, required this.propertyId});
  final String propertyId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(propertyDetailProvider(propertyId));
    void reload() {
      ref.invalidate(propertyDetailProvider(propertyId));
      ref.invalidate(propertiesListProvider);
    }

    return Scaffold(
      appBar: AppBar(title: Text(detail.value?.name ?? 'Property')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final added = await context.push<bool>('/owner/properties/$propertyId/rooms/new');
          if (added == true) reload();
        },
        icon: const Icon(Icons.add),
        label: const Text('Add room'),
      ),
      body: AsyncView(
        value: detail,
        onRetry: reload,
        builder: (p) => RefreshIndicator(
          onRefresh: () => ref.refresh(propertyDetailProvider(propertyId).future),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
            Text(p.address, style: Theme.of(context).textTheme.bodyMedium),
            Text('${p.city} · rent due on day ${p.rentDueDay}', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            _UpiCard(property: p, onChanged: reload),
            const SizedBox(height: 16),
            const StatusLegend(),
            const SizedBox(height: 16),
            if (p.rooms.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No rooms yet.'))),
            for (final room in p.rooms) ...[_RoomCard(room: room, onChanged: reload), const SizedBox(height: 12)],
          ]),
        ),
      ),
    );
  }
}

class _UpiCard extends StatelessWidget {
  const _UpiCard({required this.property, required this.onChanged});
  final PropertyDetail property;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final hasUpi = property.upiVpa != null;
    return Card(
      child: ListTile(
        leading: Icon(hasUpi ? Icons.qr_code_2 : Icons.warning_amber, color: hasUpi ? AppColors.available : AppColors.pending),
        title: Text(hasUpi ? property.upiVpa! : 'No UPI ID yet'),
        subtitle: Text(hasUpi ? 'Rent goes to ${property.upiPayeeName}' : 'Add one so tenants can pay rent by UPI'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final saved = await context.push<bool>(
            '/owner/properties/${property.id}/upi',
            extra: (property.upiVpa, property.upiPayeeName),
          );
          if (saved == true) onChanged();
        },
      ),
    );
  }
}

class _RoomCard extends ConsumerWidget {
  const _RoomCard({required this.room, required this.onChanged});
  final Room room;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.read(propertiesRepositoryProvider);
    final occupied = room.beds.where((b) => b.status == BedStatus.occupied).length;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(
                'Room ${room.roomNumber}${room.floor != null ? ' · Floor ${room.floor}' : ''}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            Text(formatRupees(room.defaultRentPaise), style: const TextStyle(fontWeight: FontWeight.w600)),
            const Text(' /bed'),
          ]),
          Text('$occupied of ${room.beds.length} beds occupied', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final bed in room.beds)
              BedTile(
                bed: bed,
                onTap: () async {
                  final status = await pickBedStatus(context, bed);
                  if (status == null || status == bed.status) return;
                  try {
                    await repo.setBedStatus(bed.id, status);
                    onChanged();
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
              ),
            SizedBox(
              width: 72,
              height: 72,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(padding: EdgeInsets.zero, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                onPressed: () async {
                  try {
                    await repo.addBed(room.id);
                    onChanged();
                  } catch (e) {
                    if (context.mounted) showError(context, e);
                  }
                },
                child: const Column(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add), Text('Bed', style: TextStyle(fontSize: 11))]),
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}
