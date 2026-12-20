import 'package:material_ui/material_ui.dart';

import '../../capture/gaps.dart' show gapNotePrefix, isGapKey;
import '../../capture/ingest.dart' show aiNotePrefix;
import '../../data/models.dart';
import '../../data/repository.dart';
import '../motion.dart';
import '../scopes.dart';
import '../transactions/txn_form.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';

/// Transactions that were captured automatically and not yet looked at.
/// Swipe right to accept, left to reject (each card shows a green edge on
/// the left and a red edge on the right as the hint); tap to edit. Both
/// swipes can be undone.
class ReviewScreen extends StatelessWidget {
  const ReviewScreen({super.key});

  void _edit(BuildContext context, Repository repo, Txn t) =>
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: TxnForm(txn: t)),
      ));

  void _accept(BuildContext context, Repository repo, Txn t) {
    if (_aiNote(t) != null) {
      // Accepted as it is: the AI's doubt is answered.
      repo.saveTxn(t.copyWith(
          note: t.note.split('\n').where((l) => !l.startsWith(aiNotePrefix)).join('\n').trim()));
    }
    repo.markReviewed([t.id]);
    _undoBar(context, 'Accepted', () => repo.markUnreviewed([t.id]));
  }

  void _reject(BuildContext context, Repository repo, Txn t) {
    repo.rejectCapture(t);
    _undoBar(context, 'Rejected. It won\'t be added again.', () => repo.undoReject(t));
  }

  void _undoBar(BuildContext context, String text, VoidCallback undo) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        action: SnackBarAction(label: 'Undo', onPressed: undo),
        // With an action, Flutter keeps the bar until it's dismissed.
        // Undo is a quick chance, not a question that waits.
        persist: false,
        duration: const Duration(seconds: 4),
      ));
  }

  Future<void> _acceptAll(BuildContext context, Repository repo, List<Txn> txns) async {
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Accept all ${txns.length}?'),
        content: const Text('Only do this if you have looked through the list.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Accept all')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final ids = txns.map((t) => t.id).toList();
    repo.markReviewed(ids);
    _undoBar(context, '${ids.length} accepted', () => repo.markUnreviewed(ids));
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final txns = repo.newTransactions();
    final accounts = {for (final a in repo.accounts(includeArchived: true)) a.id: a};
    final categories = repo.categoryMap();
    final theme = Theme.of(context);
    final green = creditColor(context);
    final red = theme.colorScheme.error;

    return HidingAppBarScaffold(
      appBar: AppBar(
        title: const Text('Review new'),
        actions: [
          if (txns.isNotEmpty)
            TextButton(
              onPressed: () => _acceptAll(context, repo, txns),
              child: const Text('Accept all'),
            ),
        ],
      ),
      body: txns.isEmpty
          ? const EmptyState(
              icon: Icons.task_alt,
              title: 'All caught up',
              message: 'New transactions from SMS and notifications appear here.',
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(
                    children: [
                      Icon(Icons.swipe_right_alt, color: green, size: 20),
                      const SizedBox(width: 6),
                      const Expanded(child: Text('Swipe right to accept, left to reject. Tap to edit.')),
                      Icon(Icons.swipe_left_alt, color: red, size: 20),
                    ],
                  ),
                ),
                for (final (i, t) in txns.indexed)
                  FadeSlideIn(
                    key: ValueKey(t.id),
                    index: i,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: ResistantSwipe(
                          key: ValueKey('d-${t.id}'),
                          background: _SwipeBackground(
                              color: green, icon: Icons.check, label: 'Accept', start: true),
                          secondaryBackground: _SwipeBackground(
                              color: red, icon: Icons.close, label: 'Reject', start: false),
                          onSwipedRight: () => _accept(context, repo, t),
                          onSwipedLeft: () => _reject(context, repo, t),
                          child: _ReviewCard(
                            green: green,
                            red: red,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                TxnTile(
                                  txn: t,
                                  accounts: accounts,
                                  categories: categories,
                                  onTap: () => _edit(context, repo, t),
                                ),
                                if (_aiNote(t) case final note?) _AiNote(note, gap: isGapKey(t.sourceKey)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}

/// A review card: the app's green on the left edge (swipe right, accept)
/// and its red on the right edge (swipe left, reject).
String? _aiNote(Txn t) {
  for (final l in t.note.split('\n')) {
    if (l.startsWith(aiNotePrefix)) return l.substring(aiNotePrefix.length);
    if (l.startsWith(gapNotePrefix)) return l.substring(gapNotePrefix.length);
  }
  return null;
}

/// What the on-device AI noticed about this one.
class _AiNote extends StatelessWidget {
  const _AiNote(this.text, {this.gap = false});
  final String text;
  final bool gap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(gap ? Icons.account_balance_outlined : Icons.auto_awesome,
              size: 16, color: scheme.tertiary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.green, required this.red, required this.child});

  final Color green;
  final Color red;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(color: green, child: const SizedBox(width: 5)),
              Expanded(child: child),
              ColoredBox(color: red.withValues(alpha: 0.85), child: const SizedBox(width: 5)),
            ],
          ),
        ),
      );
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground(
      {required this.color, required this.icon, required this.label, required this.start});

  final Color color;
  final IconData icon;
  final String label;
  final bool start;

  @override
  Widget build(BuildContext context) {
    final on = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black87;
    final content = [
      Icon(icon, color: on),
      const SizedBox(width: 8),
      Text(label, style: TextStyle(color: on, fontWeight: FontWeight.w600)),
    ];
    return ColoredBox(
      color: color,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(
          mainAxisAlignment: start ? MainAxisAlignment.start : MainAxisAlignment.end,
          children: start ? content : content.reversed.toList(),
        ),
      ),
    );
  }
}

