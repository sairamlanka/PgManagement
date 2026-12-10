import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'properties_repository.dart';

final upiVpaPattern = RegExp(r'^[a-zA-Z0-9.\-_]{2,256}@[a-zA-Z][a-zA-Z0-9]{1,63}$');

/// Owner sets the UPI ID that tenants pay rent to directly (no payment gateway, no commission).
class UpiSetupScreen extends ConsumerStatefulWidget {
  const UpiSetupScreen({super.key, required this.propertyId, this.currentVpa, this.currentName});
  final String propertyId;
  final String? currentVpa;
  final String? currentName;

  @override
  ConsumerState<UpiSetupScreen> createState() => _UpiSetupScreenState();
}

class _UpiSetupScreenState extends ConsumerState<UpiSetupScreen> {
  final _form = GlobalKey<FormState>();
  late final _vpa = TextEditingController(text: widget.currentVpa);
  late final _name = TextEditingController(text: widget.currentName);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _vpa.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(propertiesRepositoryProvider).setUpi(widget.propertyId, upiVpa: _vpa.text.trim(), payeeName: _name.text.trim());
      if (mounted) context.pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Rent collection UPI ID')),
        body: Form(
          key: _form,
          child: ListView(padding: const EdgeInsets.all(16), children: [
            const Text(
              'Tenants pay rent straight to this UPI ID from their UPI app. No payment gateway is involved, so no '
              'commission is deducted. A business UPI ID from your bank, PhonePe Business or Paytm Business works best.',
            ),
            const SizedBox(height: 24),
            ErrorBanner(_error),
            TextFormField(
              controller: _vpa,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'UPI ID', hintText: 'yourname@okicici'),
              validator: (v) => upiVpaPattern.hasMatch((v ?? '').trim()) ? null : 'Enter a valid UPI ID, like name@bank',
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Payee name shown to tenants'),
              validator: (v) => Validators.required(v, 'Payee name'),
            ),
            const SizedBox(height: 24),
            BusyButton(label: 'Save UPI ID', busy: _busy, onPressed: _save),
          ]),
        ),
      );
}
