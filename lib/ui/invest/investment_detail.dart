import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../invest/investment.dart';
import '../../invest/portfolio.dart';
import '../accounts/account_messages_screen.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import 'epf_detail.dart';
import 'investment_form.dart';

/// One investment: what it's worth, the details, and the money that went in.
class InvestmentDetail extends StatelessWidget {
  const InvestmentDetail({super.key, required this.accountId});

  final String accountId;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final h = Portfolio.of(repo).holdings.where((h) => h.account.id == accountId).firstOrNull;
    if (h == null) {
      return Scaffold(appBar: AppBar(), body: const SizedBox.shrink());
    }
    if (h.epf != null) return EpfDetail(holding: h);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final v = h.valuation;
    // Confirmed details, or KatGaya's estimate from your messages.
    final d = h.effective;
    final date = DateFormat('d MMM yyyy');
    final now = DateTime.now();

    void edit() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(
            repo: repo, child: InvestmentForm(account: h.account, rdGuess: h.rdGuess))));

    String until(DateTime m) {
      final months = (m.year - now.year) * 12 + m.month - now.month;
      if (months <= 0) return m.isBefore(now) ? 'matured' : 'this month';
      if (months < 12) return 'in $months month${months == 1 ? '' : 's'}';
      final y = months ~/ 12, r = months % 12;
      return 'in $y year${y == 1 ? '' : 's'}${r == 0 ? '' : ' $r month${r == 1 ? '' : 's'}'}';
    }

    final facts = <(String, String)>[
      ('Type', d == null ? 'Not set yet' : h.type.longLabel),
      if (h.account.institution.isNotEmpty) ('Held with', h.account.institution),
      if (d?.rate != null && (h.type.calculated || h.type == InvestType.sgb))
        ('Interest', '${d!.rate}% a year'),
      if (d?.start != null) ('Started', date.format(d!.start!)),
      if (d?.maturity != null) ('Matures', '${date.format(d!.maturity!)} (${until(d.maturity!)})'),
      if (d?.installment != null && d!.installment! > 0)
        (h.type == InvestType.rd || h.type == InvestType.mutualFund ? 'Each month' : 'Each year',
            formatMoney(d.installment!)),
      if (v.maturityValue != null) ('Expected at maturity', formatMoney(v.maturityValue!)),
      if ((v.expectedGain ?? 0) > 0)
        ('Expected gain', '+${formatMoney(v.expectedGain!)} on ${formatMoney(v.maturityPutIn!)} put in'
            '${h.type == InvestType.ppf ? ' (on what\'s in now)' : ''}'),
    ];

    return HidingAppBarScaffold(
      appBar: AppBar(
        title: Text(h.account.name),
        actions: [
          IconButton(
            tooltip: 'Messages',
            icon: const Icon(Icons.sms_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RepoScope(repo: repo, child: AccountMessagesScreen(accountId: accountId)))),
          ),
          IconButton(tooltip: 'Edit details', icon: const Icon(Icons.edit_outlined), onPressed: edit),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          FadeSlideIn(
            child: Card(
              color: scheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Deposits: what went in first, then the interest on top.
                    Text(h.type.calculated ? 'Worth today, with interest' : (v.valueKnown ? 'Worth today' : 'Put in'),
                        style: theme.textTheme.labelLarge?.copyWith(color: scheme.onPrimaryContainer)),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: AnimatedMoney(v.value,
                          style: theme.textTheme.displaySmall?.copyWith(
                              fontWeight: FontWeight.w700, color: scheme.onPrimaryContainer)),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      h.type.calculated
                          ? [
                              'Invested so far ${formatMoney(v.putIn)}',
                              if (v.interestSoFar != 0)
                                '${v.interestSoFar > 0 ? '+' : '−'}${formatMoney(v.interestSoFar.abs())} interest'
                                    '${v.interestEstimated ? ' (estimate)' : ''}',
                            ].join(' · ')
                          : [
                              if (v.valueKnown) 'Put in ${formatMoney(v.putIn)}',
                              if (v.valueKnown && v.gain != 0)
                                '${v.gain > 0 ? 'Gain' : 'Loss'} ${formatMoney(v.gain.abs())}',
                              if (!v.valueKnown) 'Add today\'s value to see the gain',
                            ].join(' · '),
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimaryContainer),
                    ),
                    if (v.mismatch != null && d?.installment != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Check the details: ${formatMoney(v.putIn)} deposited doesn\'t fit '
                          '${formatMoney(d!.installment!)} a month since '
                          '${DateFormat('MMM yyyy').format(d.start!)} (${formatMoney(v.mismatch!)} by now). '
                          'Is the monthly amount or start date different? KatGaya works out the interest on '
                          'what you actually deposited.',
                          style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600, color: scheme.onPrimaryContainer),
                        ),
                      ),
                    if (h.type == InvestType.rd && v.interestEstimated && v.interestSoFar > 0)
                      Text('KatGaya\'s estimate: the interest is paid at maturity, so your passbook and SMS '
                          'show only what you deposited',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                    if (v.accrued > 0)
                      Text('Includes ${formatMoney(v.accrued)} interest added on 31 March',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                    if (h.estimated)
                      Text('Estimated from your messages. Check the details below',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer))
                    else if (h.type.calculated && !h.needsDetails && d?.value == null)
                      Text('Interest worked out by KatGaya at the rate below',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                    if (d?.value != null && d?.valueAt != null)
                      Text('From the value you entered on ${date.format(d!.valueAt!)}',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onPrimaryContainer)),
                  ],
                ),
              ),
            ),
          ),
          if (h.needsDetails) ...[
            const SizedBox(height: 8),
            FadeSlideIn(index: 1, child: _ConfirmCard(holding: h, onTap: edit)),
          ],
          const SizedBox(height: 8),
          for (final (i, (k, val)) in facts.indexed)
            FadeSlideIn(
              index: i + 2,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Text(k,
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(val, textAlign: TextAlign.end, style: theme.textTheme.bodyLarge),
                    ),
                  ],
                ),
              ),
            ),
          if (h.broker != null) ...[
            SectionHeader('Held on ${date.format(h.broker!.asOf)}'),
            if (h.broker!.items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text('Nothing held: everything in this report has been sold.',
                    style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              ),
            for (final st in h.broker!.items)
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                title: Text(st.name),
                subtitle: Text('${st.quantity == st.quantity.roundToDouble() ? st.quantity.round() : st.quantity} '
                    '${h.broker!.funds ? 'units' : 'shares'} · bought for ${formatMoney(st.bought)}'),
                trailing: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(formatMoney(st.value), style: theme.textTheme.titleSmall),
                    if (st.bought > 0 && st.value != st.bought)
                      Text(
                          '${st.value > st.bought ? '+' : '−'}'
                          '${((st.value - st.bought).abs() * 100 / st.bought).toStringAsFixed(1)}%',
                          style: theme.textTheme.labelSmall?.copyWith(
                              color: st.value > st.bought ? creditColor(context) : debitColor(context))),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text('From your ${h.broker!.broker} report. Import a newer one to update it.',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          ],
          if (h.flows.isNotEmpty) ...[
            const SectionHeader('Money in'),
            for (final f in h.flows.reversed.take(60))
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(f.amount >= 0 ? Icons.south_west : Icons.north_east,
                    size: 18, color: f.amount >= 0 ? creditColor(context) : debitColor(context)),
                title: Text(date.format(f.at)),
                trailing: Text('${f.amount < 0 ? '−' : ''}${formatMoney(f.amount.abs())}',
                    style: theme.textTheme.titleSmall),
              ),
            if (h.flows.length > 60)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text('and ${h.flows.length - 60} earlier',
                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              ),
          ],
        ],
      ),
    );
  }
}

/// Asks you to confirm (or fill in) the details of an investment found in
/// your messages.
class _ConfirmCard extends StatelessWidget {
  const _ConfirmCard({required this.holding, required this.onTap});

  final Holding holding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final g = holding.rdGuess;
    final on = scheme.onSecondaryContainer;
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(g != null ? Icons.auto_awesome : Icons.help_outline, color: on),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          g != null
                              ? 'Looks like an RD of ${formatMoney(g.installment)} a month'
                              : 'What kind of investment is this?',
                          style: theme.textTheme.titleSmall?.copyWith(color: on)),
                      const SizedBox(height: 2),
                      Text(
                          g != null
                              ? 'The rate and dates below are a guess. Confirm them, or correct '
                                  'the rate, dates or today\'s value.'
                              : 'Add the details to see interest and the maturity value.',
                          style: theme.textTheme.bodySmall?.copyWith(color: on)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onTap,
              icon: Icon(g != null ? Icons.check : Icons.edit_outlined),
              label: Text(g != null ? 'Confirm details' : 'Add details'),
            ),
          ],
        ),
      ),
    );
  }
}
