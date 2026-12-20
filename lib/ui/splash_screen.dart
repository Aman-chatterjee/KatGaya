import 'package:material_ui/material_ui.dart';

import 'motion.dart';
import 'widgets/brand.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key, required this.tagline});

  final String tagline;

  /// Splash content is drawn 5% larger than the base text styles.
  static const _scale = 1.05;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final title = theme.textTheme.displaySmall!;
    final taglineStyle = theme.textTheme.titleMedium!;

    return Scaffold(
      backgroundColor: scheme.primaryContainer,
      body: SafeArea(
        child: Stack(
          children: [
            // Logo, name and tagline sit in the exact middle of the screen.
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _LogoPop(child: KatMark(size: 120 * _scale)),
                    const SizedBox(height: 20 * _scale),
                    FadeSlideIn(
                      index: 3,
                      child: KatWordmark(
                        fontSize: title.fontSize! * _scale * 1.15,
                        kat: scheme.onPrimaryContainer,
                        gaya: scheme.tertiary,
                      ),
                    ),
                    const SizedBox(height: 16 * _scale),
                    FadeSlideIn(
                      index: 6,
                      duration: Motion.slow,
                      child: Text(
                        tagline,
                        textAlign: TextAlign.center,
                        style: taglineStyle.copyWith(
                          fontSize: taglineStyle.fontSize! * _scale,
                          fontStyle: FontStyle.italic,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 40,
              child: Center(
                child: SizedBox(
                  width: 140,
                  child: LinearProgressIndicator(
                    color: scheme.primary,
                    backgroundColor: scheme.primary.withValues(alpha: 0.2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The logo grows in with a small overshoot, then settles.
class _LogoPop extends StatelessWidget {
  const _LogoPop({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Motion.reduced(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Motion.slow,
      curve: Curves.easeOutBack,
      child: child,
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.scale(scale: 0.6 + 0.4 * t, child: child),
      ),
    );
  }
}
