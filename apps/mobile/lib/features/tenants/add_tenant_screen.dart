import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import '../properties/properties_repository.dart';
import '../properties/property_models.dart';
import 'id_document_picker.dart';
import 'tenants_repository.dart';

class AddTenantScreen extends ConsumerStatefulWidget {
  const AddTenantScreen({super.key});

  @override
  ConsumerState<AddTenantScreen> createState() => _AddTenantScreenState();
}

class _AddTenantScreenState extends ConsumerState<AddTenantScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();
  final _idLast4 = TextEditingController();
  final _rent = TextEditingController();
  String? _propertyId;
  String? _roomId;
  String? _bedId;
  DateTime _joining = DateTime.now();
  String? _front, _back;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _phone, _email, _idLast4, _rent]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(tenantsRepositoryProvider);
    try {
      final tenant = await repo.create(
        fullName: _name.text.trim(),
        phone: _phone.text.trim(),
        email: _email.text.trim(),
        bedId: _bedId!,
        monthlyRentPaise: parseRupeesToPaise(_rent.text)!,
        joiningDate: _joining,
        idLast4: _idLast4.text.trim(),
      );
      // The tenant exists now; an upload failure shouldn't undo it, so report it and let the owner retry.
      final failed = <String>[];
      for (final (side, path) in [('front', _front), ('back', _back)]) {
        if (path == null) continue;
        try {
          await repo.uploadIdDocument(tenant.id, side, path);
        } catch (_) {
          failed.add(side);
        }
      }
      ref.invalidate(bedBoardProvider);
      ref.invalidate(propertiesListProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(failed.isEmpty
            ? 'Tenant added. An invitation email was sent to ${tenant.email}.'
            : 'Tenant added, but the Aadhaar ${failed.join(' and ')} image did not upload. Try again from their profile.'),
      ));
      context.pop(tenant.id);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final properties = ref.watch(propertiesListProvider).value ?? const <PropertySummary>[];
    final detail = _propertyId == null ? null : ref.watch(propertyDetailProvider(_propertyId!)).value;
    final rooms = detail?.rooms ?? const <Room>[];
    final room = rooms.where((r) => r.id == _roomId).firstOrNull;
    final freeBeds = (room?.beds ?? const <Bed>[])
        .where((b) => b.status == BedStatus.available || b.status == BedStatus.reserved)
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('Add tenant')),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          ErrorBanner(_error),
          Text('Tenant details', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextFormField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Full name'),
            validator: (v) => Validators.required(v, 'Full name'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Mobile number', prefixText: '+91 '),
            validator: Validators.phone,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Email', helperText: 'The invitation to set a password goes here'),
            validator: Validators.email,
          ),
          const SizedBox(height: 24),
          Text('Room and rent', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _propertyId,
            decoration: const InputDecoration(labelText: 'PG property'),
            items: [for (final p in properties) DropdownMenuItem(value: p.id, child: Text(p.name))],
            validator: (v) => v == null ? 'Choose a property' : null,
            onChanged: (v) => setState(() {
              _propertyId = v;
              _roomId = null;
              _bedId = null;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey('room-$_propertyId'),
            initialValue: _roomId,
            decoration: const InputDecoration(labelText: 'Room number'),
            items: [
              for (final r in rooms)
                DropdownMenuItem(
                  value: r.id,
                  child: Text('Room ${r.roomNumber} (${r.beds.where((b) => b.status == BedStatus.available).length} free)'),
                ),
            ],
            validator: (v) => v == null ? 'Choose a room' : null,
            onChanged: (v) => setState(() {
              _roomId = v;
              _bedId = null;
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey('bed-$_roomId'),
            initialValue: _bedId,
            decoration: InputDecoration(
              labelText: 'Bed',
              helperText: room != null && freeBeds.isEmpty ? 'No free beds in this room' : null,
            ),
            items: [
              for (final b in freeBeds)
                DropdownMenuItem(value: b.id, child: Text('Bed ${b.label}${b.status == BedStatus.reserved ? ' (reserved)' : ''}')),
            ],
            validator: (v) => v == null ? 'Choose a bed' : null,
            onChanged: (v) => setState(() {
              _bedId = v;
              final bed = freeBeds.where((b) => b.id == v).firstOrNull;
              if (bed != null) _rent.text = (bed.rentPaise / 100).toStringAsFixed(bed.rentPaise % 100 == 0 ? 0 : 2);
            }),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _rent,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Monthly rent', prefixText: '₹ '),
            validator: (v) => parseRupeesToPaise(v ?? '') == null ? 'Enter the rent in rupees' : null,
          ),
          const SizedBox(height: 12),
          InputDecorator(
            decoration: const InputDecoration(labelText: 'Joining date'),
            child: InkWell(
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _joining,
                  firstDate: DateTime.now().subtract(const Duration(days: 365)),
                  lastDate: DateTime.now().add(const Duration(days: 365)),
                );
                if (d != null) setState(() => _joining = d);
              },
              child: Text(DateFormat('d MMM yyyy').format(_joining)),
            ),
          ),
          const SizedBox(height: 24),
          Text('Aadhaar', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Ask for the masked Aadhaar (only the last 4 digits visible), downloadable free from the UIDAI website. '
            'Images are encrypted, only you can view them, and they are deleted 90 days after check-out.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _idLast4,
            keyboardType: TextInputType.number,
            maxLength: 4,
            decoration: const InputDecoration(labelText: 'Last 4 digits of Aadhaar', prefixText: 'XXXX XXXX ', counterText: ''),
            validator: (v) => (v == null || v.isEmpty || RegExp(r'^\d{4}$').hasMatch(v)) ? null : 'Enter exactly 4 digits',
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: IdDocumentPicker(label: 'Front side', path: _front, onPicked: (p) => setState(() => _front = p))),
            const SizedBox(width: 12),
            Expanded(child: IdDocumentPicker(label: 'Back side', path: _back, onPicked: (p) => setState(() => _back = p))),
          ]),
          const SizedBox(height: 24),
          BusyButton(label: 'Add tenant and send invite', busy: _busy, onPressed: _submit),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }
}
