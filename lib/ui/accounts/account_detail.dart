import 'package:material_ui/material_ui.dart';
import '../widgets/dialogs.dart';

import '../../core/dates.dart';
import '../../core/money.dart';
import '../../data/models.dart';
import '../import/import_screen.dart';
import '../motion.dart';
import '../scopes.dart';
import '../transactions/txn_form.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import 'account_form.dart';
import 'accounts_tab.dart' show balanceSource;

/// How an account's figure is worked out: the starting point (the latest
/// bank-reported balance, or the opening balance), then every transaction
/// after it with a running total. Older transactions are listed but not
/// counted, because the bank's figure already includes them.
class AccountDetailScreen extends StatelessWidget {
  const AccountDetailScreen({super.key, required this.accountId});

  final String accountId;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final account = repo.account(accountId);
    if (account == null) return const Scaffold();
    final money = repo.money()[accountId] ?? const AccountMoney(balance: 0);
    final snap = money.snapshot;
    final txns = repo.transactions(accountId: accountId);
    final categories = repo.categoryMap();
    final accounts = {for (final a in repo.accounts(includeArchived: true)) a.id: a};
    final theme = Theme.of(context);
    final isCard = account.isCard;

    int effect(Txn t) => switch (t.type) {
          TxType.income => t.amount,
          TxType.expense => -t.amount,
          TxType.transfer => t.toAccountId == accountId ? t.amount : -t.amount,
        };
    // Without a reported figure, your opening balance is as of the day you
    // added the account; captured messages from before then are inside it.
    bool counts(Txn t) => snap != null
        ? t.occurredAt.isAfter(snap.at)
        : money.known && (t.source == TxSource.manual || t.occurredAt.isAfter(account.createdAt));
    final counted = txns.where(counts).toList();
    final older = txns.where((t) => !counts(t)).toList();

    // Starting figure in the same units as the running total.
    final int start;
    final String startLabel;
    if (snap == null) {
      start = account.openingBalance;
      startLabel = money.known ? 'Opening balance' : 'No balance reported yet';
    } else if (snap.kind == SnapshotKind.balance) {
      start = snap.value;
      startLabel = 'Balance reported';
    } else {
      start = snap.value;
      startLabel = 'Available limit reported';
    }

    // Running totals, oldest first, shown newest first.
    final running = <String, int>{};
    var acc = start;
    for (final t in counted.reversed) {
      acc += effect(t);
      running[t.id] = acc;
    }

    _log(account, start, snap, counted, older, effect, money);

