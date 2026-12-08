import 'package:flutter/material.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/core/password_policy.dart';
import 'package:dev_log/theme/app_theme.dart';

import 'auth_shell.dart';
import 'password_strength_meter.dart';
import 'recovery_code_step.dart';

/// Creates the device's account, then hands over its recovery code.
///
/// Two steps, because the code is only readable once: the form, then
/// [RecoveryCodeStep], which has nothing to click past it except "I've saved
/// it". [onRegistered] doesn't fire until that is acknowledged, so there is no
/// route into the app that skips it.
///
/// [PasswordPolicy] is enforced here rather than in [AuthService]: the service
/// verifies and wraps keys and only refuses an empty password, so this screen
/// is where a 12-character floor, the common-password list and the username
/// check are applied. The meter under the field runs the same rules on every
/// keystroke, so nothing is first refused at the submit button.
class RegisterScreen extends StatefulWidget {
  final AuthService authService;

  /// Called once the account exists and its recovery code is acknowledged.
  final VoidCallback onRegistered;

  /// Shown as "Sign in instead" when another account already exists on this
  /// device. Null hides that way out - the first run has nothing to go back to.
  final VoidCallback? onSignInInstead;

  const RegisterScreen({
    super.key,
    required this.authService,
    required this.onRegistered,
    this.onSignInInstead,
  });

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  bool _busy = false;
  String? _error;

  /// Non-null once the account exists: the one readable copy of its recovery
  /// code. Holding it in state is what makes this the second step.
  String? _recoveryCode;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    if (_busy) return;
    if (_password.text != _confirm.text) {
      setState(() => _error = "The two passwords don't match.");
      return;
    }
    final assessment = PasswordPolicy.evaluate(
      _password.text,
      username: _username.text,
    );
    if (!assessment.acceptable) {
      // The meter has been saying this while they typed; the banner is for the
      // case where they submitted anyway.
      setState(
        () => _error = PasswordPolicy.messageFor(assessment.issues.first),
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final result = await widget.authService.register(
      username: _username.text,
      password: _password.text,
    );
    if (!mounted) return;

    setState(() {
      _busy = false;
      if (result.ok) {
        _recoveryCode = result.recoveryCode;
        // The password fields have served their purpose and the account is
        // created - no reason to keep either string in a controller.
        _password.clear();
        _confirm.clear();
      } else {
        _error = authFailureMessage(result.failure!);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final code = _recoveryCode;
    if (code != null) {
      return RecoveryCodeStep(
        authService: widget.authService,
        code: code,
        path: '~/register/recovery-code',
        subtitle:
            "This is the only other way into your notes if you forget your password, "
            "and the only time it is shown. Write it down or put it in a password manager.",
        onConfirmed: widget.onRegistered,
      );
    }

    return AuthShell(
      path: '~/register',
      title: "Create your account",
      subtitle:
          "Your notes are encrypted with this password. It never leaves the device, "
          "and nothing here can recover it for you.",
      children: [
        AuthField(
          label: "USERNAME",
          controller: _username,
          icon: 'user-round',
          hintText: "you",
          autofocus: true,
          enabled: !_busy,
          // The meter checks the password against the username, so it has to
          // be re-run when the username changes too.
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "PASSWORD",
          controller: _password,
          obscure: true,
          enabled: !_busy,
          onChanged: (_) => setState(() {}),
        ),
        PasswordStrengthMeter(
          password: _password.text,
          username: _username.text,
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "CONFIRM PASSWORD",
          controller: _confirm,
          obscure: true,
          enabled: !_busy,
          textInputAction: TextInputAction.done,
          onSubmitted: _register,
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.lg),
          AuthBanner(message: _error!),
        ],
        const SizedBox(height: AppSpacing.xl),
        AuthPrimaryButton(
          label: "Create account",
          busy: _busy,
          onPressed: _register,
        ),
        if (widget.onSignInInstead != null) ...[
          const SizedBox(height: AppSpacing.sm),
          Center(
            child: AuthLinkButton(
              label: "Sign in instead",
              onPressed: _busy ? null : widget.onSignInInstead,
            ),
          ),
        ],
      ],
    );
  }
}
