import 'package:uuid/uuid.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../invest/deposits.dart';
import '../invest/investment.dart';

/// An FD or RD you just opened, as its booking message tells it: "Your fixed
/// deposit of INR 50000.00 with Utkarsh Small Finance Bank is successfully
/// created" (Stable Money), or a bank's "FD A/c XX1234 opened for Rs 50,000
/// @ 7.25% p.a., maturity date 12-03-2028, maturity amount Rs 57,800".
class DepositBooking {
  const DepositBooking({
    required this.type,
    required this.amount,
    this.bank = '',
    this.rate,
    this.maturity,
    this.maturityAmount,
    this.months,
    this.days,
  });

  final InvestType type;

  /// Paise: the FD's principal, or an RD's monthly instalment.
  final int amount;

  /// "Utkarsh Small Finance Bank"; empty if not named.
  final String bank;

  /// Yearly, in percent (8.1 = 8.1%).
  final double? rate;
  final DateTime? maturity;
  final int? maturityAmount;

  /// The tenure, if given: whole months and days on top.
  final int? months;
  final int? days;

  /// The maturity date: as given, or worked out from the tenure.
  DateTime? maturityFrom(DateTime start) {
    if (maturity != null) return maturity;
    if (months == null && days == null) return null;
    final d = DateTime(start.year, start.month, start.day);
    return addMonths(d, months ?? 0).add(Duration(days: days ?? 0));
  }

  /// "Utkarsh" from "Utkarsh Small Finance Bank".
  String get shortBank {
    final words = bank
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty && !_bankFiller.contains(w.toLowerCase()))
        .toList();
    return words.isEmpty ? bank : words.join(' ');
  }
}

const _bankFiller = {
  'small', 'finance', 'bank', 'sfb', 'ltd', 'ltd.', 'limited', 'the', 'co-operative', 'cooperative',
};

final _isDeposit = RegExp(r'\b(?:fixed deposit|term deposit|recurring deposit|fd|rd|tdr|stdr)\b', caseSensitive: false);
final _opened = RegExp(
    r'\b(?:created|booked|opened|placed|open(?:ed)? successfully|successfully (?:created|booked|opened)|'
    r'congratulations)\b',
    caseSensitive: false);
// Messages about an FD that already exists: not a new booking.
final _notNew = RegExp(
    r'\b(?:matured|will mature|maturing|is due for maturity|closed|closure|renewed|auto[- ]?renew|'
    r'premature|interest (?:of|amount)?[^.]{0,20}credited|payment towards|processed|failed|'
    r'reminder|due on|instal+ment (?:of|for)[^.]{0,30}(?:paid|received|debited))\b',
    caseSensitive: false);
final _money = RegExp(r'(?:INR|Rs\.?|₹)\s*([\d,]+(?:\.\d{1,2})?)', caseSensitive: false);

