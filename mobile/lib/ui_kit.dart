import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'theme_palettes.dart';

/// Trigger subtle haptic feedback only when enabled in user preferences.
void pocketHaptic(bool enabled, {bool light = true}) {
  if (!enabled) return;
  if (light) {
    HapticFeedback.selectionClick();
  } else {
    HapticFeedback.lightImpact();
  }
}

/// Static halo status dot (no infinite animation so widget tests settle cleanly).
class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final halo = size + 5;
    return SizedBox(
      width: halo,
      height: halo,
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color.withValues(alpha: 0.18),
          ),
          child: SizedBox(
            width: halo,
            height: halo,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
                child: SizedBox(width: size, height: size),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lightweight 1-second timer mounted only while an agent turn is running.
class LiveElapsedText extends StatefulWidget {
  const LiveElapsedText({super.key, this.style, this.prefix = ''});

  final TextStyle? style;
  final String prefix;

  @override
  State<LiveElapsedText> createState() => _LiveElapsedTextState();
}

class _LiveElapsedTextState extends State<LiveElapsedText> {
  final Stopwatch _watch = Stopwatch()..start();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _watch.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final secs = _watch.elapsed.inSeconds;
    final mins = secs ~/ 60;
    final rem = (secs % 60).toString().padLeft(2, '0');
    final text = '${widget.prefix}$mins:$rem';
    return Text(
      text,
      style: (widget.style ?? Theme.of(context).textTheme.labelSmall)?.copyWith(
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}

/// Compact rounded badge pill for runtime tags, context sizes, branches and diffs.
class PillBadge extends StatelessWidget {
  const PillBadge({
    super.key,
    required this.label,
    this.color,
    this.background,
    this.borderColor,
    this.icon,
    this.mono = false,
  });

  final String label;
  final Color? color;
  final Color? background;
  final Color? borderColor;
  final IconData? icon;
  final bool mono;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final fg = color ?? t.inkMuted;
    final bg = background ?? t.surfaceElevated;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor ?? t.hairline, width: 0.8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: fg),
              const SizedBox(width: 3),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                  fontFamily: mono ? 'Maple' : null,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Clean card with 1px hairline border and subtle light-mode depth.
class HairlineCard extends StatelessWidget {
  const HairlineCard({
    super.key,
    required this.child,
    this.color,
    this.borderColor,
    this.radius = 20,
    this.borderWidth = 1.0,
  });

  final Widget child;
  final Color? color;
  final Color? borderColor;
  final double radius;
  final double borderWidth;

  @override
  Widget build(BuildContext context) {
    final t = tokensOf(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        boxShadow: dark
            ? null
            : const [
                BoxShadow(
                  color: Color(0x0A0F1D2C),
                  blurRadius: 10,
                  offset: Offset(0, 2),
                ),
              ],
      ),
      child: Material(
        color: color ?? t.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: borderColor ?? t.hairline, width: borderWidth),
        ),
        child: child,
      ),
    );
  }
}
