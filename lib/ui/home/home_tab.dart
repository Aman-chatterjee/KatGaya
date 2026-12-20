import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../invest/portfolio.dart';
import 'battery_banner.dart';
import '../plans/budgets_screen.dart';
import '../plans/insurance_screen.dart';
import '../plans/recurring_screen.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../motion.dart';
import '../accounts/account_check_screen.dart';
import '../scopes.dart';
import '../review/review_screen.dart';
import '../search/search_screen.dart';
import '../settings/settings_screen.dart';
import '../shell.dart';
import '../transactions/txn_form.dart';
import '../widgets/brand.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';

class HomeTab extends StatelessWidget {
  const HomeTab({
    super.key,
    required this.onSeeAll,
    required this.onOpenAccounts,
    required this.onOpenInvest,
  });

  final VoidCallback onSeeAll;
  final VoidCallback onOpenAccounts;
  final VoidCallback onOpenInvest;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final o = repo.overview();
    final now = DateTime.now();
    // What your investments are worth today, interest included.
    final portfolio = Portfolio.of(repo);
    final policies = repo.policies();
    final overallBudget = BudgetUse.of(
      repo,
      now,
    ).where((u) => u.budget.overall).firstOrNull;
    // Bills and salary due in the next three days, or late.
    final dueSoon = repo
        .recurring()
        .where(
          (r) => r.nextDue.isBefore(DateTime(now.year, now.month, now.day + 4)),
        )
        .take(3)
        .toList();
    void push(Widget screen) => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: screen),
      ),
    );
    final month = repo.totals(monthStart(now), nextMonth(now));
    final recent = repo.transactions(limit: 6);
    final newCount = repo.newCount();
    final accounts = {
      for (final a in repo.accounts(includeArchived: true)) a.id: a,
    };
    final categories = repo.categoryMap();
    final hasAccounts = o.bankCount + o.cardCount > 0;

    return HidingAppBarScaffold(
      appBar: AppBar(
        title: const KatLogo(),
        actions: [
          const SearchButton(),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    RepoScope(repo: repo, child: const SettingsScreen()),
              ),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
        children: [
          if (newCount > 0) ...[
            FadeSlideIn(
              key: const ValueKey('review'),
              child: Card(
                color: scheme.tertiaryContainer,
                child: ListTile(
                  leading: Icon(
                    Icons.auto_awesome,
                    color: scheme.onTertiaryContainer,
                  ),
                  title: Text(
                    newCount == 1
                        ? '1 new transaction captured'
                        : '$newCount new transactions captured',
                    style: TextStyle(color: scheme.onTertiaryContainer),
                  ),
                  subtitle: Text(
                    'Check the amounts and categories',
                    style: TextStyle(color: scheme.onTertiaryContainer),
                  ),
                  trailing: FilledButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            RepoScope(repo: repo, child: const ReviewScreen()),
                      ),
                    ),
                    child: const Text('Review'),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          const BatteryBanner(),
          if (dueSoon.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                color: scheme.tertiaryContainer,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => push(const RecurringScreen()),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.event_repeat,
                              size: 18,
                              color: scheme.onTertiaryContainer,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Due soon',
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: scheme.onTertiaryContainer,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        for (final r in dueSoon)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${r.title} · ${RecurringScreen.when(r, now)}',
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: scheme.onTertiaryContainer,
                                    ),
                                  ),
                                ),
                                Text(
                                  formatMoney(r.amount),
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onTertiaryContainer,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          // The most urgent investment reminder (maturity, PPF minimum).
          if (portfolio.reminders.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(
                color: scheme.tertiaryContainer,
                child: ListTile(
                  leading: Icon(Icons.alarm, color: scheme.onTertiaryContainer),
                  title: Text(
                    '${portfolio.reminders.first.holding.account.name} ${portfolio.reminders.first.text}',
                    style: TextStyle(color: scheme.onTertiaryContainer),
                  ),
                  subtitle: portfolio.reminders.length > 1
                      ? Text(
                          'and ${portfolio.reminders.length - 1} more in Investments',
                          style: TextStyle(color: scheme.onTertiaryContainer),
                        )
                      : null,
                  onTap: onOpenInvest,
                ),
              ),
            ),
          const AccountCheckBanner(),
          // Available to spend: bank balances + unused credit, labelled apart.
          FadeSlideIn(
            index: 0,
            child: Card(
              color: scheme.primaryContainer,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: onOpenAccounts,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Available to spend',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: AnimatedMoney(
                          o.spendable,
                          style: theme.textTheme.displaySmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _SplitRow(
                        icon: Icons.account_balance,
                        label: o.bankCount == 1
                            ? 'In your bank'
                            : 'In ${o.bankCount} banks',
                        value: o.bankTotal,
                        color: scheme.onPrimaryContainer,
                      ),
                      const SizedBox(height: 6),
                      _SplitRow(
                        icon: Icons.credit_card,
                        label: o.cardCount == 1
                            ? 'Card credit'
                            : 'Credit on ${o.cardCount} cards',
                        value: o.creditAvailable,
                        color: scheme.onPrimaryContainer,
                        chip: 'Borrowed',
                      ),
                      if (o.unknownCount > 0) ...[
                        const SizedBox(height: 10),
                        Text(
                          o.unknownCount == 1
                              ? '1 account isn\'t included (not confirmed, or no balance yet).'
                              : '${o.unknownCount} accounts aren\'t included (not confirmed, or no balance yet).',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          FadeSlideIn(
            index: 1,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _StatCard(
                      icon: Icons.receipt_long,
                      label: 'Card dues',
                      value: formatMoney(o.cardDue),
                      valueColor: o.cardDue > 0 ? debitColor(context) : null,
                      onTap: onOpenAccounts,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _StatCard(
                      icon: Icons.savings,
                      label: 'Investments',
                      value: formatMoney(portfolio.value),
                      footnote: portfolio.value != portfolio.putIn
                          ? '${formatMoneyShort(portfolio.putIn)} invested so far'
                          : 'RD, FD, PF, EPF and more',
                      onTap: onOpenInvest,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          FadeSlideIn(
            index: 2,
            child: Card(
              color: scheme.surfaceContainerHigh,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(formatMonth(now), style: theme.textTheme.titleSmall),
                    const SizedBox(height: 12),
                    // Two by two: each figure gets half the card, so big
                    // amounts fit without crowding.
                    Row(
                      children: [
                        _MonthFigure('Spent', month.spent, debitColor(context)),
                        _MonthFigure(
                          'Income',
                          month.income,
                          creditColor(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _MonthFigure(
                          'Invested',
                          month.invested,
                          scheme.onSurface,
                        ),
                        _MonthFigure(
                          'Saved',
                          month.net,
                          month.net < 0
                              ? debitColor(context)
                              : scheme.onSurface,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Investments and transfers aren\'t counted as spent or income.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (overallBudget != null) ...[
                      const SizedBox(height: 16),
                      InkWell(
                        onTap: () => push(const BudgetsScreen()),
                        child: BudgetBar(
                          use: overallBudget,
                          daysLeft:
                              DateTime(now.year, now.month + 1, 0).day -
                              now.day +
                              1,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (policies.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final cover in [CoverSummary(policies)])
              FadeSlideIn(
                index: 3,
                child: Card(
                  color: scheme.surfaceContainerHigh,
                  child: ListTile(
                    leading: Icon(
                      Icons.health_and_safety_outlined,
                      color: scheme.primary,
                    ),
                    title: Text(
                      cover.parts.isEmpty ? 'Insurance' : cover.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      [
                        '${policies.length} ${policies.length == 1 ? 'policy' : 'policies'}',
                        '${formatMoneyShort(cover.yearly)} a year',
                        if (cover.next != null)
                          'renews ${DateFormat('d MMM').format(cover.next!.renewal!)}',
                      ].join(' · '),
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => push(const InsuranceScreen()),
                  ),
                ),
              ),
          ],
          if (!hasAccounts) ...[
            const SizedBox(height: 24),
            FadeSlideIn(
              index: 3,
              child: EmptyState(
                icon: Icons.account_balance_wallet_outlined,
                title: 'Start with your accounts',
                message:
                    'Add your bank accounts and credit cards. Then record what '
                    'you spend and earn.',
                action: FilledButton.icon(
                  onPressed: () => openNewAccount(context),
                  icon: const Icon(Icons.add),
                  label: const Text('Add account'),
                ),
              ),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 0, 4),
              child: Row(
                children: [
                  Text('Recent', style: theme.textTheme.titleMedium),
                  const Spacer(),
                  if (recent.isNotEmpty)
                    TextButton(
                      onPressed: onSeeAll,
                      child: const Text('See all'),
                    ),
                ],
              ),
            ),
            if (recent.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No transactions yet. Tap "Add" to record one.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            for (final (i, t) in recent.indexed)
              FadeSlideIn(
                key: ValueKey(t.id),
                index: 3 + i,
                child: TxnTile(
                  txn: t,
                  accounts: accounts,
                  categories: categories,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RepoScope(
                        repo: repo,
                        child: TxnForm(txn: t),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _SplitRow extends StatelessWidget {
  const _SplitRow({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
    this.chip,
  });

  final IconData icon;
  final String label;
  final int value;
  final Color color;

  /// A small tag after the label ("Borrowed": card credit isn't your money).
  final String? chip;

  /// The label gets the room it needs (wrapping if it must); the amount
  /// keeps up to half the width and shrinks to fit rather than overflow.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(color: color),
                ),
                if (chip != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: color.withValues(alpha: 0.6)),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      chip!,
                      style: theme.textTheme.labelSmall?.copyWith(color: color),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: AnimatedMoney(
                value,
                style: theme.textTheme.titleSmall?.copyWith(color: color),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    this.valueColor,
    this.footnote,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color? valueColor;
  final String? footnote;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      color: theme.colorScheme.surfaceContainerHigh,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(label, style: theme.textTheme.labelLarge),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: valueColor,
                  ),
                ),
              ),
              if (footnote != null)
                Text(
                  footnote!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MonthFigure extends StatelessWidget {
  const _MonthFigure(this.label, this.value, this.color);

  final String label;
  final int value;
  final Color color;

  /// Half the card, left-aligned; only a very big amount shrinks to fit.
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: AnimatedMoney(
                value,
                style: theme.textTheme.titleLarge?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
