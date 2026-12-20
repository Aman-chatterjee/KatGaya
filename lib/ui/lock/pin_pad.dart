import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';

/// Full-screen layout for any PIN step: a header at the top, an optional
/// message, and the pad filling the rest of the screen.
class PinLayout extends StatelessWidget {
  const PinLayout({
    super.key,
    required this.title,
    this.subtitle,
    this.message,
    this.icon,
    required this.pad,
    this.footer,
  });

  final String title;
  final String? subtitle;
  final String? message;
  final IconData? icon;
  final Widget pad;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          children: [
            const Spacer(),
            FadeSlideIn(
              child: Column(children: [
                if (icon != null)
                  Icon(icon, size: 40, color: theme.colorScheme.primary),
                const SizedBox(height: 8),
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.medium),
                  transitionBuilder: fadeScaleTransition,
                  child: Text(title,
                      key: ValueKey(title),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(subtitle!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge),
                ],
              ]),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              child: Center(
                child: AnimatedSwitcher(
                  duration: Motion.of(context, Motion.fast),
                  transitionBuilder: fadeScaleTransition,
                  child: Text(message ?? '',
                      key: ValueKey(message),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      style: theme.textTheme.bodyMedium
                          ?.copyWith(color: theme.colorScheme.error)),
                ),
              ),
            ),
            // The pad takes at most ~70% of the height, centred lower down
            // where the thumb reaches.
            Flexible(
              flex: 7,
              child: FadeSlideIn(index: 2, child: Center(child: pad)),
            ),
            ?footer,
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// PIN dots and a number pad sized to the space it is given.
///
/// [onCompleted] runs once all digits are in. Return true when the PIN was
/// accepted; false shakes the dots and clears them.
class PinPad extends StatefulWidget {
  const PinPad({
    super.key,
    required this.onCompleted,
    this.length = 4,
    this.enabled = true,
    this.leftAction,
  });

  final Future<bool> Function(String pin) onCompleted;
  final int length;
  final bool enabled;

  /// Optional button left of 0, e.g. fingerprint.
  final Widget? leftAction;

  @override
  State<PinPad> createState() => _PinPadState();
}

class _PinPadState extends State<PinPad> with SingleTickerProviderStateMixin {
  String _pin = '';
  bool _busy = false;
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void dispose() {
    _shake.dispose();
    super.dispose();
  }

  Future<void> _press(String digit) async {
    if (!widget.enabled || _busy || _pin.length >= widget.length) return;
    HapticFeedback.selectionClick();
    setState(() => _pin += digit);
    if (_pin.length < widget.length) return;

    setState(() => _busy = true);
    var accepted = false;
    try {
      accepted = await widget.onCompleted(_pin);
    } finally {
      if (mounted) {
        if (!accepted) {
          HapticFeedback.heavyImpact();
          if (!Motion.reduced(context)) await _shake.forward(from: 0);
        }
        if (mounted) {
          setState(() {
            _pin = '';
            _busy = false;
          });
        }
      }
    }
  }

  void _backspace() {
    if (_busy || _pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _pin = _pin.substring(0, _pin.length - 1));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(builder: (context, c) {
      // Fit 3 keys across and ~5 key-heights down (4 rows + dots), capped
      // so the pad stays thumb-sized on large screens.
      final maxW = c.maxWidth.isFinite ? c.maxWidth : 320.0;
      final maxH = c.maxHeight.isFinite ? c.maxHeight : 480.0;
      final key = min(min(maxW / 3.6, maxH / 5.3), 84.0);
      final dot = (key * 0.18).clamp(12.0, 16.0);
      final digitStyle = Theme.of(context).textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w500,
            fontSize: key * 0.34,
          );

      Widget cell(Widget child) => SizedBox(
          width: key * 1.08, height: key, child: Center(child: child));

      Widget digitKey(String d) => cell(SizedBox(
            width: key * 0.84,
            height: key * 0.84,
            child: TextButton(
              style: TextButton.styleFrom(
                shape: const CircleBorder(),
                backgroundColor: scheme.surfaceContainerHigh,
                foregroundColor: scheme.onSurface,
                animationDuration: Motion.fast,
              ),
              onPressed: widget.enabled ? () => _press(d) : null,
              child: Text(d, style: digitStyle),
            ),
          ));

      final dots = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < widget.length; i++)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: dot * 0.75),
              child: AnimatedScale(
                // A filled dot pops slightly larger, then settles.
                scale: i < _pin.length ? 1.15 : 1.0,
                duration: Motion.of(context, Motion.fast),
                curve: Curves.easeOutBack,
                child: AnimatedContainer(
                  duration: Motion.of(context, Motion.fast),
                  curve: Motion.enter,
                  width: dot,
                  height: dot,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i < _pin.length ? scheme.primary : Colors.transparent,
                    border: Border.all(
                        color: i < _pin.length ? scheme.primary : scheme.outline,
                        width: 2),
                  ),
                ),
              ),
            ),
        ],
      );

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: key * 0.55,
            child: AnimatedBuilder(
              animation: _shake,
              child: dots,
              // Decaying side-to-side shake for a rejected PIN.
              builder: (context, child) => Transform.translate(
                offset: Offset(
                    sin(_shake.value * pi * 6) * 12 * (1 - _shake.value), 0),
                child: child,
              ),
            ),
          ),
          SizedBox(
            height: key * 0.3,
            // The bar exists only while busy, so nothing animates at rest.
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              child: _busy
                  ? Center(
                      child: SizedBox(
                          width: key * 1.4,
                          child: const LinearProgressIndicator()))
                  : const SizedBox.shrink(),
            ),
          ),
          for (final row in const [
            ['1', '2', '3'],
            ['4', '5', '6'],
            ['7', '8', '9'],
          ])
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [for (final d in row) digitKey(d)],
            ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              cell(IconTheme(
                data: IconThemeData(size: key * 0.4, color: scheme.primary),
                child: widget.leftAction ?? const SizedBox.shrink(),
              )),
              digitKey('0'),
              cell(IconButton(
                tooltip: 'Delete',
                iconSize: key * 0.32,
                onPressed: widget.enabled ? _backspace : null,
                icon: const Icon(Icons.backspace_outlined),
              )),
            ],
          ),
        ],
      );
    });
  }
}
