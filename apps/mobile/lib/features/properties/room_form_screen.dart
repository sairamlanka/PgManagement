import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'properties_repository.dart';

class RoomFormScreen extends ConsumerStatefulWidget {
  const RoomFormScreen({super.key, required this.propertyId});
  final String propertyId;

  @override
  ConsumerState<RoomFormScreen> createState() => _RoomFormScreenState();
}

class _RoomFormScreenState extends ConsumerState<RoomFormScreen> {
  final _form = GlobalKey<FormState>();
  final _number = TextEditingController();
  final _floor = TextEditingController();
  final _rent = TextEditingController();
  int _beds = 2;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_number, _floor, _rent]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(propertiesRepositoryProvider).createRoom(
            widget.propertyId,
            roomNumber: _number.text.trim(),
            floor: int.tryParse(_floor.text.trim()),
            bedCount: _beds,
            rentPaise: parseRupeesToPaise(_rent.text)!,
          );
      if (mounted) context.pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Add room')),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            ErrorBanner(_error),
            TextFormField(
              controller: _number,
              decoration: const InputDecoration(labelText: 'Room number', hintText: 'e.g. 101'),
              validator: (v) => Validators.required(v, 'Room number'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _floor,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Floor (optional)'),
            ),
            const SizedBox(height: 16),
            Row(children: [
              const Expanded(child: Text('Number of beds')),
              IconButton.outlined(
                onPressed: _beds > 1 ? () => setState(() => _beds--) : null,
                icon: const Icon(Icons.remove),
                tooltip: 'Fewer beds',
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text('$_beds', style: Theme.of(context).textTheme.titleLarge),
              ),
              IconButton.outlined(
                onPressed: _beds < 20 ? () => setState(() => _beds++) : null,
                icon: const Icon(Icons.add),
                tooltip: 'More beds',
              ),
            ]),
            const SizedBox(height: 16),
            TextFormField(
              controller: _rent,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Monthly rent per bed', prefixText: '₹ '),
              validator: (v) => parseRupeesToPaise(v ?? '') == null ? 'Enter the rent in rupees' : null,
            ),
            const SizedBox(height: 8),
            Text('You can set a different rent for an individual bed later.', style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 24),
            BusyButton(label: 'Save room', busy: _busy, onPressed: _save),
          ]),
        ),
      );
}