    void openTxn(Txn t) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: TxnForm(txn: t))));

    var i = 0;
    Widget item(Widget w, {Key? key}) => FadeSlideIn(key: key, index: i++, child: w);

    return HidingAppBarScaffold(
      appBar: AppBar(
        title: Text(account.displayName),
        actions: [
          if (!isCard)
            IconButton(
              tooltip: 'Import statement',
              icon: const Icon(Icons.upload_file),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RepoScope(repo: repo, child: ImportScreen(account: account)))),
            ),
          IconButton(
            tooltip: 'Edit account',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RepoScope(
                    repo: repo, child: AccountForm(kind: account.kind, account: account)))),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          item(Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Card(
              color: theme.colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(isCard ? (money.dueKnown ? 'Amount due' : 'Available credit') : 'Balance',
                        style: theme.textTheme.labelLarge),
                    const SizedBox(height: 4),
                    if (money.known)
                      AnimatedMoney(
                        isCard ? (money.dueKnown ? money.due : money.available ?? 0) : money.balance,
                        style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700),
                      )
                    else
                      Text('Unknown',
                          style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Text(
                      !money.known
                          ? 'KatGaya found this account in your messages, but none of them '
                              'said its balance yet. Tap the pencil to enter what your bank '
                              'app shows now; later transactions will update it.'
                          : snap == null
                          ? 'Opening balance plus all ${counted.length} transactions.'
                          : '${formatMoney(start)} reported on ${formatDate(snap.at)} '
                              '${formatTime(snap.at)}, then ${counted.length} '
                              'transaction${counted.length == 1 ? '' : 's'} after it.',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
          )),
          item(const SectionHeader('Starting point')),
          item(ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: Text('$startLabel ${formatMoney(start)}'),
            subtitle: Text(snap == null && money.known
                ? 'When you added the account, ${formatDate(account.createdAt)}'
                : money.known ? balanceSource(snap) : 'Edit the account to set it'),
            trailing: snap == null
                ? null
                : TextButton(
                    onPressed: () => _confirmRemove(context, snap),
                    child: const Text('Wrong?'),
                  ),
            onTap: snap == null ? null : () => _showSource(context, snap),
          )),
          item(SectionHeader(
            'Counted (after the starting point)',
            trailing: Text('${counted.length}', style: theme.textTheme.labelLarge),
          )),
          if (counted.isEmpty)
            item(const ListTile(title: Text('Nothing since then'))),
          for (final t in counted)
            item(
              key: ValueKey(t.id),
              Column(children: [
                TxnTile(txn: t, accounts: accounts, categories: categories, onTap: () => openTxn(t)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(72, 0, 16, 6),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text('Running total ${formatMoney(running[t.id] ?? 0)}',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                ),
              ]),
            ),
          if (older.isNotEmpty) ...[
            item(SectionHeader(
                money.known ? 'Before the starting point (not counted)' : 'Not counted until a balance is known',
                trailing: Text('${older.length}', style: theme.textTheme.labelLarge))),
            for (final t in older.take(50))
              Opacity(
                key: ValueKey('o-${t.id}'),
                opacity: 0.55,
                child: TxnTile(
                    txn: t, accounts: accounts, categories: categories, onTap: () => openTxn(t)),
              ),
          ],
        ],
      ),
    );
  }

  void _showSource(BuildContext context, BalanceSnapshot s) {
    final repo = RepoScope.read(context);
    final t = repo.snapshotTxn(s);
    showKatSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(balanceSource(s), style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            SelectableText(t?.raw.isNotEmpty == true
                ? t!.raw
                : 'The original message for this figure is not stored.'),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmRemove(BuildContext context, BalanceSnapshot s) async {
    final repo = RepoScope.read(context);
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop using this figure?'),
        content: Text('${formatMoney(s.value)} from ${formatDate(s.at)} will no longer be the '
            'starting point. The figure before it (or the opening balance) is used instead. '
            'You can also set the right balance by editing the account.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok == true) repo.deleteSnapshot(s.id);
  }

  /// Writes the breakdown to the USB debug log (amounts, dates, types and
  /// titles only; no account numbers or message text) to help fix wrong
  /// figures. Nothing is sent anywhere.
  static void _log(Account a, int start, BalanceSnapshot? snap, List<Txn> counted,
      List<Txn> older, int Function(Txn) effect, AccountMoney money) {
    final b = StringBuffer()
      ..writeln('KG-BREAKDOWN ${a.kind.name} "${a.name}" auto? limit=${a.creditLimit} '
          'opening=${a.openingBalance} balance=${money.balance} available=${money.available}')
      ..writeln('KG-BREAKDOWN known=${money.known} created=${a.createdAt} start=$start snap=${snap == null ? 'none' : '${snap.kind.name} ${snap.value} at ${snap.at} via ${snap.source}'}')
      ..writeln('KG-BREAKDOWN counted=${counted.length} older=${older.length}');
    for (final t in counted.take(80)) {
      b.writeln('KG-BREAKDOWN + ${t.occurredAt} ${t.type.name} ${effect(t)} ${t.source.name} '
          '"${t.title}" new=${t.isNew}');
    }
    for (final s in b.toString().split('\n')) {
      if (s.isNotEmpty) debugPrint(s);
    }
  }
}
