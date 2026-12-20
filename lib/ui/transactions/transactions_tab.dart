import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import 'txn_form.dart';
import '../widgets/hiding_scaffold.dart';

class TransactionsTab extends StatefulWidget {
  const TransactionsTab({super.key, this.jumpToMonth});

  /// Search sets this to show the month of a chosen transaction.
  final ValueNotifier<DateTime?>? jumpToMonth;

  @override
  State<TransactionsTab> createState() => _TransactionsTabState();
}

class _TransactionsTabState extends State<TransactionsTab> {
  DateTime _month = monthStart(DateTime.now());

  bool get _isCurrent => isSameMonth(_month, DateTime.now());

  @override
  void initState() {
    super.initState();
    widget.jumpToMonth?.addListener(_jump);
  }

  @override
  void dispose() {
    widget.jumpToMonth?.removeListener(_jump);
    super.dispose();
  }

  void _jump() {
    final m = widget.jumpToMonth?.value;
    if (m != null && mounted) setState(() => _month = monthStart(m));
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final txns = repo.transactions(from: _month, to: nextMonth(_month));
    final totals = repo.totals(_month, nextMonth(_month));
    final accounts = {for (final a in repo.accounts(includeArchived: true)) a.id: a};
    final categories = repo.categoryMap();

    final groups = <DateTime, List<Txn>>{};
    for (final t in txns) {
      groups.putIfAbsent(dayOf(t.occurredAt), () => []).add(t);
    }

    return HidingAppBarScaffold(
      appBar: AppBar(
        title: const Text('Transactions'),
        actions: [
          IconButton(
            tooltip: 'Previous month',
            onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1)),
            icon: const Icon(Icons.chevron_left),
          ),
          TextButton(
            onPressed: _isCurrent ? null : () => setState(() => _month = monthStart(DateTime.now())),
            child: Text(formatMonth(_month)),
          ),
          IconButton(
            tooltip: 'Next month',
            onPressed: _isCurrent ? null : () => setState(() => _month = nextMonth(_month)),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  _Total(label: 'Spent', value: totals.spent, color: debitColor(context)),
                  const SizedBox(width: 12),
                  _Total(label: 'Income', value: totals.income, color: creditColor(context)),
                ],
              ),
            ),
          ),
          if (txns.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: EmptyState(
                icon: Icons.receipt_long_outlined,
                title: 'Nothing in ${formatMonth(_month)}',
                message: 'Tap "Add" to record an expense, income or transfer.',
              ),
            )
          else
            for (final e in groups.entries) ...[
              SliverToBoxAdapter(
                child: SectionHeader(formatDayHeading(e.key),
                    trailing: Text(
                      _dayNet(e.value),
                      style: theme.textTheme.labelLarge
                          ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    )),
              ),
              SliverList.builder(
                itemCount: e.value.length,
                itemBuilder: (context, i) {
                  final t = e.value[i];
                  return FadeSlideIn(
                    key: ValueKey(t.id),
                    index: i,
                    child: TxnTile(
                    txn: t,
                    accounts: accounts,
                    categories: categories,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: (_) => RepoScope(repo: repo, child: TxnForm(txn: t)),
                    )),
                  ));
                },
              ),
            ],
          // Room under the last row for the Add button (not needed when
          // empty: it would make an empty page scrollable).
          if (txns.isNotEmpty)
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
        ],
      ),
    );
  }

  String _dayNet(List<Txn> txns) {
    final spent = txns
        // Money into investments or taken out as cash isn't spent.
        .where((t) => t.type == TxType.expense && t.categoryId != 'investment')
        .fold<int>(0, (s, t) => s + t.amount);
    return spent == 0 ? '' : 'Spent ${formatMoney(spent)}';
  }
}

class _Total extends StatelessWidget {
  const _Total({required this.label, required this.value, required this.color});

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Card(
        color: theme.colorScheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelLarge),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(formatMoney(value),
                    style: theme.textTheme.titleLarge?.copyWith(color: color)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
