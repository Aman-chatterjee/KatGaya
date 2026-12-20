import 'package:uuid/uuid.dart';

import '../capture/gaps.dart';
import '../capture/ingest.dart';
import '../capture/parser.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'statement_reader.dart';
import '../capture/deposit_booking.dart';

const _uuid = Uuid();

/// What importing a statement into an account would do.
class ImportPlan {
  ImportPlan(this.accountId, this.file, this.known, this.fresh, this.joins,
      {this.pairs = const {}, this.cardPayments = const {}});

  final String accountId;
  final StatementFile file;

  /// Lines KatGaya already has (from SMS, notifications, mini statements).
  final List<StatementRow> known;

  /// Lines it will add.
  final List<StatementRow> fresh;

  /// Lines that complete a transfer KatGaya saw only one side of
  /// (a card bill payment whose bank side was missing): line -> transaction.
  final Map<StatementRow, Txn> joins;

  /// Money between your own accounts, seen on the other account only
  /// (SBI -> IPPB, where IPPB's SMS said "received"): line -> that side.
  final Map<StatementRow, Txn> pairs;

  /// Lines among [fresh] that pay one of your cards: line -> card account.
  final Map<StatementRow, Account> cardPayments;
}

bool _isDebitFor(Txn t, String accountId) =>
    t.type == TxType.transfer ? t.accountId == accountId : t.type == TxType.expense;

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

/// Days between a transaction and a statement line's date (0 = same day).
int _daysApart(DateTime t, DateTime line) => _day(t).difference(_day(line)).inDays;

/// The card a statement line pays, if it names one of yours:
/// "UPI/DR/400000000105/Suryoday/YESB/suryodaysf" pays the Suryoday card.
Account? cardPaidBy(String description, List<Account> cards) {
  final l = description.toLowerCase();
  for (final c in cards) {
    final words = '${c.institution} ${c.name}'
        .toLowerCase()
        .split(RegExp(r'[^a-z]+'))
        .where((w) => w.length >= 5 && !const {'credit', 'small', 'finance', 'money', 'stable'}.contains(w));
    if (words.any(l.contains)) return c;
    if (c.last4.isNotEmpty && RegExp('(?:credit card|card|cc)\\D{0,20}${c.last4}\\b').hasMatch(l)) return c;
  }
  return null;
}

/// Matches each statement line to what's already recorded: same amount, same
/// direction, the same day first, then a day either side (an SMS can arrive
/// the day after).
ImportPlan planImport(Repository repo, String accountId, StatementFile file) {
  final known = <StatementRow>[], fresh = <StatementRow>[];
  final joins = <StatementRow, Txn>{}, pairs = <StatementRow, Txn>{};
  final cardPayments = <StatementRow, Account>{};
  if (file.rows.isEmpty) return ImportPlan(accountId, file, known, fresh, joins);
  final from = file.from!.subtract(const Duration(days: 2));
  final to = file.to!.add(const Duration(days: 3));
  final mine = repo
      .transactions(from: from, to: to, accountId: accountId)
      .where((t) => !isGapKey(t.sourceKey))
      .toList();
  // The other side of a transfer you have only half of.
  final halves = repo
      .transactions(from: from, to: to, accountId: Repository.unsortedId)
      .where((t) => t.type == TxType.transfer && t.accountId == Repository.unsortedId)
      .toList();
  // Your other accounts' income and spending, for money moved between them.
  final others = repo
      .transactions(from: from, to: to)
      .where((t) =>
          t.type != TxType.transfer &&
          t.accountId != accountId &&
          t.accountId != Repository.unsortedId &&
          !isGapKey(t.sourceKey))
      .toList();
  final cards = repo.accounts(kind: AccountKind.card);
  final used = <String>{};
  final matched = <StatementRow, Txn>{};

  // Same day first, so two equal payments a day apart each find their own.
  for (final maxDays in [0, 1]) {
    for (final r in file.rows) {
      if (matched.containsKey(r)) continue;
      for (final t in mine) {
        if (used.contains(t.id) || t.amount != r.amount || _isDebitFor(t, accountId) != r.debit) continue;
        final d = _daysApart(t.occurredAt, r.date);
        if (d < -maxDays || d > maxDays) continue;
        used.add(t.id);
        matched[r] = t;
        break;
      }
    }
  }

  for (final r in file.rows) {
    if (matched.containsKey(r)) {
      known.add(r);
      continue;
    }
    bool close(Txn t) => _daysApart(t.occurredAt, r.date).abs() <= 1;
    if (r.debit) {
      final half = halves.where((t) => !used.contains(t.id) && t.amount == r.amount && close(t)).firstOrNull;
      if (half != null) {
        used.add(half.id);
        joins[r] = half;
        continue;
      }
    }
    // Out of here and into another of your accounts (or the other way).
    final other = others
        .where((t) =>
            !used.contains(t.id) &&
            t.amount == r.amount &&
            close(t) &&
            (t.type == TxType.income) == r.debit)
        .firstOrNull;
    if (other != null) {
      used.add(other.id);
      pairs[r] = other;
      continue;
    }
    // The payment for one of your FDs is not a card bill, even at the same bank.
    if (r.debit && depositFunded(repo, amount: r.amount, at: r.date, text: r.description) != null) {
      fresh.add(r);
      continue;
    }
    if (r.debit) {
      final card = cardPaidBy(r.description, cards);
      if (card != null) cardPayments[r] = card;
    }
    fresh.add(r);
  }
  return ImportPlan(accountId, file, known, fresh, joins, pairs: pairs, cardPayments: cardPayments);
}