/// The booking in [text], if it's one.
DepositBooking? parseDepositBooking(String text) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ');
  final kind = _isDeposit.firstMatch(t);
  if (kind == null || !_opened.hasMatch(t) || _notNew.hasMatch(t)) return null;
  final rd = RegExp(r'recurring|\brd\b', caseSensitive: false).hasMatch(kind.group(0)!);

  // The amount: the one named as the deposit (or instalment), else the first.
  int? paise(String s) {
    final v = double.tryParse(s.replaceAll(',', ''));
    return v == null ? null : (v * 100).round();
  }

  final maturityAmount = RegExp(
          r'maturity (?:amount|value)(?: of| is| will be)?\s*:?\s*(?:INR|Rs\.?|₹)\s*([\d,]+(?:\.\d{1,2})?)',
          caseSensitive: false)
      .firstMatch(t);
  int? amount;
  final named = RegExp(
          r'(?:deposit|fd|rd|instal+ment|amount)\s*(?:a/?c\s*\S+\s*)?(?:of|for|amount|:)\s*(?:INR|Rs\.?|₹)\s*([\d,]+(?:\.\d{1,2})?)',
          caseSensitive: false)
      .firstMatch(t);
  if (named != null) amount = paise(named.group(1)!);
  if (amount == null) {
    for (final m in _money.allMatches(t)) {
      if (maturityAmount != null && m.start >= maturityAmount.start && m.end <= maturityAmount.end) continue;
      amount = paise(m.group(1)!);
      break;
    }
  }
  if (amount == null || amount <= 0) return null;

  final bank = RegExp(
          r'\b(?:with|in|at)\s+((?:[A-Z][\w&.]*\s+){0,5}?(?:Small Finance Bank|Finance Bank|Bank|SFB|Post Office|India Post)'
          r'(?:\s+(?:Ltd\.?|Limited))?)',
          caseSensitive: false)
      .firstMatch(t);

  final rate = RegExp(r'(?:@|at|rate|roi|interest)[^%\d]{0,25}(\d{1,2}(?:\.\d{1,3})?)\s*%', caseSensitive: false)
          .firstMatch(t) ??
      RegExp(r'(\d{1,2}(?:\.\d{1,3})?)\s*%\s*(?:p\.?\s*a\.?|per annum|interest)', caseSensitive: false)
          .firstMatch(t);

  final maturityDate = RegExp('matur\\w*(?:\\s+date)?(?:\\s+(?:is|on|of))?\\s*:?\\s*($_datePattern)',
          caseSensitive: false)
      .firstMatch(t);

  int? months, days;
  final tenure = RegExp(
          r'(?:tenure|period|term|for)\s*(?:of\s*)?:?\s*((?:\d+\s*(?:years?|yrs?|y|months?|mths?|m|days?|d)\b[\s,&and]*){1,3})',
          caseSensitive: false)
      .firstMatch(t);
  if (tenure != null) {
    for (final p in RegExp(r'(\d+)\s*(years?|yrs?|y|months?|mths?|m|days?|d)\b', caseSensitive: false)
        .allMatches(tenure.group(1)!)) {
      final n = int.parse(p.group(1)!);
      final unit = p.group(2)!.toLowerCase();
      if (unit.startsWith('y')) {
        months = (months ?? 0) + 12 * n;
      } else if (unit.startsWith('m')) {
        months = (months ?? 0) + n;
      } else {
        days = (days ?? 0) + n;
      }
    }
  }

  final r = rate == null ? null : double.tryParse(rate.group(1)!);
  return DepositBooking(
    type: rd ? InvestType.rd : InvestType.fd,
    amount: amount,
    bank: bank?.group(1)?.trim() ?? '',
    rate: r != null && r > 0 && r < 20 ? r : null,
    maturity: maturityDate == null ? null : parseLooseDate(maturityDate.group(1)!),
    maturityAmount: maturityAmount == null ? null : paise(maturityAmount.group(1)!),
    months: months,
    days: days,
  );
}

const _datePattern = r'\d{1,2}[-/. ](?:\d{1,2}|[A-Za-z]{3,9})[-/. ,]+\d{2,4}';
const _monthNames = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};

/// "31-07-2028", "31/07/28", "31-Jul-2028", "31 July 2028" (day first, as
/// Indian banks write it).
DateTime? parseLooseDate(String s) {
  final m = RegExp(r'(\d{1,2})[-/. ]([A-Za-z]{3,9}|\d{1,2})[-/. ,]+(\d{2,4})').firstMatch(s);
  if (m == null) return null;
  final d = int.parse(m.group(1)!);
  final mon = int.tryParse(m.group(2)!) ?? _monthNames[m.group(2)!.substring(0, 3).toLowerCase()];
  var y = int.parse(m.group(3)!);
  if (y < 100) y += 2000;
  if (mon == null || mon < 1 || mon > 12 || d < 1 || d > 31) return null;
  return DateTime(y, mon, d);
}

/// Words that name an account's bank in a payment's description ("Suryoday"
/// in "UPI/DR/4000.../Suryoday/YESB/suryodaysf").
Set<String> bankWords(Account a) => '${a.institution} ${a.name}'
    .toLowerCase()
    .split(RegExp(r'[^a-z]+'))
    .where((w) => w.length >= 4 && !const {
          'stable', 'money', 'small', 'finance', 'bank', 'fixed', 'deposit', 'recurring', 'term',
          'with', 'india', 'post', 'office', 'limited',
        }.contains(w))
    .toSet();

final _fdWords = RegExp(r'digitalfd|fixed ?deposit|\bfd\b|term ?deposit|\btdr\b', caseSensitive: false);

/// The FD that a payment of [amount] at [at] paid for, if one fits: an FD
/// of that amount started within three days of it, whose bank the
/// payment's [text] names (or that says it's an FD).
Account? depositFunded(Repository repo, {required int amount, required DateTime at, required String text}) {
  final invs = repo.investments();
  final lower = text.toLowerCase();
  for (final a in repo.accounts(deposits: true)) {
    final inv = invs[a.id];
    if (inv == null || inv.type != InvestType.fd || inv.start == null) continue;
    if ((calendarDays(inv.start!, at)).abs() > 3) continue;
    final principal = (inv.value != null && !inv.valueIncludesInterest) ? inv.value : null;
    if (amount != principal && amount != a.openingBalance) continue;
    if (bankWords(a).any(lower.contains) || _fdWords.hasMatch(text)) return a;
  }
  return null;
}

