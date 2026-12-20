import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import 'common.dart';

/// A [Scaffold] whose top bar slides away while you scroll down and slides
/// back, animated, as soon as you scroll up, wherever you are in the list.
///
/// The bar only hides when the content really is long enough to scroll:
/// more than [_minOverflow] px beyond the screen, so bottom padding left
/// for the Add button never counts as content. Short screens keep a fixed
/// bar.
///
/// Pass a normal [AppBar] and a scrollable [body] (ListView, GridView,
/// CustomScrollView…). Use this for every screen with a top bar.
class HidingAppBarScaffold extends StatefulWidget {
  const HidingAppBarScaffold({
    super.key,
    required this.appBar,
    required this.body,
    this.floatingActionButton,
    this.pinned = false,
  });

  /// Forms: the bar (with its Save button) never hides.
  final bool pinned;

  final AppBar appBar;
  final Widget body;
  final Widget? floatingActionButton;

  @override
  State<HidingAppBarScaffold> createState() => _HidingAppBarScaffoldState();
}

class _HidingAppBarScaffoldState extends State<HidingAppBarScaffold>
    with SingleTickerProviderStateMixin {
  /// 1 = bar fully shown, 0 = fully hidden.
  late final AnimationController _bar = AnimationController(
    vsync: this,
    duration: Motion.medium,
    value: 1,
  );
  late final Animation<double> _curved =
      CurvedAnimation(parent: _bar, curve: Motion.move);
  bool _shown = true;

  double get _barHeight => widget.appBar.toolbarHeight ?? kToolbarHeight;

  /// Overflow below this is padding, not content worth scrolling to.
  static const _minOverflow = 160.0;

  @override
  void dispose() {
    _bar.dispose();
    super.dispose();
  }

  void _setShown(bool shown) {
    if (shown == _shown) return;
    _shown = shown;
    _bar.duration = Motion.of(context, Motion.medium);
    shown ? _bar.forward() : _bar.reverse();
  }

  /// Whether the content overflows enough to be worth hiding the bar.
  /// Measured as if the bar were fully shown, so hiding it (which gives the
  /// list more room) cannot flip the answer and make the bar flicker.
  bool _worthHiding(ScrollMetrics m) {
    final hiddenPart = (1 - _bar.value) * _barHeight;
    final overflow = m.maxScrollExtent - m.minScrollExtent + hiddenPart;
    return overflow > _minOverflow;
  }

  bool _onScroll(ScrollNotification n) {
    if (widget.pinned) return false;
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final m = n.metrics;
    if (!_worthHiding(m) || m.pixels <= m.minScrollExtent) {
      _setShown(true);
    } else if (n is ScrollUpdateNotification) {
      final delta = n.scrollDelta ?? 0;
      if (delta > 2) {
        _setShown(false);
      } else if (delta < -2) {
        _setShown(true);
      }
    }
    return false;
  }

  /// Content changed size (e.g. another month with fewer rows).
  bool _onMetrics(ScrollMetricsNotification n) {
    if (n.depth == 0 &&
        n.metrics.axis == Axis.vertical &&
        !_worthHiding(n.metrics)) {
      _setShown(true);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final barColor = theme.appBarTheme.backgroundColor ?? theme.colorScheme.surface;
    final statusBar = MediaQuery.paddingOf(context).top;

    return Scaffold(
      floatingActionButton: widget.floatingActionButton,
      body: Column(
        children: [
          // The status bar area stays put; only the bar below it moves.
          ColoredBox(color: barColor, child: SizedBox(height: statusBar, width: double.infinity)),
          ClipRect(
            child: AnimatedBuilder(
              animation: _curved,
              builder: (context, child) => Align(
                alignment: Alignment.bottomCenter,
                heightFactor: _curved.value,
                child: Opacity(opacity: _curved.value, child: child),
              ),
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: widget.appBar,
              ),
            ),
          ),
          Expanded(
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: _onMetrics,
                child: NotificationListener<ScrollNotification>(
                  onNotification: _onScroll,
                  child: widget.body,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}


/// The Save button of a form: a filled circle with a check, top right, next
/// to delete. Always visible (forms use a pinned bar), never under the
/// keyboard.
class SaveAction extends StatelessWidget {
  const SaveAction({super.key, required this.onPressed, this.tooltip = 'Save'});

  final VoidCallback? onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, right: 8),
        // The app's own green (money in), with a check in whichever of
        // white/black reads on it (white in light mode, dark in dark mode).
        child: Builder(builder: (context) {
          final green = creditColor(context);
          final onGreen = ThemeData.estimateBrightnessForColor(green) == Brightness.dark
              ? Colors.white
              : Colors.black87;
          return IconButton.filled(
            tooltip: tooltip,
            onPressed: onPressed,
            style: IconButton.styleFrom(backgroundColor: green, foregroundColor: onGreen),
            icon: const Icon(Icons.check, weight: 700),
          );
        }),
      );
}
