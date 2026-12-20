import 'package:material_ui/material_ui.dart';

import 'package:intl/intl.dart';

import '../../capture/ingest.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/hiding_scaffold.dart';
import 'account_messages_screen.dart';

/// "Which of these are yours?" KatGaya found these account and card numbers
/// in your messages on its own. For each: Mine, Not mine (it and its
/// transactions go, and that number is ignored for good), or Same as
/// another account (e.g. ••933 and ••4933 are one account).
class AccountCheckScreen extends StatelessWidget {
  const AccountCheckScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final list = repo.accountsToCheck();
    final notMine = repo.notMineNumbers();
    final theme = Theme.of(context);
    Widget notMineSection() => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
              child: Text('You said these aren\'t yours', style: theme.textTheme.titleSmall),
            ),
            for (final n in notMine)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                leading: const Icon(Icons.block),
                title: Text('••$n'),
                trailing: TextButton(
                  onPressed: () {
                    repo.undoNotMine(n);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                        content: Text('••$n will be read again the next time messages are checked')));
                  },
                  child: const Text('It\'s mine'),
                ),
              ),
          ],
        );

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Your accounts')),
      body: list.isEmpty
          ? ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                const SizedBox(
                  height: 260,
                  child: EmptyState(
                    icon: Icons.verified_outlined,
                    title: 'All checked',
                    message: 'Every account here is one you confirmed.',
                  ),
                ),
                if (notMine.isNotEmpty) notMineSection(),
              ],
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Text(
                    'KatGaya found these in your messages. Some may be people you paid, '
                    'or cards you only applied for. Tell it which are yours.',
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                for (final (i, a) in list.indexed)
                  FadeSlideIn(
                    key: ValueKey(a.id),
                    index: i,
                    child: _AccountCheckCard(account: a, repo: repo),
                  ),
                if (notMine.isNotEmpty) notMineSection(),
              ],
            ),
    );
  }
}

class _AccountCheckCard extends StatelessWidget {
  const _AccountCheckCard({required this.account, required this.repo});

  final Account account;
  final Repository repo;

  String _range(DateTime? f, DateTime? l) {
    if (f == null || l == null) return '';
    final a = DateFormat('MMM yyyy').format(f), b = DateFormat('MMM yyyy').format(l);
    return a == b ? a : '$a – $b';
  }

  Future<void> _notMine(BuildContext context) async {
    final ok = await showKatDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Not your ${account.isCard ? 'card' : 'account'}?'),
        content: Text(
          'Messages that name ${account.displayName} are removed, and that number is ignored '
          'from now on. Transactions that were only guessed onto it move to your other '
          'accounts instead.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final r = Ingestor(repo).notMine(account.id);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r == null
            ? 'It has transactions you added yourself. Move those first.'
            : 'Removed ${r.$1}, moved ${r.$2} to your other accounts')));
  }

  Future<void> _sameAs(BuildContext context) async {
    final others = repo
        .accounts(includeArchived: true)
        .where((a) =>
            a.id != account.id && a.kind == account.kind && a.id != Repository.unsortedId)
        .toList();
    if (others.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('No other ${account.isCard ? 'card' : 'bank account'} to join it with.')));
      return;
    }
    final into = await showKatSheet<Account>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('${account.displayName} is the same as…',
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            for (final o in others)
              ListTile(
                leading: Icon(o.isCard ? Icons.credit_card : Icons.account_balance_outlined),
                title: Text(o.displayName),
                onTap: () => Navigator.pop(context, o),
              ),
          ],
        ),
      ),
    );
    if (into == null || !context.mounted) return;
    repo.mergeAccount(account.id, into.id);
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Joined with ${into.displayName}')));
  }

  void _openAll(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: AccountMessagesScreen(accountId: account.id)),
      ));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ev = repo.accountEvidence(account.id);
    final range = _range(ev.first, ev.last);
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(account.isCard ? Icons.credit_card : Icons.account_balance_outlined,
                  color: scheme.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(account.displayName,
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              [
                '${ev.txns} transaction${ev.txns == 1 ? '' : 's'}',
                if (range.isNotEmpty) range,
              ].join(' · '),
              style: theme.textTheme.bodyMedium,
            ),
            Text(
              ev.balances > 0
                  ? 'The bank reported its balance ${ev.balances} time${ev.balances == 1 ? '' : 's'}: likely yours'
                  : 'No balance ever reported for it',
              style: muted,
            ),
            if (ev.sample.isNotEmpty) ...[
              const SizedBox(height: 8),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _openAll(context),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(ev.sample, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted),
                ),
              ),
            ],
            if (ev.txns + ev.balances > 0)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => _openAll(context),
                  icon: const Icon(Icons.forum_outlined, size: 18),
                  label: Text('See all ${ev.txns + ev.balances} messages'),
                ),
              ),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.error, minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _notMine(context),
                  child: const Text('Not mine'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () => _sameAs(context),
                  child: const Text('Same as…'),
                ),
              ),
            ]),
            if (!account.isCard) ...[
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    onPressed: () {
                      repo.markDeposit(account.id);
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                          content: Text('Moved to Investments. Not counted as spendable.')));
                    },
                    child: const Text('RD / FD / deposit'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    onPressed: () => repo.confirmAccount(account.id),
                    child: const Text('Mine'),
                  ),
                ),
              ]),
            ] else ...[
              const SizedBox(height: 8),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                onPressed: () => repo.confirmAccount(account.id),
                child: const Text('Mine'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown on Home and Accounts while there are accounts to check.
class AccountCheckBanner extends StatelessWidget {
  const AccountCheckBanner({super.key, this.showNotMine = false});

  /// Also offer the numbers you turned down when nothing is left to check
  /// (Accounts tab only; Home stays quiet).
  final bool showNotMine;

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final n = repo.accountsToCheckCount();
    void open() => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => RepoScope(repo: repo, child: const AccountCheckScreen())));
    if (n == 0) {
      // Nothing to check, but numbers you turned down can still be taken back.
      if (!showNotMine) return const SizedBox.shrink();
      final notMine = repo.notMineNumbers().length;
      if (notMine == 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Card(
          child: ListTile(
            leading: const Icon(Icons.block),
            title: Text(notMine == 1
                ? '1 account you said isn\'t yours'
                : '$notMine accounts you said aren\'t yours'),
            subtitle: const Text('Tap if one is yours after all'),
            trailing: const Icon(Icons.chevron_right),
            onTap: open,
          ),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        color: scheme.secondaryContainer,
        child: ListTile(
          leading: Icon(Icons.manage_search, color: scheme.onSecondaryContainer),
          title: Text(n == 1 ? '1 account to check' : '$n accounts to check',
              style: TextStyle(color: scheme.onSecondaryContainer)),
          subtitle: Text('Tell KatGaya which are yours',
              style: TextStyle(color: scheme.onSecondaryContainer)),
          trailing: FilledButton(
            onPressed: open,
            child: const Text('Check'),
          ),
        ),
      ),
    );
  }
}