/// [t] (money out of a bank account) made the payment into the FD [fd].
/// The FD's own "put in" then comes from this payment, so it's not counted
/// twice.
void fundDeposit(Repository repo, Txn t, Account fd) {
  repo.batch(() {
    repo.saveTxn(t.copyWith(
      type: TxType.transfer,
      toAccountId: () => fd.id,
      categoryId: () => null,
      title: 'Fixed deposit',
    ));
    if (fd.openingBalance == t.amount) {
      repo.saveAccount(fd.copyWith(openingBalance: 0));
      final created = t.occurredAt.subtract(const Duration(minutes: 1));
      if (created.isBefore(fd.createdAt)) repo.setAccountCreated(fd.id, created);
    }
  });
}

/// Records [b], booked at [at]: fills in the FD you already added (same
/// bank and amount, started within three days), or adds it. Its payment,
/// if already captured as spending or a card bill, moves into it.
/// Returns the FD's account.
Account recordBooking(Repository repo, DepositBooking b, DateTime at, {String via = ''}) {
  final day = DateTime(at.year, at.month, at.day);
  final invs = repo.investments();
  final words = b.shortBank.toLowerCase().split(RegExp(r'[^a-z]+')).where((w) => w.length >= 4).toSet();
  Account? existing;
  for (final a in repo.accounts(deposits: true)) {
    final inv = invs[a.id];
    if (inv == null || inv.type != b.type) continue;
    final principal = b.type == InvestType.rd ? inv.installment : (inv.value ?? a.openingBalance);
    if (principal != b.amount && a.openingBalance != b.amount) continue;
    if (inv.start != null && calendarDays(inv.start!, day).abs() > 3) continue;
    if (words.isNotEmpty && !bankWords(a).any(words.contains)) continue;
    existing = a;
    break;
  }

  final Account account;
  if (existing != null) {
    account = existing;
    final inv = invs[existing.id]!;
    final start = inv.start ?? day;
    repo.saveInvestment(inv.copyWith(
      rate: inv.rate == null && b.rate != null ? () => b.rate : null,
      start: inv.start == null ? () => day : null,
      maturity: inv.maturity == null && b.maturityFrom(start) != null ? () => b.maturityFrom(start) : null,
    ));
  } else {
    final name = [
      if (via.isNotEmpty) via,
      if (b.shortBank.isNotEmpty) via.isEmpty ? '${b.shortBank} ${b.type.label}' : '(${b.shortBank})',
    ].join(' ');
    account = Account(
      id: const Uuid().v4(),
      kind: AccountKind.bank,
      name: name.isEmpty ? b.type.label : name,
      institution: b.bank,
      // Until the payment for it shows up: what you put in.
      openingBalance: b.type == InvestType.fd ? b.amount : 0,
      createdAt: at,
    );
    repo.batch(() {
      repo.saveAccount(account);
      repo.saveInvestment(Investment(
        accountId: account.id,
        type: b.type,
        rate: b.rate,
        start: day,
        maturity: b.maturityFrom(day),
        installment: b.type == InvestType.rd ? b.amount : null,
      ));
    });
  }

  // Its payment may already be in, filed as spending or as a card bill.
  if (b.type == InvestType.fd) _linkPayment(repo, repo.account(account.id)!, b.amount, at);
  return repo.account(account.id)!;
}

/// The payment for the FD [fd] (of [amount], around [at]), if it was filed
/// as spending or as a card bill, moved into it. Returns whether one was.
bool _linkPayment(Repository repo, Account fd, int amount, DateTime at) {
  final banks = {for (final a in repo.accounts(kind: AccountKind.bank, deposits: false)) a.id};
  final words = bankWords(fd);
  for (final t in repo.transactionsNear(amount, at, const Duration(days: 3))) {
    if (!banks.contains(t.accountId)) continue;
    final spent = t.type == TxType.expense;
    final wrongCard = t.type == TxType.transfer && repo.account(t.toAccountId ?? '')?.kind == AccountKind.card;
    if (!spent && !wrongCard) continue;
    final text = '${t.title} ${t.note} ${t.raw}'.toLowerCase();
    if (!words.any(text.contains) && !_fdWords.hasMatch(text)) continue;
    fundDeposit(repo, t, fd);
    return true;
  }
  return false;
}

/// For every FD with a start date: its payment, if filed as spending or as a
/// card bill (a statement line "UPI/DR/.../Suryoday" read as the Suryoday
/// card's bill), moved into it. Returns how many were moved.
int linkDepositPayments(Repository repo) {
  final invs = repo.investments();
  var moved = 0;
  for (final a in repo.accounts(deposits: true)) {
    final inv = invs[a.id];
    if (inv == null || inv.type != InvestType.fd || inv.start == null) continue;
    final amount = (inv.value != null && !inv.valueIncludesInterest) ? inv.value! : a.openingBalance;
    if (amount <= 0) continue;
    final noon = DateTime(inv.start!.year, inv.start!.month, inv.start!.day, 12);
    if (_linkPayment(repo, a, amount, noon)) moved++;
  }
  return moved;
}