/// A sideways swipe that is hard to trigger by accident: the first
/// [deadZone] px of finger movement barely move the card (stiff start), and
/// it only commits past [commitAt] of the width (or on a firm flick once a
/// quarter of the way). Anything less springs back. Vertical scrolling wins
/// over it, so scrolling the list never starts a swipe.
class ResistantSwipe extends StatefulWidget {
  const ResistantSwipe({
    super.key,
    required this.child,
    required this.background,
    required this.secondaryBackground,
    required this.onSwipedRight,
    required this.onSwipedLeft,
  });

  final Widget child;

  /// Shown when dragging right (start to end).
  final Widget background;

  /// Shown when dragging left.
  final Widget secondaryBackground;
  final VoidCallback onSwipedRight;
  final VoidCallback onSwipedLeft;

  static const deadZone = 32.0;
  static const stiffness = 0.2;
  static const commitAt = 0.45;

  /// Card offset for a finger movement of [drag] px.
  static double offsetFor(double drag) {
    final d = drag.abs();
    final o = d <= deadZone ? d * stiffness : deadZone * stiffness + (d - deadZone);
    return drag.sign * o;
  }

  @override
  State<ResistantSwipe> createState() => _ResistantSwipeState();
}

class _ResistantSwipeState extends State<ResistantSwipe> with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(vsync: this);
  double _drag = 0;
  double _offset = 0;
  Animation<double>? _tween;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      if (_tween != null) setState(() => _offset = _tween!.value);
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    if (_anim.isAnimating) return;
    setState(() {
      _drag += d.delta.dx;
      _offset = ResistantSwipe.offsetFor(_drag);
    });
  }

  Future<void> _end(DragEndDetails d, double width) async {
    final progress = _offset.abs() / width;
    final v = d.primaryVelocity ?? 0;
    final fling = v.abs() > 1500 && v.sign == _offset.sign && progress > 0.25;
    final commit = progress >= ResistantSwipe.commitAt || fling;
    final target = commit ? _offset.sign * width : 0.0;
    _tween = Tween(begin: _offset, end: target)
        .animate(CurvedAnimation(parent: _anim, curve: commit ? Motion.exit : Motion.move));
    _anim.duration = Motion.of(context, commit ? Motion.fast : Motion.medium);
    final right = _offset > 0;
    await _anim.forward(from: 0);
    _drag = 0;
    if (!mounted) return;
    if (commit) {
      right ? widget.onSwipedRight() : widget.onSwipedLeft();
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final width = box.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragUpdate: _update,
          onHorizontalDragEnd: (d) => _end(d, width),
          child: Stack(
            children: [
              if (_offset != 0)
                Positioned.fill(
                  child: Opacity(
                    // Fades in as the card leaves the stiff start.
                    opacity: (_offset.abs() / (width * ResistantSwipe.commitAt)).clamp(0.25, 1.0),
                    child: _offset > 0 ? widget.background : widget.secondaryBackground,
                  ),
                ),
              Transform.translate(offset: Offset(_offset, 0), child: widget.child),
            ],
          ),
        );
      });
}
