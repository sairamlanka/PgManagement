import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../widgets/async_view.dart';
import '../../widgets/form_scaffold.dart';
import '../tenants/id_document_picker.dart';
import 'my_id_repository.dart';

/// Tenant uploads their own Aadhaar: last 4 digits as text, front and back as images.
class MyIdScreen extends ConsumerStatefulWidget {
  const MyIdScreen({super.key});

  @override
  ConsumerState<MyIdScreen> createState() => _MyIdScreenState();
}

class _MyIdScreenState extends ConsumerState<MyIdScreen> {
  final _last4 = TextEditingController();
  String? _front, _back;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _last4.dispose();
    super.dispose();
  }

  Future<void> _save(MyIdDocument current) async {
    final last4 = _last4.text.trim();
    if (last4.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(last4)) {
      setState(() => _error = 'Enter exactly the last 4 digits');
      return;
    }
    if (last4.isEmpty && current.idMasked == null) {
      setState(() => _error = 'Enter the last 4 digits of your Aadhaar');
      return;
    }
    if (_front == null && _back == null && last4.isEmpty) {
      setState(() => _error = 'Choose a photo to upload');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(myIdRepositoryProvider);
    try {
      if (last4.isNotEmpty) await repo.setLast4(last4);
      for (final (side, path) in [('front', _front), ('back', _back)]) {
        if (path != null) await repo.upload(side, path);
      }
      ref.invalidate(myIdProvider);
      if (!mounted) return;
      setState(() {
        _front = null;
        _back = null;
        _last4.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. Your PG owner has been told.')));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _view(String side) async {
    try {
      final url = await ref.read(myIdRepositoryProvider).viewUrl(side);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: InteractiveViewer(
                child: Image.network(url,
                    errorBuilder: (_, _, _) => const Padding(padding: EdgeInsets.all(24), child: Text('Could not show this file.'))),
              ),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ]),
        ),
      );
    } catch (e) {
      if (mounted) showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final doc = ref.watch(myIdProvider);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('My Aadhaar')),
      body: AsyncView(
        value: doc,
        onRetry: () => ref.invalidate(myIdProvider),
        builder: (d) => ListView(padding: const EdgeInsets.all(16), children: [
          InfoNote(
            icon: d.complete ? Icons.verified_outlined : Icons.info_outline,
            color: d.complete ? AppColors.available : null,
            text: d.complete
                ? 'Your Aadhaar is on file. You can replace a photo below if needed.'
                : 'Your PG owner needs your Aadhaar for police verification. Please upload the masked Aadhaar '
                    '(only the last 4 digits visible), free to download from the UIDAI website.',
          ),
          const SizedBox(height: 16),
          ErrorBanner(_error),
          Text('Last 4 digits', style: text.titleMedium),
          const SizedBox(height: 8),
          TextField(
            controller: _last4,
            keyboardType: TextInputType.number,
            maxLength: 4,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              prefixText: 'XXXX XXXX ',
              counterText: '',
              hintText: d.idMasked?.substring(10) ?? '1234',
              helperText: d.idMasked == null ? null : 'Saved: ${d.idMasked}',
            ),
          ),
          const SizedBox(height: 20),
          Text('Photos', style: text.titleMedium),
          const SizedBox(height: 8),
          Row(children: [
            for (final (side, label, has, path) in [
              ('front', 'Front side', d.hasFront, _front),
              ('back', 'Back side', d.hasBack, _back),
            ]) ...[
              Expanded(
                child: Column(children: [
                  IdDocumentPicker(
                    label: has ? '$label (replace)' : label,
                    path: path,
                    onPicked: (p) => setState(() => side == 'front' ? _front = p : _back = p),
                  ),
                  const SizedBox(height: 4),
                  if (has)
                    TextButton.icon(
                      onPressed: () => _view(side),
                      icon: const Icon(Icons.check_circle, size: 18, color: AppColors.available),
                      label: const Text('Uploaded · view'),
                    )
                  else
                    Text('Not uploaded', style: text.bodySmall?.copyWith(color: AppColors.pending)),
                ]),
              ),
              if (side == 'front') const SizedBox(width: 12),
            ],
          ]),
          const SizedBox(height: 20),
          BusyButton(label: 'Save', busy: _busy, onPressed: () => _save(d)),
          const SizedBox(height: 16),
          Text(
            'Only you and your PG owner can see these images. They are stored privately and deleted 90 days after you check out.',
            style: text.bodySmall,
            textAlign: TextAlign.center,
          ),
        ]),
      ),
    );
  }
}
