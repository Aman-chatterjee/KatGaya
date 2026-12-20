import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../invest/epf.dart';
import '../../invest/portfolio.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import 'invest_import_action.dart';
import 'investment_form.dart';

/// Your EPF from its passbooks, in two balances: the PF that's yours (your
/// share and your employer's, with interest) and the pension kept apart.
class EpfDetail extends StatelessWidget {
  const EpfDetail({super.key, required this.holding});

  final Holding holding;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final h = holding;
    final s = h.epf!;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final month = DateFormat('MMM yyyy');
    final rate = h.details?.rate;

    Widget line(String k, String v, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(k, style: theme.textTheme.bodyMedium?.copyWith(color: color))),
            Text(v, style: theme.textTheme.titleSmall?.copyWith(color: color)),
          ]),
        );

    final last = s.lastContribution;
    final contributions = <EpfEntry>[];
    for (final json in repo.statements(h.account.id, 'epf')) {
      contributions.addAll(EpfPassbook.fromJson(json).entries);
    }
    contributions.sort((a, b) => b.wageMonth.compareTo(a.wageMonth));

    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);
    final on = scheme.onPrimaryContainer;

    return HidingAppBarScaffold(
      appBar: AppBar(title: Text(h.account.name), actions: [
        IconButton(
          tooltip: 'Add another year\'s passbook',
          icon: const Icon(Icons.upload_file_outlined),
          onPressed: () => importInvestmentFile(context, InvestFile.epfPassbook),
        ),
        IconButton(
          tooltip: 'Interest rate',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => RepoScope(repo: repo, child: InvestmentForm(account: h.account)))),
        ),
      ]),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          item(Card(
            color: scheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Your PF balance', style: theme.textTheme.labelLarge?.copyWith(color: on)),
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: AnimatedMoney(s.pfValue,
                      style: theme.textTheme.displaySmall?.copyWith(fontWeight: FontWeight.w700, color: on)),
                ),
                const SizedBox(height: 12),
                line('Your share', formatMoney(s.balance.employee), color: on),
                line('Employer\'s share', formatMoney(s.balance.employer), color: on),
                if (s.accrued > 0)
                  line('Interest so far this year', '+${formatMoney(s.accrued)}', color: on),
                const SizedBox(height: 8),
                Text(
                  [
                    if (s.accrued > 0)
                      'EPFO adds the interest on 31 March; this is KatGaya\'s estimate at ${rate ?? 8.25}% a year.',
                    'Yours in full when you retire, or when you\'re out of work long enough. While you work you '
                        'can take out most of it for illness, a house, education, marriage and some other needs; '
                        'EPFO keeps a small part in (these limits changed in 2025 and 2026: check the EPFO site or '
                        'UMANG before you claim).',
                  ].join(' '),
                  style: theme.textTheme.bodySmall?.copyWith(color: on),
                ),
              ]),
            ),
          )),
          const SizedBox(height: 8),
          item(Card(
            color: scheme.secondaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Pension (EPS)',
                    style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSecondaryContainer)),
                const SizedBox(height: 4),
                Text(formatMoney(s.balance.pension),
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700, color: scheme.onSecondaryContainer)),
                const SizedBox(height: 8),
                Text(
                  'Most of your employer\'s 12% goes here, not to your PF. It earns no interest and isn\'t counted '
                  'in your investments. After 10 years\' service it pays a monthly pension from age 58; leave '
                  'before 10 years and you can take a lump sum instead.',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSecondaryContainer),
                ),
              ]),
            ),
          )),
          const SizedBox(height: 8),
          item(_fact(theme, scheme, 'Interest rate', '${rate ?? 8.25}% a year')),
          if (s.establishment.isNotEmpty) item(_fact(theme, scheme, 'Employer', s.establishment)),
          if (s.uptoMonth != null) item(_fact(theme, scheme, 'Passbook up to', month.format(s.uptoMonth!))),
          if (last != null)
            item(_fact(theme, scheme, 'Each month now',
                '${formatMoney(last.amounts.pf + last.amounts.pension)} '
                '(${formatMoneyShort(last.amounts.employee)} yours, '
                '${formatMoneyShort(last.amounts.employer + last.amounts.pension)} employer)')),
          item(_fact(theme, scheme, 'Put in, without interest', formatMoney(s.putIn))),
          item(_fact(theme, scheme, 'Years imported',
              s.years.map((y) => '$y-${(y + 1) % 100}').join(', '))),
          if (contributions.isNotEmpty) ...[
            item(const SectionHeader('From the passbook')),
            for (final e in contributions.take(36))
              ListTile(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: Icon(e.kind == EpfEntryKind.withdrawal ? Icons.north_east : Icons.south_west,
                    size: 18,
                    color: e.kind == EpfEntryKind.withdrawal ? debitColor(context) : creditColor(context)),
                title: Text(switch (e.kind) {
                  EpfEntryKind.contribution => 'For ${month.format(e.wageMonth)}',
                  EpfEntryKind.transferIn => 'Transfer in',
                  EpfEntryKind.withdrawal => 'Withdrawal',
                }),
                subtitle: Text('Credited ${DateFormat('d MMM yyyy').format(e.date)}'
                    '${e.amounts.pension > 0 ? ' · ${formatMoney(e.amounts.pension)} to pension' : ''}'),
                trailing: Text(
                    '${e.kind == EpfEntryKind.withdrawal ? '−' : ''}${formatMoney(e.amounts.pf)}',
                    style: theme.textTheme.titleSmall),
              ),
          ],
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
                'Download each year\'s passbook from the EPFO member passbook site or UMANG and add it with the '
                'button at the top. A new one for the same year replaces the old.',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ],
      ),
    );
  }

  static Widget _fact(ThemeData theme, ColorScheme scheme, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              flex: 2,
              child: Text(k, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant))),
          Expanded(flex: 3, child: Text(v, textAlign: TextAlign.end, style: theme.textTheme.bodyLarge)),
        ]),
      );
}