/// The other party, from a bank's description:
/// "TO TRANSFER-UPI/DR/534512345678/PRIYA SHARMA/SBIN/priya@oksbi/Payment"
/// -> "Priya Sharma".
String payeeFromDescription(String desc) {
  const skip = {
    'to', 'by', 'transfer', 'trf', 'upi', 'dr', 'cr', 'neft', 'imps', 'rtgs', 'payment', 'paid',
    'via', 'inb', 'mob', 'mb', 'yono', 'ach', 'nach', 'ecs', 'pos', 'atm', 'wdl', 'tfr', 'deposit',
    'withdrawal', 'cash', 'chq', 'cheque', 'clg', 'inward', 'outward', 'p2a', 'p2m', 'rev',
  };
  for (final part in desc.split(RegExp(r'[/*|]|\s-\s|-(?=[A-Z])'))) {
    final p = part.trim();
    if (p.length < 3 || p.contains('@')) continue;
    if (RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$').hasMatch(p)) continue; // IFSC
    if (RegExp(r'^[A-Z]{4}$').hasMatch(p)) continue; // bank code
    if (!RegExp(r'[a-zA-Z]{3}').hasMatch(p)) continue;
    final words = p.toLowerCase().split(RegExp(r'[\s\-]+')).where((w) => w.isNotEmpty);
    if (words.every(skip.contains)) continue;
    final name = cleanMerchantName(p);
    if (name.isNotEmpty) return name;
  }
  return '';
}

PayMethod _method(String d) {
  final l = d.toLowerCase();
  if (l.contains('upi')) return PayMethod.upi;
  if (RegExp(r'\b(?:pos|atm|card|ecom)\b').hasMatch(l)) return PayMethod.card;
  if (RegExp(r'\b(?:nach|ach|ecs|si|emi|mandate|autopay)\b').hasMatch(l)) return PayMethod.autodebit;
  return PayMethod.netbanking;
}

/// Adds the new lines, completes half-seen transfers and records the
/// closing balance. Recent lines go to Review to be categorised.
/// Returns how many were added.
int applyImport(Repository repo, ImportPlan plan, {DateTime? now}) {
  final when = now ?? DateTime.now();
  var added = 0;
  repo.batch(() {
    var n = 0;
    for (final r in plan.fresh) {
      final card = plan.cardPayments[r];
      if (card != null) {
        repo.saveTxn(Txn(
          id: _uuid.v4(),
          type: TxType.transfer,
          amount: r.amount,
          accountId: plan.accountId,
          toAccountId: card.id,
          method: _method(r.description),
          title: 'Card bill payment',
          occurredAt: DateTime(r.date.year, r.date.month, r.date.day, 12).add(Duration(seconds: n++)),
          source: TxSource.sms,
          note: 'From your bank statement: ${r.description}',
          sourceKey: 'file:${plan.accountId}:${r.date.millisecondsSinceEpoch}:d:${r.amount}:$n',
        ));
        added++;
        continue;
      }
      final fd = r.debit ? depositFunded(repo, amount: r.amount, at: r.date, text: r.description) : null;
      if (fd != null) {
        fundDeposit(
            repo,
            Txn(
              id: _uuid.v4(),
              type: TxType.expense,
              amount: r.amount,
              accountId: plan.accountId,
              method: _method(r.description),
              title: 'Fixed deposit',
              occurredAt: DateTime(r.date.year, r.date.month, r.date.day, 12).add(Duration(seconds: n++)),
              source: TxSource.sms,
              ref: r.ref,
              note: 'From your bank statement: ${r.description}',
              sourceKey: 'file:${plan.accountId}:${r.date.millisecondsSinceEpoch}:d:${r.amount}:$n',
            ),
            fd);
        added++;
        continue;
      }
      final payee = payeeFromDescription(r.description);
      final dir = r.debit ? Direction.debit : Direction.credit;
      final cash = RegExp(r'\b(?:atm|cash wdl|cash withdrawal)\b', caseSensitive: false).hasMatch(r.description);
      final category = (payee.isEmpty ? null : repo.learnedCategory(merchantKey(payee))) ??
          guessCategory(payee, r.description, dir) ??
          (r.debit ? 'other_expense' : 'other_income');
      repo.saveTxn(Txn(
        id: _uuid.v4(),
        type: r.debit ? TxType.expense : TxType.income,
        amount: r.amount,
        accountId: plan.accountId,
        categoryId: category,
        method: _method(r.description),
        title: cash ? 'Cash withdrawal' : (payee.isNotEmpty ? payee : (r.debit ? 'Payment' : 'Money received')),
        // Midday, in file order, so lines of one day keep their order.
        occurredAt: DateTime(r.date.year, r.date.month, r.date.day, 12).add(Duration(seconds: n++)),
        source: TxSource.sms,
        isNew: Ingestor.inReviewMonth(r.date, when),
        ref: r.ref,
        note: 'From your bank statement: ${r.description}',
        sourceKey: 'file:${plan.accountId}:${r.date.millisecondsSinceEpoch}:${r.debit ? 'd' : 'c'}:${r.amount}:$n',
      ));
      added++;
    }
    for (final e in plan.joins.entries) {
      repo.saveTxn(e.value.copyWith(accountId: plan.accountId));
    }
    for (final e in plan.pairs.entries) {
      repo.saveTxn(_asTransfer(repo, e.value, plan.accountId, e.key.debit));
    }
    // The balance at the end of the statement.
    final last = plan.file.rows.lastWhere((r) => r.balance != null, orElse: () => plan.file.rows.last);
    if (last.balance != null) {
      final endOfDay = DateTime(last.date.year, last.date.month, last.date.day, 23, 59, 59);
      repo.addSnapshot(plan.accountId, endOfDay.isAfter(when) ? when : endOfDay, SnapshotKind.balance,
          last.balance!, source: 'file');
    }
  });
  GapFinder(repo, now: when).run();
  return added;
}

/// [t] on another account, made the other side of a transfer with [here].
Txn _asTransfer(Repository repo, Txn t, String here, bool outOfHere) {
  final from = outOfHere ? here : t.accountId;
  final to = outOfHere ? t.accountId : here;
  final toAcc = repo.account(to);
  return t.copyWith(
    type: TxType.transfer,
    accountId: from,
    toAccountId: () => to,
    categoryId: () => null,
    title: toAcc?.kind == AccountKind.card ? 'Card bill payment' : 'Transfer',
  );
}

/// One-time, after the first statement imports: lines that were money
/// between your own accounts, or card bill payments, become transfers.
/// Returns how many were fixed.
int repairImports(Repository repo) {
  var fixed = 0;
  final cards = repo.accounts(kind: AccountKind.card);
  repo.batch(() {
    final all = repo.transactions();
    final imported = all.where((t) => (t.sourceKey ?? '').startsWith('file:') && t.type != TxType.transfer);
    final used = <String>{};
    for (final t in imported) {
      final desc = t.note.replaceFirst('From your bank statement: ', '');
      final debit = t.type == TxType.expense;
      final other = all
          .where((o) =>
              !used.contains(o.id) &&
              o.id != t.id &&
              o.type != TxType.transfer &&
              o.accountId != t.accountId &&
              o.accountId != Repository.unsortedId &&
              !(o.sourceKey ?? '').startsWith('file:') &&
              !isGapKey(o.sourceKey) &&
              o.amount == t.amount &&
              (o.type == TxType.income) == debit &&
              _daysApart(o.occurredAt, t.occurredAt).abs() <= 1)
          .firstOrNull;
      if (other != null) {
        used.add(other.id);
        repo.saveTxn(_asTransfer(repo, other, t.accountId, debit));
        repo.deleteTxn(t.id);
        fixed++;
        continue;
      }
      final card = debit ? cardPaidBy(desc, cards) : null;
      if (card != null) {
        repo.saveTxn(t.copyWith(
          type: TxType.transfer,
          toAccountId: () => card.id,
          categoryId: () => null,
          title: 'Card bill payment',
        ));
        fixed++;
      }
    }
  });
  return fixed;
}
