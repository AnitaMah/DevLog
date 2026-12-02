import 'package:flutter/material.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/theme/app_theme.dart';

import 'auth_shell.dart';

/// The password prompt shown over a locked session - one field, because who
/// is signed in is not in question.
///
/// It expects the caller to have already closed the session
/// ([AuthService.logout]), so the storage key is out of memory while the
/// screen is up: a lock that only hid the UI would leave the decryption key
/// sitting in a running process. Unlocking is therefore a real
/// [AuthService.login] under the remembered [username], not a flag flip, and
/// it goes through the same throttling and lockout as the login screen.
///
/// What triggers the lock - idle timeout, window minimise - is step 33; this
/// screen only answers it.
class LockScreen extends StatefulWidget {
  final AuthService authService;

  /// The account the lock is over, remembered across the lock so the user
  /// doesn't retype it.
  final String username;

  /// Called with the session reopened and the storage key unwrapped again.
  final VoidCallback onUnlocked;

  /// Leaves the account entirely instead of unlocking - the way out for
  /// someone at the wrong machine, or who wants to switch accounts.
  final VoidCallback onSignOut;

  const LockScreen({
    super.key,
    required this.authService,
    required this.username,
    required this.onUnlocked,
    required this.onSignOut,
  });

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _password = TextEditingController();

  bool _busy = false;
  String? _error;
  DateTime? _blockedUntil;

  bool get _blocked =>
      _blockedUntil != null && _blockedUntil!.isAfter(DateTime.now());

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    if (_busy || _blocked) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final result = await widget.authService.login(
      username: widget.username,
      password: _password.text,
    );
    if (!mounted) return;

    if (result.ok) {
      _password.clear();
      widget.onUnlocked();
      return;
    }

    setState(() {
      _busy = false;
      _blockedUntil = result.blockedUntil;
      _error = switch (result.failure!) {
        // The username is not in play here, so the login screen's deliberately
        // vague wording would only be confusing.
        AuthFailure.wrongCredentials => "Wrong password.",
        // Covered by the countdown below.
        AuthFailure.accountLocked => null,
        final other => authFailureMessage(other),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    return AuthShell(
      path: '~/locked',
      title: "Locked",
      subtitle:
          "Your notes are sealed until you type your password again - the key "
          "isn't held anywhere while this screen is up.",
      children: [
        _SignedInAs(username: widget.username),
        const SizedBox(height: AppSpacing.lg),
        AuthField(
          label: "PASSWORD",
          controller: _password,
          obscure: true,
          autofocus: true,
          enabled: !_busy && !_blocked,
          textInputAction: TextInputAction.done,
          onSubmitted: _unlock,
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
          label: "Unlock",
          busy: _busy,
          onPressed: _blocked ? null : _unlock,
        ),
        const SizedBox(height: AppSpacing.sm),
        Center(
          child: AuthLinkButton(
            label: "Sign out instead",
            onPressed: _busy ? null : widget.onSignOut,
          ),
        ),
      ],
    );
  }
}

/// The mint "signed in as" pill, so the lock screen says whose session it is
/// without a second input.
class _SignedInAs extends StatelessWidget {
  final String username;
  const _SignedInAs({required this.username});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: AppColors.anchorBg,
        border: Border.all(color: AppColors.anchorBorder),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "signed in as",
            style: AppTextStyles.mono.copyWith(
              color: AppColors.anchorFg,
              fontSize: 11,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text(
            username,
            style: AppTextStyles.mono.copyWith(
              color: AppColors.anchorFg,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
