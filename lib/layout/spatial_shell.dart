import 'dart:ui' as ui show Gradient;

import 'package:flutter/material.dart';

import 'package:dev_log/theme/app_theme.dart';

/// The room backdrop the app's glass surfaces sit on, from the 2026-11-25
/// Variant A mockup.
///
/// The mockup framed the app as a floating "spatial window" (chrome bar
/// with traffic-light dots, a gesture legend, a grab bar) inset inside a
/// room - a window drawn inside the real window. That reads as redundant
/// on desktop now that the OS window itself is rounded, so only the parts
/// the design actually needs are left: [RoomPassthrough] and the
/// cursor-following [_LiquidLight], which the glass panels blur against.
/// [child] fills the window directly.
class SpatialShell extends StatefulWidget {
  final Widget child;
  const SpatialShell({super.key, required this.child});

  @override
  State<SpatialShell> createState() => _SpatialShellState();
}

class _SpatialShellState extends State<SpatialShell> {
  final ValueNotifier<Offset?> _cursor = ValueNotifier(null);

  @override
  void dispose() {
    _cursor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: (e) => _cursor.value = e.localPosition,
      onExit: (_) => _cursor.value = null,
      // Expand, so the stack fills the window rather than sizing itself to
      // its children - [_LiquidLight] collapses to zero before the cursor
      // has moved, which would otherwise shrink the whole stack (and the
      // app inside it) to nothing.
      child: Stack(
        fit: StackFit.expand,
        children: [
          // No opaque fill above this - the app's own (glass) surfaces let
          // the room show through wherever they don't cover, same as the
          // mockup's `.app`/`.content` having no background of their own.
          // (RoomPassthrough itself falls back to a flat
          // AppColors.background in light mode.)
          const RoomPassthrough(),
          // The mockup's `.liquid-light` - a soft white glow that follows
          // the cursor, sitting BEHIND the content so the glass panels'
          // own blur picks it up (`.liquid-light`'s z-index:0 vs.
          // `.app`'s z-index:1).
          ValueListenableBuilder<Offset?>(
            valueListenable: _cursor,
            builder: (context, cursor, _) => _LiquidLight(cursor: cursor),
          ),
          widget.child,
        ],
      ),
    );
  }
}

/// A soft, cursor-following radial highlight - mirrors the mockup's
/// `.liquid-light` (a radial gradient centered on the mouse position,
/// white fading to transparent). Purely decorative, dark-mode only.
class _LiquidLight extends StatelessWidget {
  final Offset? cursor;
  const _LiquidLight({required this.cursor});

  @override
  Widget build(BuildContext context) {
    if (cursor == null || !AppColors.isDark) return const SizedBox.shrink();
    return IgnorePointer(
      child: CustomPaint(
        size: Size.infinite,
        painter: _LiquidLightPainter(cursor!),
      ),
    );
  }
}

class _LiquidLightPainter extends CustomPainter {
  final Offset center;
  const _LiquidLightPainter(this.center);

  @override
  void paint(Canvas canvas, Size size) {
    const radius = 460.0;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          Colors.white.withValues(alpha: 0.09),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.62],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  @override
  bool shouldRepaint(covariant _LiquidLightPainter oldDelegate) =>
      oldDelegate.center != center;
}

/// The room the spatial window floats in - a few soft, blurred glows over
/// a dark gradient, only shown in dark mode (the mockup has no light-mode
/// equivalent, like the rest of this redesign).
class RoomPassthrough extends StatelessWidget {
  const RoomPassthrough({super.key});

  @override
  Widget build(BuildContext context) {
    if (!AppColors.isDark) return ColoredBox(color: AppColors.background);
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF14110D), Color(0xFF0C0E0F), Color(0xFF0A0D0E)],
              stops: [0.0, 0.42, 1.0],
            ),
          ),
        ),
        // Mirrors the mockup's three `radial-gradient(900px 500px at 14%
        // -10%, color, transparent 55%)`-style washes on body::before -
        // CSS sizes those in FIXED pixels at a PERCENTAGE position, so they
        // stay the same size regardless of window size (a maximized desktop
        // window doesn't balloon them the way a widget-relative radius
        // would). Painted directly so size and position follow that exact
        // rule instead of scaling with the widget's own bounds.
        const IgnorePointer(
          child: CustomPaint(size: Size.infinite, painter: _RoomGlowPainter()),
        ),
      ],
    );
  }
}

class _RoomGlowPainter extends CustomPainter {
  const _RoomGlowPainter();

  // (centerXPct, centerYPct, radiusXPx, radiusYPx, color, alpha, transparentAtFraction)
  // CSS also applies `saturate(115%)` to the whole wash layer, making it
  // read more vivid than the raw rgba alpha alone - compensated here with
  // higher alpha and reach (more of the washes' bright core sits inside the
  // window) rather than replicating the saturation filter itself.
  static const _washes = [
    (0.14, 0.05, 900.0, 650.0, Color(0xFFFFD696), 0.26, 0.6),
    (0.92, 0.08, 700.0, 650.0, AppColors.accent, 0.2, 0.62),
    (0.50, 0.95, 1000.0, 600.0, Color(0xFF9C7850), 0.3, 0.65),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final (cxPct, cyPct, rx, ry, color, alpha, stop) in _washes) {
      final center = Offset(size.width * cxPct, size.height * cyPct);
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(1.0, ry / rx);
      final paint = Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          rx,
          [color.withValues(alpha: alpha), color.withValues(alpha: 0)],
          [0.0, stop],
        );
      canvas.drawCircle(Offset.zero, rx, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _RoomGlowPainter oldDelegate) => false;
}
