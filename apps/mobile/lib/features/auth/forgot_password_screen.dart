import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'auth_repository.dart';

class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  ConsumerState<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _identifier.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).forgotPassword(_identifier.text);
      if (mounted) setState(() => _sent = true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_sent) {
      return const FormScaffold(
        title: 'Check your email',
        subtitle: 'If an account exists for that email or mobile number, we sent a link to reset your password. '
            'It works once and expires in 30 minutes.',
        showBack: true,
        children: [],
      );
    }
    return FormScaffold(
      title: 'Reset password',
      subtitle: "Enter your email or mobile number and we'll email you a reset link.",
      showBack: true,
      children: [
        Form(
          key: _form,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ErrorBanner(_error),
            TextFormField(
              controller: _identifier,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email or mobile number'),
              validator: (v) => Validators.required(v, 'Email or mobile number'),
            ),
            const SizedBox(height: 24),
            BusyButton(label: 'Send reset link', busy: _busy, onPressed: _submit),
          ]),
        ),
      ],
    );
  }
}
