import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../../invest/investment.dart';
import '../../invest/portfolio.dart';
import '../motion.dart';
import '../transactions/txn_form.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import 'invest_import_action.dart';
import 'investment_detail.dart';

/// Asks how to add an investment: by hand, or from your EPF passbook or
/// Groww report.
void openNewInvestment(BuildContext context) => showAddInvestment(context);

/// Everything you've invested: what it's worth, what needs doing, and what
/// went in this month.
class InvestTab extends StatelessWidget {
  const InvestTab({super.key});

  static IconData iconFor(InvestType t) => investIcon(t);

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final p = Portfolio.of(repo);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final when = DateFormat('d MMM');
    final now = DateTime.now();
    final thisMonth = investedBetween(
        repo, DateTime(now.year, now.month), DateTime(now.year, now.month + 1));
    final monthTotal = thisMonth.fold<int>(0, (s, t) => s + t.amount);
    final names = {for (final a in repo.accounts(includeArchived: true)) a.id: a.name};

    void open(String id) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: InvestmentDetail(accountId: id))));

    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Investments')),
      body: p.holdings.isEmpty && thisMonth.isEmpty
          ? EmptyState(
              icon: Icons.savings_outlined,
              title: 'No investments yet',
              message: 'Add your PPF, EPF, FDs, RDs, mutual funds and the rest. '
                  'KatGaya works out the interest for PPF, EPF, FD and RD, and can read your EPF '
                  'passbook and your Groww stocks report.',
              action: FilledButton.icon(
                onPressed: () => openNewInvestment(context),
                icon: const Icon(Icons.add),
                label: const Text('Add investment'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                item(Card(
                  color: scheme.primaryContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Worth today, with interest',
                            style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimaryContainer)),
                        const SizedBox(height: 4),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: AnimatedMoney(p.value,
                              style: theme.textTheme.displaySmall?.copyWith(
                                  fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Invested so far ${formatMoney(p.putIn)}'
                          '${p.gain == 0 ? '' : ' · ${p.gain > 0 ? '+' : '−'}${formatMoneyShort(p.gain.abs())} '
                              '${p.gain - p.interestSoFar == 0 ? 'interest' : p.gain > 0 ? 'gain' : 'loss'}'}',
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
                        ),
                        if (p.expectedGain > 0)
                          Text('Expected gain by maturity +${formatMoney(p.expectedGain)}',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                  fontWeight: FontWeight.w600, color: scheme.onPrimaryContainer)),
                        if (p.hasEstimates)
                          Text('Includes estimates from your messages; confirm them in each investment',
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                        if (p.partial)
                          Text('Some values are only what you put in; add their details',
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                      ],
                    ),
                  ),
                )),
                for (final r in p.reminders)
                  item(Card(
                    color: scheme.tertiaryContainer,
                    child: ListTile(
                      leading: Icon(
                          switch (r.kind) {
                            ReminderKind.yearlyMinimum => Icons.event_outlined,
                            ReminderKind.needsDetails => Icons.edit_note,
                            _ => Icons.alarm,
                          },
                          color: scheme.onTertiaryContainer),
                      title: Text('${r.holding.account.name} ${r.text}',
                          style: TextStyle(color: scheme.onTertiaryContainer)),
                      subtitle: Text(
                          r.kind == ReminderKind.needsDetails
                              ? 'Started ${DateFormat('d MMM yyyy').format(r.date)}. Tap to add them'
                              : DateFormat('d MMM yyyy').format(r.date),
                          style: TextStyle(color: scheme.onTertiaryContainer)),
                      onTap: () => open(r.holding.account.id),
                    ),
                  )),
                if (p.holdings.isNotEmpty) item(const SectionHeader('Your investments')),
                for (final h in p.holdings)
                  item(Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Icon(iconFor(h.type)),
                      title: Text(h.account.name),
                      subtitle: Text(_subtitle(h)),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Deposits: what went in, and the interest on top.
                          Text(formatMoney(h.valuation.value), style: theme.textTheme.titleMedium),
                          if (h.type.calculated && h.valuation.interestSoFar != 0)
                            Text('${formatMoneyShort(h.valuation.putIn)} invested',
                                style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant))
                          else if (h.valuation.valueKnown && h.valuation.gain != 0 && h.valuation.putIn > 0 &&
                              !h.type.calculated)
                            Text(
                              '${h.valuation.gain > 0 ? '+' : '−'}'
                              '${(h.valuation.gain.abs() * 100 / h.valuation.putIn).toStringAsFixed(1)}%',
                              style: theme.textTheme.labelMedium?.copyWith(
                                  color: h.valuation.gain > 0 ? creditColor(context) : debitColor(context)),
                            ),
                        ],
                      ),
                      onTap: () => open(h.account.id),
                    ),
                  )),
                if (thisMonth.isNotEmpty) ...[
                  item(SectionHeader('Put in this month · ${formatMoney(monthTotal)}')),
                  for (final t in thisMonth)
                    item(ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      leading: const Icon(Icons.trending_up),
                      title: Text(t.title.isEmpty ? 'Payment' : t.title),
                      subtitle: Text(t.type == TxType.transfer
                          ? '${when.format(t.occurredAt)} · into ${names[t.toAccountId] ?? 'investment'}'
                          : '${when.format(t.occurredAt)} · not linked to an investment'),
                      trailing: t.type == TxType.transfer
                          ? Text(formatMoney(t.amount), style: theme.textTheme.titleSmall)
                          : TextButton(
                              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                  builder: (_) => RepoScope(repo: repo, child: TxnForm(txn: t)))),
                              child: Text('Link ${formatMoney(t.amount)}'),
                            ),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => RepoScope(repo: repo, child: TxnForm(txn: t)))),
                    )),
                ],
              ],
            ),
    );
  }

  static String _subtitle(Holding h) {
    final epf = h.epf;
    if (epf != null) {
      return [
        'EPF',
        if (epf.uptoMonth != null) 'to ${DateFormat('MMM yyyy').format(epf.uptoMonth!)}',
        if (epf.balance.pension > 0) 'pension ${formatMoneyShort(epf.balance.pension)} apart',
      ].join(' · ');
    }
    final b = h.broker;
    if (b != null) {
      return '${b.broker} · ${b.items.isEmpty ? 'nothing held' : '${b.items.length} ${b.funds ? 'funds' : 'held'}'} '
          'on ${DateFormat('d MMM').format(b.asOf)}';
    }
    if (h.needsDetails && !h.estimated) return 'Tap to add details';
    final d = h.effective!;
    final parts = <String>[h.type.label];
    if (d.rate != null && h.type.calculated) parts.add('${d.rate}%');
    if (d.maturity != null) {
      final mv = h.valuation.maturityValue;
      parts.add(mv != null
          ? '${formatMoneyShort(mv)} in ${DateFormat('MMM yyyy').format(d.maturity!)}'
          : 'matures ${DateFormat('MMM yyyy').format(d.maturity!)}');
    }
    if (!h.valuation.valueKnown) parts.add('value not entered');
    if (h.valuation.mismatch != null) parts.add('check the details');
    if (h.estimated) parts.add('estimated');
    return parts.join(' · ');
  }
}
