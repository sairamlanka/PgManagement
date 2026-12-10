import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'auth_controller.dart';
import 'auth_models.dart';

enum SetPasswordMode { activate, reset }

/// Opened from the tenant invite email (activate) or a password-reset email (reset). The link itself signs the
/// user in for this purpose only; this screen sets their password.
class SetPasswordScreen extends ConsumerStatefulWidget {
  const SetPasswordScreen({super.key, required this.mode});
  final SetPasswordMode mode;

  @override
  ConsumerState<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends ConsumerState<SetPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _consent = false;
  bool _busy = false;
  String? _error;

  bool get _isInvite => widget.mode == SetPasswordMode.activate;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    if (_isInvite && !_consent) {
      setState(() => _error = 'Please accept the privacy notice to continue.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final auth = ref.read(authControllerProvider.notifier);
      if (_isInvite) {
        await auth.activate(_password.text);
      } else {
        await auth.finishRecovery(_password.text);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Password updated.')));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final me = auth is SignedIn ? auth.me : null;
    if (me == null) {
      return FormScaffold(
        title: _isInvite ? 'Activate your account' : 'Reset password',
        subtitle: _isInvite
            ? 'Open the link in the invite email from your PG owner on this phone. It signs you in so you can set a password.'
            : 'Open the reset link from your email on this phone. If it has expired, ask for a new one.',
        showBack: true,
        children: [
          if (!_isInvite) OutlinedButton(onPressed: () => context.go('/forgot-password'), child: const Text('Send a new link')),
        ],
      );
    }
    return FormScaffold(
      title: _isInvite ? 'Welcome, ${me.fullName.split(' ').first}' : 'Choose a new password',
      subtitle: _isInvite ? 'Set a password to activate your account.' : 'Use at least 10 characters.',
      children: [
        Form(
          key: _form,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ErrorBanner(_error),
            PasswordField(controller: _password, label: 'New password', validator: Validators.password),
            const SizedBox(height: 16),
            PasswordField(
              controller: _confirm,
              label: 'Confirm password',
              validator: (v) => v == _password.text ? null : 'Passwords do not match',
            ),
            if (_isInvite) ...[
              const SizedBox(height: 16),
              CheckboxListTile(
                value: _consent,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: (v) => setState(() => _consent = v ?? false),
                title: const Text(
                  'I agree to the privacy notice. My details and ID document are used only for my stay '
                  'and rent records, and ID images are deleted 90 days after I check out.',
                ),
              ),
            ],
            const SizedBox(height: 24),
            BusyButton(label: _isInvite ? 'Activate account' : 'Update password', busy: _busy, onPressed: _submit),
          ]),
        ),
      ],
    );
  }
}
