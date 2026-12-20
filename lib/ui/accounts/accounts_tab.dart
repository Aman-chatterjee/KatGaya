import 'package:material_ui/material_ui.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../motion.dart';
import '../scopes.dart';
import '../shell.dart';
import '../widgets/common.dart';
import 'account_check_screen.dart';
import 'account_detail.dart';
import '../widgets/hiding_scaffold.dart';

class AccountsTab extends StatelessWidget {
  const AccountsTab({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final money = repo.money();
    final balances = {for (final e in money.entries) e.key: e.value.balance};
    final banks = repo.accounts(kind: AccountKind.bank, deposits: false);
    final cards = repo.accounts(kind: AccountKind.card);
    final overview = repo.overview();
    final theme = Theme.of(context);

    // Tapping an account shows how its figure is worked out.
    void edit(Account a) => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => RepoScope(
              repo: repo, child: AccountDetailScreen(accountId: a.id)),
        ));

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Accounts & cards')),
      body: banks.isEmpty && cards.isEmpty
          ? EmptyState(
              icon: Icons.account_balance_outlined,
              title: 'No accounts yet',
              message:
                  'Add your bank accounts and credit cards to see your balances.',
              action: FilledButton.icon(
                onPressed: () => openNewAccount(context),
                icon: const Icon(Icons.add),
                label: const Text('Add account'),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 96),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: AccountCheckBanner(showNotMine: true),
                ),
                SectionHeader('Bank accounts',
                    trailing: Text(formatMoney(overview.bankTotal),
                        style: theme.textTheme.titleSmall)),
                if (banks.isEmpty)
                  const ListTile(
                      title: Text('No bank accounts'),
                      subtitle: Text('Tap "Add account" to add one.')),
                for (final (i, a) in banks.indexed)
                  FadeSlideIn(key: ValueKey(a.id), index: i, child: ListTile(
                    onTap: () => edit(a),
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Icon(Icons.account_balance,
                          color: theme.colorScheme.onPrimaryContainer),
                    ),
                    title: Text(a.displayName),
                    subtitle: Text([
                      if (a.institution.isNotEmpty && !a.displayName.contains(a.institution))
                        a.institution,
                      money[a.id]?.known == false
                          ? 'Balance unknown · tap to set'
                          : balanceSource(money[a.id]?.snapshot),
                    ].join(' · ')),
                    trailing: Text(
                      money[a.id]?.known == false ? '—' : formatMoney(balances[a.id] ?? 0),
                      style: theme.textTheme.titleMedium?.copyWith(
                          color: (balances[a.id] ?? 0) < 0
                              ? debitColor(context)
                              : null),
                    ),
                  )),
                SectionHeader('Credit cards',
                    trailing: Text('Due ${formatMoney(overview.cardDue)}',
                        style: theme.textTheme.titleSmall)),
                if (cards.isEmpty)
                  const ListTile(
                      title: Text('No credit cards'),
                      subtitle: Text('Tap "Add account" to add one.')),
                for (final (i, c) in cards.indexed)
                  FadeSlideIn(
                    key: ValueKey(c.id),
                    index: banks.length + i,
                    child: _CardTile(
                        card: c,
                        money: money[c.id] ?? const AccountMoney(balance: 0),
                        onTap: () => edit(c)),
                  ),
              ],
            ),
    );
  }
}

class _CardTile extends StatelessWidget {
  const _CardTile(
      {required this.card, required this.money, required this.onTap});

  final Account card;
  final AccountMoney money;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final due = money.due;
    final limit = card.creditLimit;
    final available = money.available;
    final used = limit == 0 ? 0.0 : (due / limit).clamp(0.0, 1.0);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: theme.colorScheme.tertiaryContainer,
                  child: Icon(Icons.credit_card,
                      color: theme.colorScheme.onTertiaryContainer),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(card.displayName, style: theme.textTheme.bodyLarge),
                      Text(
                        [
                          limit == 0 ? 'Limit not set' : 'Limit ${formatMoney(limit)}',
                          if (card.dueDay != null) 'due on ${card.dueDay}',
                        ].join(' · '),
                        style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(money.dueKnown ? formatMoney(due) : '—',
                        style: theme.textTheme.titleMedium?.copyWith(
                            color: due > 0 ? debitColor(context) : null)),
                    Text(money.dueKnown ? 'due' : 'set limit to see due',
                        style: theme.textTheme.labelSmall),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              // The used-limit bar fills smoothly to its value.
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: used),
                duration: Motion.of(context, Motion.slow),
                curve: Motion.enter,
                builder: (context, v, _) =>
                    LinearProgressIndicator(value: v, minHeight: 6),
              ),
            ),
            const SizedBox(height: 4),
            Text(
                [
                  available == null ? 'Available credit unknown' : 'Available ${formatMoney(available)}',
                  money.known ? balanceSource(money.snapshot) : 'tap to set',
                ].join(' · '),
                style: theme.textTheme.labelMedium),
          ],
        ),
      ),
    );
  }
}


/// "From SMS, 18 Dec 2:30 pm" — where an account's figure comes from.
String balanceSource(BalanceSnapshot? s) {
  if (s == null) return 'From your opening balance';
  final when = '${formatDate(s.at)} ${formatTime(s.at)}';
  return switch (s.source) {
    'manual' => 'Set by you $when',
    'statement' => 'Mini statement $when',
    'notification' => 'From app alert $when',
    _ => 'From bank SMS $when',
  };
}
