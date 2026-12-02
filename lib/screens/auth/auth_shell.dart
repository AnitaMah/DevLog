import 'dart:async';

import 'package:flutter/material.dart';

import 'package:dev_log/components/svg_icon.dart';
import 'package:dev_log/core/auth_service.dart';
import 'package:dev_log/layout/spatial_shell.dart';
import 'package:dev_log/theme/app_theme.dart';

/// The frame every auth screen sits in: the same room backdrop the rest of
/// the app uses, with one centred glass card on it.
///
/// These screens are the first thing shown before the shell with its sidebar
/// exists, so they can't reuse [DashboardScreen]'s layout - but they do reuse
/// its [SpatialShell], so the window looks the same before and after signing
/// in rather than switching backgrounds at the door.
class AuthShell extends StatelessWidget {
  /// The mono breadcrumb above the title (`~/login`), matching the `~/path`
  /// label every other screen leads with.
  final String path;

  final String title;
  final String subtitle;
  final List<Widget> children;

  const AuthShell({
    super.key,
    required this.path,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SpatialShell(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.xl),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: GlassPanel(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _Brand(),
                        const SizedBox(height: AppSpacing.xl),
                        Text(
                          path,
                          style: AppTextStyles.mono.copyWith(
                            color: AppColors.accent,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(title, style: AppTextStyles.title),
                        const SizedBox(height: AppSpacing.xs),
                        Text(subtitle, style: AppTextStyles.body),
                        const SizedBox(height: AppSpacing.xl),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.accent,
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          child: Text(
            "DL",
            style: AppTextStyles.mono.copyWith(
              color: AppColors.accentOnColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Text(
          "DevLog",
          style: AppTextStyles.sectionTitle.copyWith(letterSpacing: -0.2),
        ),
      ],
    );
  }
}

/// A labelled glass text field - the auth screens' input, matching
/// [SearchBarWidget]'s glass surface rather than a flat Material field.
///
/// With [obscure] set it hides what is typed and offers its own show/hide
/// toggle: a password typed blind into a field that then refuses it is the
/// most common way these screens waste someone's time.
class AuthField extends StatefulWidget {
  final String label;
  final TextEditingController controller;
  final String? hintText;

  /// Leading icon name under `assets/icons/`, or null for no icon.
  final String? icon;

  final bool obscure;
  final bool autofocus;
  final bool enabled;
  final TextInputAction textInputAction;
  final VoidCallback? onSubmitted;
  final ValueChanged<String>? onChanged;

  /// Monospace input, for values read off a screen and typed back in
  /// character by character (the recovery code).
  final bool mono;

  const AuthField({
    super.key,
    required this.label,
    required this.controller,
    this.hintText,
    this.icon,
    this.obscure = false,
    this.autofocus = false,
    this.enabled = true,
    this.textInputAction = TextInputAction.next,
    this.onSubmitted,
    this.onChanged,
    this.mono = false,
  });

  @override
  State<AuthField> createState() => _AuthFieldState();
}

class _AuthFieldState extends State<AuthField> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    final style = widget.mono
        ? AppTextStyles.mono.copyWith(color: AppColors.textPrimary, fontSize: 14)
        : TextStyle(color: AppColors.textPrimary, fontSize: 14);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: AppTextStyles.smallText.copyWith(
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        GlassPanel(
          heavy: true,
          borderRadius: BorderRadius.circular(AppRadius.input),
          child: SizedBox(
            height: 44,
            child: TextField(
              controller: widget.controller,
              obscureText: widget.obscure && !_revealed,
              autofocus: widget.autofocus,
              enabled: widget.enabled,
              textInputAction: widget.textInputAction,
              onSubmitted: widget.onSubmitted == null
                  ? null
                  : (_) => widget.onSubmitted!(),
              onChanged: widget.onChanged,
              style: style,
              decoration: InputDecoration(
                hintText: widget.hintText,
                hintStyle: TextStyle(
                  color: AppColors.textDisabled,
                  fontSize: 14,
                ),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                ),
                prefixIcon: widget.icon == null
                    ? null
                    : SvgIcon(
                        widget.icon!,
                        size: 16,
                        color: AppColors.textDisabled,
                      ),
                prefixIconConstraints: const BoxConstraints(
                  minWidth: 38,
                  minHeight: 16,
                ),
                suffixIcon: widget.obscure ? _buildRevealToggle() : null,
                suffixIconConstraints: const BoxConstraints(
                  minWidth: 56,
                  minHeight: 20,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// No eye icon exists in the icon set, so the toggle is a mono word - which
  /// also reads unambiguously, unlike a struck-through eye.
  Widget _buildRevealToggle() {
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.sm),
      child: TextButton(
        onPressed: () => setState(() => _revealed = !_revealed),
        style: TextButton.styleFrom(
          foregroundColor: AppColors.textDisabled,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          minimumSize: const Size(0, 28),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(
          _revealed ? "hide" : "show",
          style: AppTextStyles.mono.copyWith(fontSize: 11),
        ),
      ),
    );
  }
}

/// The accent-filled submit button, full width, with the app's hover sheen.
/// [busy] swaps the label for a spinner and blocks the tap - every auth call
/// spends a deliberate ~310k KDF iterations, which is long enough to look
/// broken without this.
class AuthPrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  const AuthPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: LiquidSheen(
        borderRadius: BorderRadius.circular(AppRadius.button),
        child: ElevatedButton(
          onPressed: busy ? null : onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.accent,
            foregroundColor: AppColors.accentOnColor,
            disabledBackgroundColor: AppColors.accent.withValues(alpha: 0.5),
            disabledForegroundColor: AppColors.accentOnColor,
            minimumSize: const Size(0, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.button),
            ),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.accentOnColor,
                  ),
                )
              : Text(label),
        ),
      ),
    );
  }
}

/// A quiet text link for the secondary way out of a screen ("Create one",
/// "Use a recovery code").
class AuthLinkButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const AuthLinkButton({super.key, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accent,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        minimumSize: const Size(0, 32),
        textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
      ),
      child: Text(label),
    );
  }
}

