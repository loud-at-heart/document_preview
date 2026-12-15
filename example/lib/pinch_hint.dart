import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

/// Whether the zoom hint has been dismissed before: a marker file, so it survives
/// restarts without adding a preferences package to the example.
/// On web (no files) it lasts until the page reloads.
abstract final class PinchHintMemory {
  static bool _seenOnWeb = false;

  static Future<File> get _marker async =>
      File('${(await getApplicationSupportDirectory()).path}/pinch_hint_seen');

  static Future<bool> seen() async =>
      kIsWeb ? _seenOnWeb : (await _marker).exists();

  static Future<void> markSeen() async =>
      kIsWeb ? _seenOnWeb = true : (await _marker).create(recursive: true);
}

/// A coach mark over the preview: two fingertips pinch outward over a page that
/// grows with them, on a loop, with "Pinch to zoom" and a "Got it" button. Any tap
/// dismisses it. With reduced motion on (accessibility settings) it holds still.
class PinchHint extends StatefulWidget {
  const PinchHint({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  State<PinchHint> createState() => _PinchHintState();
}

class _PinchHintState extends State<PinchHint> with TickerProviderStateMixin {
  late final _loop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
  )..forward();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _loop.value = 0.6; // fingers apart, page enlarged: the gesture as a still
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _loop.dispose();
    _fade.dispose();
    super.dispose();
  }

  Future<void> _dismiss() async {
    await _fade.reverse();
    widget.onDismiss();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FadeTransition(
      opacity: _fade,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _dismiss,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: Colors.black.withValues(alpha: 0.62),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    label: 'Animation: two fingers spreading apart to zoom in',
                    child: SizedBox.square(
                      dimension: 160,
                      // assets/pinch_zoom.json when present (a LottieFiles animation),
                      // else the drawn gesture below. Reduced motion: first frame only.
                      child: Lottie.asset(
                        'assets/pinch_zoom.json',
                        animate: !MediaQuery.disableAnimationsOf(context),
                        errorBuilder: (_, _, _) => AnimatedBuilder(
                          animation: _loop,
                          builder: (_, _) => CustomPaint(
                            painter: _PinchPainter(
                              _loop.value,
                              theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Pinch to zoom',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'or double-tap to zoom in and out',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: _dismiss,
                    child: const Text('Got it'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One loop of the gesture, t from 0 to 1: fingers touch down (fade in), spread
/// apart while the page grows, lift (fade out), then a short rest.
class _PinchPainter extends CustomPainter {
  _PinchPainter(this.t, this.accent);

  final double t;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final spread = Curves.easeInOut.transform(
      ((t - 0.1) / 0.55).clamp(0.0, 1.0),
    );
    final opacity = t < 0.1
        ? t / 0.1
        : t < 0.7
        ? 1.0
        : t < 0.8
        ? 1 - (t - 0.7) / 0.1
        : 0.0;

    // The page, growing from 1x to 1.45x with the fingers.
    final scale = 1 + 0.45 * spread;
    final page = Rect.fromCenter(
      center: center,
      width: 64 * scale,
      height: 84 * scale,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(page, const Radius.circular(4)),
      Paint()..color = Colors.white,
    );
    final line = Paint()
      ..color = const Color(0xFFB8B6C4)
      ..strokeWidth = 3 * scale
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      final y = page.top + page.height * (0.22 + i * 0.16);
      final end = page.right - page.width * (i == 3 ? 0.45 : 0.18);
      canvas.drawLine(
        Offset(page.left + page.width * 0.18, y),
        Offset(end, y),
        line,
      );
    }

    // Two fingertips on a diagonal, moving apart, with trails behind them.
    const direction = Offset(0.7071, -0.7071); // up-right, unit length
    final distance = 14 + 46 * spread;
    for (final sign in const [1.0, -1.0]) {
      final tip = center + direction * distance * sign;
      final start = center + direction * 14.0 * sign;
      if (spread > 0) {
        canvas.drawLine(
          start,
          tip,
          Paint()
            ..color = Colors.white.withValues(alpha: 0.35 * opacity)
            ..strokeWidth = 18
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawCircle(
        tip,
        15,
        Paint()..color = accent.withValues(alpha: 0.35 * opacity),
      );
      canvas.drawCircle(
        tip,
        11,
        Paint()..color = Colors.white.withValues(alpha: opacity),
      );
    }

    // A ripple where the fingers land.
    if (t < 0.25) {
      final r = t / 0.25;
      canvas.drawCircle(
        center,
        14 + 30 * r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: 0.6 * (1 - r)),
      );
    }
  }

  @override
  bool shouldRepaint(_PinchPainter old) => old.t != t || old.accent != accent;
}
