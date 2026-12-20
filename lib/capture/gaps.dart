import 'package:intl/intl.dart';

import '../core/money.dart';
import '../data/models.dart';
import '../data/repository.dart';

/// Notes KatGaya writes on a gap entry start with this.
const gapNotePrefix = 'Balance: ';

/// Source keys of gap entries: one per account and balance report.
String gapKey(String accountId, DateTime at) => 'gap:$accountId:${at.millisecondsSinceEpoch}';
bool isGapKey(String? key) => key != null && key.startsWith('gap:');

/// Banks don't send a message for every UPI payment, so some spending never
/// shows up. The bank's balance reports still tell the truth: when the
/// balance moved more than the messages explain, the difference becomes one
/// "Not in messages" entry between the two reports. It shrinks (and goes)
/// as late messages for that time arrive.
class GapFinder {
  GapFinder(this.repo, {this.now});

  final Repository repo;

  /// For tests.
  final DateTime? now;

  /// Differences under this are rounding, not missing payments.
  static const minGap = 100; // ₹1

  /// Only recent gaps: older history arrives reviewed, and a gap across
  /// a long stretch can't say which month the money went.
  static const lookBack = Duration(days: 120);
  static const maxSpan = Duration(days: 35);

  /// Returns (added or changed, removed).
  (int, int) run() {
    var changed = 0, removed = 0;
    final now = this.now ?? DateTime.now();
    final unconfirmed = {for (final a in repo.accountsToCheck()) a.id};
    repo.batch(() {
      for (final a in repo.accounts(kind: AccountKind.bank, deposits: false)) {
        if (a.id == Repository.unsortedId || unconfirmed.contains(a.id)) continue;
        final snaps = repo
            .snapshots(a.id)
            .where((s) => s.kind == SnapshotKind.balance)
            .toList()
          ..sort((x, y) => x.at.compareTo(y.at));
        final wanted = <String>{};
        for (var i = 1; i < snaps.length; i++) {
          final s1 = snaps[i - 1], s2 = snaps[i];
          if (now.difference(s2.at) > lookBack) continue;
          if (s2.at.difference(s1.at) > maxSpan) continue;
          if (!s2.at.isAfter(s1.at)) continue;
          final key = gapKey(a.id, s2.at);
          final gap = s2.value - (s1.value + repo.netBetween(a.id, s1.at, s2.at));
          final existing = repo.txnBySourceKey(key);
          if (gap.abs() < minGap || repo.wasRejected(key)) {
            if (existing != null) {
              repo.deleteTxn(existing.id);
              removed++;
            }
            continue;
          }
          wanted.add(key);
          final type = gap < 0 ? TxType.expense : TxType.income;
          final amount = gap.abs();
          if (existing != null && existing.amount == amount && existing.type == type) continue;
          final day = DateFormat('d MMM');
          final note = '$gapNotePrefix${a.name} ${gap < 0 ? 'fell' : 'rose'} ${formatMoney(amount)} '
              'more than your messages explain, between ${day.format(s1.at)} and ${day.format(s2.at)}.';
          final keepYours = existing != null && existing.type == type;
          repo.saveTxn(Txn(
            id: existing?.id ?? 'gap-${a.id}-${s2.at.millisecondsSinceEpoch}',
            type: type,
            amount: amount,
            accountId: a.id,
            // Your category and title stay if you changed them.
            categoryId: keepYours ? existing.categoryId : (gap < 0 ? 'untracked' : 'untracked_in'),
            method: PayMethod.upi,
            title: keepYours ? existing.title : 'Not in messages',
            note: note,
            // Just before the report, so the report's balance includes it.
            occurredAt: s2.at.subtract(const Duration(seconds: 1)),
            source: TxSource.sms,
            isNew: true,
            sourceKey: key,
          ));
          changed++;
        }
        // Reports that went away (deleted, or merged) take their gap along.
        for (final t in repo.gapTxns(a.id)) {
          if (!wanted.contains(t.sourceKey)) {
            repo.deleteTxn(t.id);
            removed++;
          }
        }
      }
    });
    return (changed, removed);
  }
}
