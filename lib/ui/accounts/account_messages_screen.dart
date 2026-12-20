import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/models.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';

/// Everything KatGaya read for one account, newest first, with each
/// message in full: to tell whether the account is really yours.
class AccountMessagesScreen extends StatelessWidget {
  const AccountMessagesScreen({super.key, required this.accountId});

  final String accountId;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final account = repo.account(accountId);
    if (account == null) return const Scaffold();
    final txns = repo.transactions(accountId: accountId);
    final snaps = repo.snapshots(accountId).where((s) => s.source != 'manual');
    final items = <(DateTime, Object)>[
      for (final t in txns) (t.occurredAt, t),
      for (final s in snaps) (s.at, s),
    ]..sort((a, b) => b.$1.compareTo(a.$1));

    return HidingAppBarScaffold(
      appBar: AppBar(title: Text(account.displayName)),
      body: items.isEmpty
          ? const EmptyState(
              icon: Icons.mark_email_read_outlined,
              title: 'Nothing here',
              message: 'No messages were read for this account.',
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              itemCount: items.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                    child: Text(
                      '${txns.length} transaction${txns.length == 1 ? '' : 's'}'
                      '${snaps.isEmpty ? '' : ' · ${snaps.length} balance report${snaps.length == 1 ? '' : 's'}'}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  );
                }
                final item = items[i - 1].$2;
                return FadeSlideIn(
                  index: i < 12 ? i : 12,
                  child: item is Txn ? _TxnMessage(txn: item) : _SnapMessage(snap: item as BalanceSnapshot),
                );
              },
            ),
    );
  }
}

final _when = DateFormat('d MMM yyyy, h:mm a');

class _TxnMessage extends StatelessWidget {
  const _TxnMessage({required this.txn});

  final Txn txn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final out = txn.type == TxType.expense;
    final color = txn.type == TxType.transfer
        ? theme.colorScheme.onSurface
        : out
            ? debitColor(context)
            : creditColor(context);
    final raw = txn.raw.trim();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: Text(txn.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall),
              ),
              Text('${out ? '−' : '+'}${formatMoney(txn.amount)}',
                  style: theme.textTheme.titleSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
            ]),
            Text(_when.format(txn.occurredAt),
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
              ),
              child: SelectableText(
                raw.isEmpty ? 'Added by you' : raw,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SnapMessage extends StatelessWidget {
  const _SnapMessage({required this.snap});

  final BalanceSnapshot snap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final what = snap.kind == SnapshotKind.available ? 'Available limit' : 'Balance';
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: theme.colorScheme.secondaryContainer,
      child: ListTile(
        leading: Icon(Icons.account_balance_wallet_outlined, color: theme.colorScheme.onSecondaryContainer),
        title: Text('$what reported: ${formatMoney(snap.value)}',
            style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
        subtitle: Text('${_when.format(snap.at)} · from ${snap.source}',
            style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
      ),
    );
  }
}
