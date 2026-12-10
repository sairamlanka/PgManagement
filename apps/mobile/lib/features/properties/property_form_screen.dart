import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'properties_repository.dart';

class PropertyFormScreen extends ConsumerStatefulWidget {
  const PropertyFormScreen({super.key});

  @override
  ConsumerState<PropertyFormScreen> createState() => _PropertyFormScreenState();
}

class _PropertyFormScreenState extends ConsumerState<PropertyFormScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _city = TextEditingController();
  int _dueDay = 5;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _address, _city]) {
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
      final id = await ref
          .read(propertiesRepositoryProvider)
          .create(name: _name.text.trim(), address: _address.text.trim(), city: _city.text.trim(), rentDueDay: _dueDay);
      if (mounted) context.pop(id);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Add property')),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            ErrorBanner(_error),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Property name', hintText: 'e.g. Sunrise PG'),
              validator: (v) => Validators.required(v, 'Property name'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _address,
              maxLines: 2,
              decoration: const InputDecoration(labelText: 'Address'),
              validator: (v) => Validators.required(v, 'Address'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _city,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'City'),
              validator: (v) => Validators.required(v, 'City'),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: _dueDay,
              decoration: const InputDecoration(labelText: 'Rent due on day of month'),
              items: [for (var d = 1; d <= 28; d++) DropdownMenuItem(value: d, child: Text('$d'))],
              onChanged: (v) => setState(() => _dueDay = v ?? 5),
            ),
            const SizedBox(height: 24),
            BusyButton(label: 'Save property', busy: _busy, onPressed: _save),
          ]),
        ),
      );
}
