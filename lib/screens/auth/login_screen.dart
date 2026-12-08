import 'package:flutter/material.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/core/password_policy.dart';
import 'package:dev_log/core/recovery_code.dart';
import 'package:dev_log/theme/app_theme.dart';

import 'auth_shell.dart';
import 'password_strength_meter.dart';
import 'recovery_code_step.dart';

/// Signs an existing account in, and - behind "Forgot your password?" - resets
/// it with the recovery code.
///
/// The reset lives here rather than on its own route because it is the only
/// thing the recovery code from step 29 is for: without it a forgotten
/// password means the notes are gone, with it the data survives (the code
/// unwraps the same master key, so nothing is re-encrypted).
///
/// Throttling and lockout are enforced by [AuthService]; this screen's job is
/// to say how long is left rather than refuse silently, and to not distinguish
/// an unknown username from a wrong password - the service deliberately
/// reports both as [AuthFailure.wrongCredentials].
class LoginScreen extends StatefulWidget {
  final AuthService authService;

  /// Called with a session open and the storage key unwrapped.
  final VoidCallback onSignedIn;

  /// Shown as "Create an account" when offered. Null when this device already
  /// has an account and registering another isn't on the table.
  final VoidCallback? onRegister;

  const LoginScreen({
    super.key,
    required this.authService,
    required this.onSignedIn,
    this.onRegister,
  });

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _recoveryCode = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();

  bool _busy = false;
  String? _error;

  /// Set from [AuthResult.blockedUntil] - while it is in the future the form
  /// is disabled and a countdown stands in for the submit button.
  DateTime? _blockedUntil;

  /// True once "Forgot your password?" is taken: the same screen, swapped over
  /// to the recovery-code reset.
  bool _resetting = false;

  /// The new code issued by a successful reset, which has to be acknowledged
  /// before the app opens.
  String? _issuedCode;

  bool get _blocked =>
      _blockedUntil != null && _blockedUntil!.isAfter(DateTime.now());

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _recoveryCode.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  Future<void> _signIn() async {
    if (_busy || _blocked) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    // Not normalized here - the lookup trims and lowercases, so the case the
    // account was registered under doesn't have to be remembered.
    final result = await widget.authService.login(
      username: _username.text,
      password: _password.text,
    );
    if (!mounted) return;

    if (result.ok) {
      _password.clear();
      widget.onSignedIn();
      return;
    }

    setState(() {
      _busy = false;
      _blockedUntil = result.blockedUntil;
      // A refusal that only came from the block has nothing to add to the
      // countdown already saying how long is left.
      _error = result.failure == AuthFailure.accountLocked
          ? null
          : authFailureMessage(result.failure!);
    });
  }

  Future<void> _reset() async {
    if (_busy) return;
    if (_newPassword.text != _confirmPassword.text) {
      setState(() => _error = "The two passwords don't match.");
      return;
    }
    // The reset sets a password, so it answers to the same policy as
    // registration - otherwise the floor could be walked around by forgetting
    // the password once.
    final assessment = PasswordPolicy.evaluate(
      _newPassword.text,
      username: _username.text,
    );
    if (!assessment.acceptable) {
      setState(
        () => _error = PasswordPolicy.messageFor(assessment.issues.first),
      );
      return;
    }
    if (!RecoveryCode.looksValid(_recoveryCode.text)) {
      // Checked here as well as in the service so a mistyped code costs no
      // KDF work and answers instantly.
      setState(
        () => _error =
            authFailureMessage(AuthFailure.recoveryCodeMalformed),
      );
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });

    final result = await widget.authService.resetPasswordWithRecoveryCode(
      username: _username.text,
      recoveryCode: _recoveryCode.text,
      newPassword: _newPassword.text,
    );
    if (!mounted) return;

    setState(() {
      _busy = false;
      if (result.ok) {
        _issuedCode = result.recoveryCode;
        _recoveryCode.clear();
        _newPassword.clear();
        _confirmPassword.clear();
      } else {
        _error = authFailureMessage(result.failure!);
      }
    });
  }

  void _switchMode(bool resetting) {
    setState(() {
      _resetting = resetting;
      _error = null;
      _password.clear();
      _recoveryCode.clear();
      _newPassword.clear();
      _confirmPassword.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final code = _issuedCode;
    if (code != null) {
      return RecoveryCodeStep(
        authService: widget.authService,
        code: code,
        path: '~/login/recovery-code',
        subtitle:
            "Your password is reset and your notes are intact. The code you just "
            "used is spent - here is its replacement, shown this once.",
        onConfirmed: widget.onSignedIn,
      );
    }
    return _resetting ? _buildResetForm() : _buildSignInForm();
  }

  Widget _buildSignInForm() {
    return AuthShell(
      path: '~/login',
      title: "Welcome back",
      subtitle: "Your password unlocks the notes on this device.",
      children: [
        AuthField(
          label: "USERNAME",
          controller: _username,
          icon: 'user-round',
          autofocus: true,
          enabled: !_busy && !_blocked,
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "PASSWORD",
          controller: _password,
          obscure: true,
          enabled: !_busy && !_blocked,
          textInputAction: TextInputAction.done,
          onSubmitted: _signIn,
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.lg),
          AuthBanner(message: _error!),
        ],
        if (_blocked) ...[
          const SizedBox(height: AppSpacing.lg),
          AuthCountdown(
            until: _blockedUntil!,
            onElapsed: () => setState(() => _blockedUntil = null),
          ),
        ],
        const SizedBox(height: AppSpacing.xl),
        AuthPrimaryButton(
          label: "Sign in",
          busy: _busy,
          onPressed: _blocked ? null : _signIn,
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AuthLinkButton(
              label: "Forgot your password?",
              onPressed: _busy ? null : () => _switchMode(true),
            ),
            if (widget.onRegister != null)
              AuthLinkButton(
                label: "Create an account",
                onPressed: _busy ? null : widget.onRegister,
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildResetForm() {
    return AuthShell(
      path: '~/login/reset',
      title: "Reset with your recovery code",
      subtitle:
          "The code issued when you registered sets a new password and keeps your "
          "notes readable. Case and dashes don't matter.",
      children: [
        AuthField(
          label: "USERNAME",
          controller: _username,
          icon: 'user-round',
          autofocus: true,
          enabled: !_busy,
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "RECOVERY CODE",
          controller: _recoveryCode,
          hintText: "XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX",
          mono: true,
          enabled: !_busy,
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "NEW PASSWORD",
          controller: _newPassword,
          obscure: true,
          enabled: !_busy,
          onChanged: (_) => setState(() {}),
        ),
        PasswordStrengthMeter(
          password: _newPassword.text,
          username: _username.text,
        ),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "CONFIRM NEW PASSWORD",
          controller: _confirmPassword,
          obscure: true,
          enabled: !_busy,
          textInputAction: TextInputAction.done,
          onSubmitted: _reset,
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.lg),
          AuthBanner(message: _error!),
        ],
        const SizedBox(height: AppSpacing.xl),
        AuthPrimaryButton(
          label: "Reset password",
          busy: _busy,
          onPressed: _reset,
        ),
        const SizedBox(height: AppSpacing.sm),
        Center(
          child: AuthLinkButton(
            label: "Back to sign in",
            onPressed: _busy ? null : () => _switchMode(false),
          ),
        ),
      ],
    );
  }
}
