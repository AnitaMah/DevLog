import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/theme/app_theme.dart';

import 'auth_shell.dart';

/// Hands a freshly issued recovery code to the user and won't go on until
/// they say they have it.
///
/// Shown twice in the auth flow, identically both times: after registration,
/// and after a password reset (which spends the old code and issues a new
/// one). [AuthService.confirmRecoveryCodeSaved] is called here, so neither
/// caller can route past an unacknowledged code.
class RecoveryCodeStep extends StatefulWidget {
  final AuthService authService;

  /// The plaintext code, available only in the [AuthResult] that issued it.
  final String code;

  final String path;
  final String subtitle;

  /// Called once the acknowledgement is written.
  final VoidCallback onConfirmed;

  const RecoveryCodeStep({
    super.key,
    required this.authService,
    required this.code,
    required this.path,
    required this.subtitle,
    required this.onConfirmed,
  });

  @override
  State<RecoveryCodeStep> createState() => _RecoveryCodeStepState();
}

class _RecoveryCodeStepState extends State<RecoveryCodeStep> {
  bool _busy = false;
  String? _error;

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });

    final result = await widget.authService.confirmRecoveryCodeSaved();
    if (!mounted) return;

    if (result.ok) {
      widget.onConfirmed();
      return;
    }
    setState(() {
      _busy = false;
      _error = authFailureMessage(result.failure!);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AuthShell(
      path: widget.path,
      title: "Save your recovery code",
      subtitle: widget.subtitle,
      children: [
        _RecoveryCodeBlock(code: widget.code),
        const SizedBox(height: AppSpacing.lg),
        const AuthBanner(
          kind: AuthBannerKind.warning,
          message: "Lose both the password and this code and the notes are "
              "unreadable - there is no copy anywhere else.",
        ),
        if (_error != null) ...[
          const SizedBox(height: AppSpacing.lg),
          AuthBanner(message: _error!),
        ],
        const SizedBox(height: AppSpacing.xl),
        AuthPrimaryButton(
          label: "I've saved it - continue",
          busy: _busy,
          onPressed: _confirm,
        ),
      ],
    );
  }
}

/// The code on a glass slab, in mono, with a copy button. Selectable too,
/// since a copy button is no help to someone who wants half of it.
class _RecoveryCodeBlock extends StatefulWidget {
  final String code;
  const _RecoveryCodeBlock({required this.code});

  @override
  State<_RecoveryCodeBlock> createState() => _RecoveryCodeBlockState();
}

class _RecoveryCodeBlockState extends State<_RecoveryCodeBlock> {
  bool _copied = false;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      heavy: true,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              widget.code,
              style: AppTextStyles.mono.copyWith(
                color: AppColors.anchorFg,
                fontSize: 14,
                height: 1.7,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerRight,
              child: AuthLinkButton(
                label: _copied ? "Copied" : "Copy code",
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: widget.code));
                  if (mounted) setState(() => _copied = true);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
