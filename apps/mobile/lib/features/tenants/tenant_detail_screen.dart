import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../widgets/async_view.dart';
import '../properties/properties_repository.dart';
import '../properties/property_models.dart';
import 'id_document_picker.dart';
import 'tenant_models.dart';
import 'tenants_repository.dart';
import 'tenants_screen.dart';

final _date = DateFormat('d MMM yyyy');

class TenantDetailScreen extends ConsumerWidget {
  const TenantDetailScreen({super.key, required this.tenantId});
  final String tenantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detail = ref.watch(tenantDetailProvider(tenantId));
    final repo = ref.read(tenantsRepositoryProvider);

    void reload() {
      ref.invalidate(tenantDetailProvider(tenantId));
      ref.invalidate(bedBoardProvider);
      ref.invalidate(propertiesListProvider);
    }

    Future<void> run(Future<void> Function() action, String done) async {
      try {
        await action();
        reload();
        if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      } catch (e) {
        if (context.mounted) showError(context, e);
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(detail.value?.fullName ?? 'Tenant')),
      body: AsyncView(
        value: detail,
        onRetry: reload,
        builder: (t) => ListView(padding: const EdgeInsets.all(16), children: [
          Row(children: [
            Expanded(child: Text('Tenant ID ${t.tenantCode}', style: Theme.of(context).textTheme.bodySmall)),
            StatusBadge(t.status),
          ]),
          const SizedBox(height: 8),
          Card(
            child: Column(children: [
              ListTile(leading: const Icon(Icons.phone_outlined), title: Text(t.phone)),
              ListTile(leading: const Icon(Icons.email_outlined), title: Text(t.email)),
              if (t.current != null) ...[
                ListTile(leading: const Icon(Icons.bed_outlined), title: Text(t.current!.place), subtitle: Text(t.current!.propertyName)),
                ListTile(
                  leading: const Icon(Icons.currency_rupee),
                  title: Text('${formatRupees(t.current!.monthlyRentPaise)} per month'),
                  subtitle: Text('Joined ${_date.format(t.current!.joiningDate)}'),
                ),
              ],
            ]),
          ),
          const SizedBox(height: 16),
          Text('Aadhaar', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Card(
            child: Column(children: [
              ListTile(leading: const Icon(Icons.badge_outlined), title: Text(t.idMasked ?? 'Last 4 digits not recorded')),
              for (final (side, has) in [('front', t.hasIdFront), ('back', t.hasIdBack)])
                ListTile(
                  leading: Icon(has ? Icons.image_outlined : Icons.add_photo_alternate_outlined),
                  title: Text('${side == 'front' ? 'Front' : 'Back'} side'),
                  trailing: has ? const Text('View') : const Text('Upload'),
                  onTap: () => has
                      ? _viewDocument(context, ref, side)
                      : _uploadDocument(context, ref, side, onDone: reload),
                ),
            ]),
          ),
          const SizedBox(height: 16),
          Text('Actions', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (t.status == AccountStatus.invited)
            OutlinedButton.icon(
              icon: const Icon(Icons.forward_to_inbox),
              label: const Text('Resend invitation'),
              onPressed: () => run(() => repo.resendInvite(t.id), 'Invitation sent to ${t.email}'),
            ),
          if (t.current != null) ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.swap_horiz),
              label: const Text('Move to another bed'),
              onPressed: () async {
                final bed = await _pickFreeBed(context, ref);
                if (bed != null) await run(() => repo.move(t.id, bed.id), 'Moved to ${bed.propertyName} · Room ${bed.roomNumber} · Bed ${bed.label}');
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.logout),
              label: const Text('Check out'),
              onPressed: () async {
                final d = await showDatePicker(
                  context: context,
                  helpText: 'Check-out date',
                  initialDate: DateTime.now(),
                  firstDate: t.current!.joiningDate,
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (d != null) await run(() => repo.checkout(t.id, d), '${t.fullName} checked out. The bed is now available.');
              },
            ),
          ],
          if (t.current == null && t.status != AccountStatus.deactivated)
            OutlinedButton.icon(
              icon: const Icon(Icons.block),
              label: const Text('Deactivate account'),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Deactivate account?'),
                    content: Text('${t.fullName} will no longer be able to sign in.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Deactivate')),
                    ],
                  ),
                );
                if (ok == true) await run(() => repo.deactivate(t.id), 'Account deactivated');
              },
            ),
          if (t.history.length > 1 || (t.history.isNotEmpty && t.current == null)) ...[
            const SizedBox(height: 16),
            Text('Stay history', style: Theme.of(context).textTheme.titleMedium),
            for (final h in t.history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('${h.propertyName} · Room ${h.roomNumber} · Bed ${h.bedLabel}'),
                subtitle: Text('${_date.format(h.joiningDate)} to ${h.checkoutDate == null ? 'now' : _date.format(h.checkoutDate!)}'),
              ),
          ],
        ]),
      ),
    );
  }

  Future<void> _viewDocument(BuildContext context, WidgetRef ref, String side) async {
    try {
      final url = await ref.read(tenantsRepositoryProvider).idDocumentUrl(tenantId, side);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text('Aadhaar ${side == 'front' ? 'front' : 'back'} · link expires in 5 minutes'),
            ),
            Flexible(
              child: InteractiveViewer(
                child: Image.network(
                  url,
                  errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('Could not load this document. It may be a PDF.')),
                ),
              ),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ]),
        ),
      );
    } catch (e) {
      if (context.mounted) showError(context, e);
    }
  }

  Future<void> _uploadDocument(BuildContext context, WidgetRef ref, String side, {required VoidCallback onDone}) async {
    String? picked;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('Aadhaar ${side == 'front' ? 'front' : 'back'} side'),
          content: SizedBox(
            width: 280,
            child: IdDocumentPicker(label: 'Choose image', path: picked, onPicked: (p) => setState(() => picked = p)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (picked == null) return;
                Navigator.pop(ctx);
                try {
                  await ref.read(tenantsRepositoryProvider).uploadIdDocument(tenantId, side, picked!);
                  onDone();
                } catch (e) {
                  if (context.mounted) showError(context, e);
                }
              },
              child: const Text('Upload'),
            ),
          ],
        ),
      ),
    );
  }

  Future<Bed?> _pickFreeBed(BuildContext context, WidgetRef ref) async {
    final board = await ref.read(propertiesRepositoryProvider).board();
    final free = board.beds.where((b) => b.status == BedStatus.available || b.status == BedStatus.reserved).toList();
    if (!context.mounted) return null;
    return showModalBottomSheet<Bed>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: free.isEmpty
            ? const Padding(padding: EdgeInsets.all(24), child: Text('There are no free beds right now.'))
            : ListView(shrinkWrap: true, children: [
                const ListTile(title: Text('Choose a free bed')),
                for (final b in free)
                  ListTile(
                    title: Text('${b.propertyName} · Room ${b.roomNumber} · Bed ${b.label}'),
                    subtitle: Text(formatRupees(b.rentPaise)),
                    onTap: () => Navigator.pop(ctx, b),
                  ),
              ]),
      ),
    );
  }
}
