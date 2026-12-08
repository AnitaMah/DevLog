import 'package:flutter/material.dart';

import 'package:dev_log/core/password_policy.dart';
import 'package:dev_log/theme/app_theme.dart';

/// Four segments and a word, under a new-password field.
///
/// It shows the first thing [PasswordPolicy] objects to as it is typed, so a
/// password is never refused only after the form is submitted. While the
/// field is empty it renders the empty segments and nothing else - a
/// "too short" complaint about a field nobody has typed in yet reads as an
/// error the user caused.
class PasswordStrengthMeter extends StatelessWidget {
  const PasswordStrengthMeter({
    super.key,
    required this.password,
    this.username,
  });

  final String password;

  /// Passed through to [PasswordPolicy.evaluate] so the username check can
  /// run while typing, not just on submit.
  final String? username;

  @override
  Widget build(BuildContext context) {
    final empty = password.isEmpty;
    final assessment = PasswordPolicy.evaluate(password, username: username);
    final filled = empty ? 0 : assessment.strength.index + 1;
    final color = _colorFor(assessment.strength);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpacing.sm),
        Row(
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const SizedBox(width: 4),
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 4,
                  decoration: BoxDecoration(
                    color: i < filled ? color : AppColors.cardBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
            const SizedBox(width: AppSpacing.sm),
            SizedBox(
              // Fixed, so the segments don't resize as the word changes.
              width: 48,
              child: Text(
                empty ? "" : PasswordPolicy.labelFor(assessment.strength),
                style: AppTextStyles.mono.copyWith(
                  color: empty ? AppColors.textDisabled : color,
                  fontSize: 11,
                ),
              ),
            ),
          ],
        ),
        if (!empty && assessment.issues.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            PasswordPolicy.messageFor(assessment.issues.first),
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12,
              height: 1.4,
            ),
          ),
        ],
      ],
    );
  }

  Color _colorFor(PasswordStrength strength) {
    switch (strength) {
      case PasswordStrength.weak:
        return AppColors.danger;
      case PasswordStrength.fair:
        return AppColors.amber;
      case PasswordStrength.good:
        return AppColors.anchorFg;
      case PasswordStrength.strong:
        return AppColors.accent;
    }
  }
}
