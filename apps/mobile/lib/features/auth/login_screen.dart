import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'auth_controller.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _identifier = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _identifier.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // On success the router redirects to the owner or tenant shell based on role.
      await ref.read(authControllerProvider.notifier).login(_identifier.text, _password.text);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FormScaffold(
      title: 'PG Manager',
      subtitle: 'Sign in to manage your PG or pay your rent',
      children: [
        Form(
          key: _form,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ErrorBanner(_error),
            TextFormField(
              key: const Key('login-identifier'),
              controller: _identifier,
              keyboardType: TextInputType.emailAddress,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'Email or mobile number'),
              validator: (v) => Validators.required(v, 'Email or mobile number'),
            ),
            const SizedBox(height: 16),
            PasswordField(
              controller: _password,
              validator: (v) => Validators.required(v, 'Password'),
              onSubmitted: (_) => _submit(),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: () => context.push('/forgot-password'), child: const Text('Forgot password?')),
            ),
            const SizedBox(height: 8),
            BusyButton(label: 'Sign in', busy: _busy, onPressed: _submit),
            const SizedBox(height: 24),
            TextButton(
              onPressed: () => context.push('/register-owner'),
              child: const Text('PG owner? Create an account'),
            ),
          ]),
        ),
      ],
    );
  }
}
