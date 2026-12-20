import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../data/plans.dart';
import '../../plans/matching.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import 'recurring_form.dart';

/// Money that comes or goes on a schedule, and what's due next.
class RecurringScreen extends StatelessWidget {
  const RecurringScreen({super.key});

  static void open(BuildContext context, [Recurring? item]) {
    final repo = RepoScope.read(context);
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: RecurringForm(item: item))));
  }

  /// "due in 3 days", "due today", "3 days overdue".
  static String when(Recurring r, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final days = DateTime(r.nextDue.year, r.nextDue.month, r.nextDue.day).difference(today).inDays;
    final verb = r.type == TxType.income ? 'expected' : 'due';
    if (days < 0) return '${-days} day${days == -1 ? '' : 's'} late';
    if (days == 0) return '$verb today';
    if (days == 1) return '$verb tomorrow';
    if (days < 31) return '$verb in $days days';
    return '$verb ${DateFormat('d MMM').format(r.nextDue)}';
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final now = DateTime.now();
    final items = repo.recurring();
    final found = findRecurring(repo, now: now);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final out = items.where((r) => r.type == TxType.expense);
    final monthlyOut = out.fold<double>(0, (s, r) => s + r.amount * r.every.perYear / 12).round();
    final monthlyIn = items
        .where((r) => r.type == TxType.income)
        .fold<double>(0, (s, r) => s + r.amount * r.every.perYear / 12)
        .round();
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Recurring')),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'add-recurring',
        onPressed: () => open(context),
        icon: const Icon(Icons.add),
        label: const Text('Add'),
      ),
      body: items.isEmpty && found.isEmpty
          ? const EmptyState(
              icon: Icons.event_repeat,
              title: 'Nothing recurring yet',
              message: 'Add rent, EMIs, SIPs, subscriptions or salary to get reminded before they\'re '
                  'due. Payments that repeat show up here by themselves after a few months.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                if (items.isNotEmpty)
                  item(Card(
                    color: scheme.primaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Row(
                        children: [
                          for (final (label, v) in [('Goes out a month', monthlyOut), ('Comes in a month', monthlyIn)])
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(label,
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(color: scheme.onPrimaryContainer)),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: AnimatedMoney(v,
                                        style: theme.textTheme.headlineSmall?.copyWith(
                                            fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  )),
                if (found.isNotEmpty) ...[
                  item(const SectionHeader('Found in your payments')),
                  for (final r in found.take(8)) item(_Found(r)),
                ],
                if (items.isNotEmpty) item(const SectionHeader('Coming up')),
                for (final r in items)
                  item(Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(r.type == TxType.income ? Icons.south_west : Icons.north_east,
                          color: r.type == TxType.income ? creditColor(context) : debitColor(context)),
                      title: Text(r.title),
                      subtitle: Text([
                        when(r, now),
                        r.every.label.toLowerCase(),
                        if (r.lastPaid != null) 'last paid ${DateFormat('d MMM').format(r.lastPaid!)}',
                      ].join(' · ')),
                      trailing: Text(formatMoney(r.amount), style: theme.textTheme.titleSmall),
                      onTap: () => open(context, r),
                    ),
                  )),
              ],
            ),
    );
  }
}

class _Found extends StatelessWidget {
  const _Found(this.r);

  final Recurring r;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.read(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = scheme.onSecondaryContainer;
    return Card(
      color: scheme.secondaryContainer,
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('${r.title} · ${formatMoney(r.amount)} ${r.every.per}',
                style: theme.textTheme.titleSmall?.copyWith(color: on)),
            Text('Next one ${DateFormat('d MMM').format(r.nextDue)}, if it keeps going',
                style: theme.textTheme.bodySmall?.copyWith(color: on)),
            // Buttons drop below each other if the screen is narrow.
            OverflowBar(
              alignment: MainAxisAlignment.end,
              overflowAlignment: OverflowBarAlignment.end,
              spacing: 4,
              children: [
                TextButton(
                  onPressed: () => ignoreRecurring(repo, r),
                  child: Text('Not recurring', style: TextStyle(color: on)),
                ),
                FilledButton(onPressed: () => RecurringScreen.open(context, r), child: const Text('Add')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
