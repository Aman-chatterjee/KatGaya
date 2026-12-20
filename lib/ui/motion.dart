import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/money.dart';

/// KatGaya's motion system. Every animated element in the app uses these
/// durations and curves so movement feels the same everywhere.
/// See docs/MOTION.md for when to use which.
abstract final class Motion {
  /// Small state changes: a dot filling, a chip selecting, icon swaps.
  static const fast = Duration(milliseconds: 150);

  /// Most transitions: screens, cards appearing, switching content.
  static const medium = Duration(milliseconds: 300);

  /// Larger reveals: splash, numbers counting up.
  static const slow = Duration(milliseconds: 600);

  /// Delay between items that appear one after another.
  static const stagger = Duration(milliseconds: 45);

  /// Things arriving on screen: fast start, gentle stop.
  static const enter = Curves.easeOutCubic;

  /// Things leaving the screen.
  static const exit = Curves.easeInCubic;

  /// Things moving from one place to another on screen.
  static const move = Curves.easeInOutCubic;

  /// How far (in logical pixels) entering elements travel upwards.
  static const rise = 16.0;

  /// True when the user has asked the phone to reduce animations.
  static bool reduced(BuildContext context) =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// [d], or zero when animations are reduced.
  static Duration of(BuildContext context, Duration d) =>
      reduced(context) ? Duration.zero : d;
}

/// Page transition for every pushed screen: the new screen fades in while
/// rising slightly; the screen underneath recedes a little.
class KatPageTransitionsBuilder extends PageTransitionsBuilder {
  const KatPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (Motion.reduced(context)) return child;
    final incoming = CurvedAnimation(
        parent: animation, curve: Motion.enter, reverseCurve: Motion.exit);
    final underneath =
        CurvedAnimation(parent: secondaryAnimation, curve: Motion.move);
    return FadeTransition(
      opacity: incoming,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.03), end: Offset.zero)
            .animate(incoming),
        child: ScaleTransition(
          scale: Tween(begin: 1.0, end: 0.97).animate(underneath),
          child: FadeTransition(
            opacity: Tween(begin: 1.0, end: 0.7).animate(underneath),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Fades a widget in while it rises into place, once, when it first
/// appears. [index] staggers items in a list or column.
class FadeSlideIn extends StatelessWidget {
  const FadeSlideIn({
    super.key,
    required this.child,
    this.index = 0,
    this.duration = Motion.medium,
    this.rise = Motion.rise,
  });

  final Widget child;
  final int index;
  final Duration duration;
  final double rise;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    // Stagger by stretching the animation and starting it later inside it.
    final delay = Motion.stagger * math.min(index, 8);
    final total = duration + delay;
    final start = delay.inMilliseconds / total.inMilliseconds;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: total,
      curve: Interval(start, 1, curve: Motion.enter),
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
            offset: Offset(0, (1 - t) * rise), child: child),
      ),
    );
  }
}

/// Shows a rupee amount that counts up from zero when it first appears
/// and glides to the new value whenever it changes.
class AnimatedMoney extends StatelessWidget {
  const AnimatedMoney(this.paise, {super.key, this.style, this.prefix = ''});

  final int paise;
  final TextStyle? style;
  final String prefix;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: paise.toDouble()),
      duration: Motion.of(context, Motion.slow),
      curve: Motion.enter,
      builder: (context, v, _) =>
          Text('$prefix${formatMoney(v.round())}', style: style),
    );
  }
}

/// Cross-fade with a slight scale, for swapping one widget for another
/// (buttons, whole screens, empty vs. filled states).
Widget fadeScaleTransition(Widget child, Animation<double> animation) {
  final curved = CurvedAnimation(parent: animation, curve: Motion.enter);
  return FadeTransition(
    opacity: curved,
    child: ScaleTransition(
        scale: Tween(begin: 0.96, end: 1.0).animate(curved), child: child),
  );
}
