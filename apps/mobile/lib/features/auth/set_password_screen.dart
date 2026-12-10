import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/validators.dart';
import '../../widgets/form_scaffold.dart';
import 'auth_controller.dart';
import 'auth_repository.dart';

enum SetPasswordMode { activate, reset }

/// Used for both the tenant invite link (activate) and the password reset link.
class SetPasswordScreen extends ConsumerStatefulWidget {
  const SetPasswordScreen({super.key, required this.token, required this.mode});
  final String token;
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
  Map<String, dynamic>? _invite;

  bool get _isInvite => widget.mode == SetPasswordMode.activate;

  @override
  void initState() {
    super.initState();
    if (_isInvite) _loadInvite();
  }

  Future<void> _loadInvite() async {
    try {
      final data = await ref.read(authRepositoryProvider).inviteDetails(widget.token);
      if (mounted) setState(() => _invite = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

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
      if (_isInvite) {
        await ref.read(authControllerProvider.notifier).activate(widget.token, _password.text);
      } else {
        await ref.read(authRepositoryProvider).resetPassword(widget.token, _password.text);
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Password updated. Sign in with your new password.')));
        context.go('/login');
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final property = _invite?['propertyName'] as String?;
    return FormScaffold(
      title: _isInvite ? 'Welcome${_invite != null ? ', ${_invite!['fullName']}' : ''}' : 'Choose a new password',
      subtitle: _isInvite
          ? 'Set a password to activate your account${property != null ? ' at $property' : ''}.'
          : 'Signing in again will be required on all your devices.',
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