/// An inline banner under the fields: red for a refusal, amber for a warning,
/// mint for something that went through.
enum AuthBannerKind { error, warning, success }

class AuthBanner extends StatelessWidget {
  final String message;
  final AuthBannerKind kind;

  const AuthBanner({
    super.key,
    required this.message,
    this.kind = AuthBannerKind.error,
  });

  @override
  Widget build(BuildContext context) {
    final (fg, bg, icon) = switch (kind) {
      AuthBannerKind.error => (AppColors.danger, AppColors.dangerBg, 'warning'),
      AuthBannerKind.warning => (AppColors.amber, AppColors.amberBg, 'warning'),
      AuthBannerKind.success => (AppColors.anchorFg, AppColors.anchorBg, 'check'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: SvgIcon(icon, size: 14, color: fg),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: fg, fontSize: 13, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// Counts down to [until] once a second, so a throttled or locked account
/// says how much longer instead of just refusing. Renders nothing once the
/// wait is over, and calls [onElapsed] so the screen can re-enable its form.
class AuthCountdown extends StatefulWidget {
  final DateTime until;
  final VoidCallback? onElapsed;

  const AuthCountdown({super.key, required this.until, this.onElapsed});

  @override
  State<AuthCountdown> createState() => _AuthCountdownState();
}

class _AuthCountdownState extends State<AuthCountdown> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(AuthCountdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.until != widget.until) _start();
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
      if (!_remaining.isNegative && _remaining.inSeconds > 0) return;
      _timer?.cancel();
      widget.onElapsed?.call();
    });
  }

  Duration get _remaining => widget.until.difference(DateTime.now());

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final left = _remaining;
    if (left.inSeconds <= 0) return const SizedBox.shrink();
    return AuthBanner(
      kind: AuthBannerKind.warning,
      message: "Too many attempts. Try again in ${formatWait(left)}.",
    );
  }
}

/// "45 seconds" / "2 minutes" / "1 minute 30 seconds" - whole units only,
/// since the exact second isn't the point.
String formatWait(Duration left) {
  final seconds = left.inSeconds.clamp(1, 1 << 30);
  if (seconds < 60) return "$seconds second${seconds == 1 ? '' : 's'}";
  final minutes = seconds ~/ 60;
  final rest = seconds % 60;
  final minutePart = "$minutes minute${minutes == 1 ? '' : 's'}";
  if (rest == 0) return minutePart;
  return "$minutePart $rest second${rest == 1 ? '' : 's'}";
}

/// What to put on screen for a refusal from [AuthService].
///
/// [AuthFailure.wrongCredentials] deliberately says nothing about which half
/// was wrong, matching the service's refusal to distinguish an unknown
/// username from a bad password.
String authFailureMessage(AuthFailure failure, {DateTime? blockedUntil}) {
  switch (failure) {
    case AuthFailure.usernameEmpty:
      return "Enter a username.";
    case AuthFailure.usernameTaken:
      return "That username is already taken on this device.";
    case AuthFailure.passwordEmpty:
      return "Enter a password.";
    case AuthFailure.wrongCredentials:
      return "Wrong username or password.";
    case AuthFailure.accountLocked:
      final until = blockedUntil;
      if (until == null) return "This account is locked. Try again later.";
      return "Too many attempts. Try again in "
          "${formatWait(until.difference(DateTime.now()))}.";
    case AuthFailure.notSignedIn:
      return "That session has ended. Sign in again.";
    case AuthFailure.passwordUnchanged:
      return "The new password has to differ from the current one.";
    case AuthFailure.recoveryCodeMalformed:
      return "That doesn't look like a recovery code - 8 groups of 4 characters.";
    case AuthFailure.recoveryCodeWrong:
      return "That recovery code doesn't match this account.";
    case AuthFailure.noRecoveryCode:
      return "This account has no recovery code issued.";
  }
}
