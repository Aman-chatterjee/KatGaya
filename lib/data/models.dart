import 'package:sqlite3/sqlite3.dart';

enum AccountKind {
  bank('Bank account'),
  card('Credit card');

  const AccountKind(this.label);
  final String label;
}

/// A bank account or a credit card.
///
/// Every account has one running balance:
///   balance = opening + income − expenses − transfers out + transfers in.
/// For a credit card the balance is negative while money is owed, so the
/// card's due is −balance and its available limit is limit + balance.
class Account {
  const Account({
    required this.id,
    required this.kind,
    required this.name,
    this.institution = '',
    this.last4 = '',
    this.openingBalance = 0,
    this.creditLimit = 0,
    this.dueDay,
    this.archived = false,
    required this.createdAt,
    this.deposit = false,
  });

  /// An RD, FD or similar: your money, but not spendable. Shown under
  /// Investments, never in Spendable.
  final bool deposit;

  final String id;
  final AccountKind kind;
  final String name;
  final String institution;

  /// Last 4 digits of the account or card number, used to match bank SMS.
  final String last4;

  /// Paise. For cards: minus the amount owed when the card was added.
  final int openingBalance;

  /// Paise, cards only.
  final int creditLimit;

  /// Day of the month the card bill is due, cards only.
  final int? dueDay;
  final bool archived;
  final DateTime createdAt;

  bool get isCard => kind == AccountKind.card;

  String get displayName => last4.isEmpty ? name : '$name ••$last4';

  Account copyWith({
    String? name,
    String? institution,
    String? last4,
    int? openingBalance,
    int? creditLimit,
    int? Function()? dueDay,
    bool? archived,
  }) =>
      Account(
        id: id,
        kind: kind,
        name: name ?? this.name,
        institution: institution ?? this.institution,
        last4: last4 ?? this.last4,
        openingBalance: openingBalance ?? this.openingBalance,
        creditLimit: creditLimit ?? this.creditLimit,
        dueDay: dueDay != null ? dueDay() : this.dueDay,
        archived: archived ?? this.archived,
        createdAt: createdAt,
        deposit: deposit,
      );

  factory Account.fromRow(Row r) => Account(
        id: r['id'] as String,
        kind: AccountKind.values.byName(r['kind'] as String),
        name: r['name'] as String,
        institution: r['institution'] as String,
        last4: r['last4'] as String,
        openingBalance: r['opening_balance'] as int,
        creditLimit: r['credit_limit'] as int,
        dueDay: r['due_day'] as int?,
        archived: (r['archived'] as int) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
        deposit: ((r['deposit'] as int?) ?? 0) == 1,
      );
}

enum TxType {
  expense('Expense'),
  income('Income'),
  transfer('Transfer');

  const TxType(this.label);
  final String label;
}

enum PayMethod {
  upi('UPI'),
  card('Card'),
  netbanking('Net banking / NEFT / IMPS'),
  autodebit('Auto-debit / EMI / Cheque');

  const PayMethod(this.label);
  final String label;
}

class Category {
  const Category({
    required this.id,
    required this.name,
    required this.kind,
    required this.icon,
    required this.color,
    this.sort = 0,
    this.hidden = false,
    this.builtin = false,
  });

  final String id;
  final String name;

  /// [TxType.expense] or [TxType.income].
  final TxType kind;

  /// Key into the icon table in ui/widgets/category_icon.dart.
  final String icon;
  final int color;
  final int sort;
  final bool hidden;
  final bool builtin;

  factory Category.fromRow(Row r) => Category(
        id: r['id'] as String,
        name: r['name'] as String,
        kind: TxType.values.byName(r['kind'] as String),
        icon: r['icon'] as String,
        color: r['color'] as int,
        sort: r['sort'] as int,
        hidden: (r['hidden'] as int) == 1,
        builtin: (r['builtin'] as int) == 1,
      );
}

/// Where a transaction came from. Phase 1 only has manual entries.
enum TxSource { manual, sms, notification, email }

class Txn {
  const Txn({
    required this.id,
    required this.type,
    required this.amount,
    required this.accountId,
    this.toAccountId,
    this.categoryId,
    required this.method,
    this.title = '',
    this.note = '',
    this.tags = const [],
    required this.occurredAt,
    this.source = TxSource.manual,
    this.isNew = false,
    this.ref = '',
    this.raw = '',
    this.sourceKey,
  });

  final String id;
  final TxType type;

  /// Paise, always positive; [type] gives the direction.
  final int amount;

  /// The account money left (expense, transfer) or arrived in (income).
  final String accountId;

  /// Transfers only: the account money arrived in.
  final String? toAccountId;
  final String? categoryId;
  final PayMethod method;

  /// Merchant / payee / payer.
  final String title;
  final String note;
  final List<String> tags;
  final DateTime occurredAt;
  final TxSource source;

  /// Detected automatically and not yet looked at.
  final bool isNew;

  /// UPI / UTR / reference number from the bank, if any.
  final String ref;

  /// The original message it was read from (stored encrypted).
  final String raw;

  /// Identifies the message it came from, so it is never added twice.
  final String? sourceKey;

  Txn copyWith({
    TxType? type,
    String? accountId,
    String? Function()? toAccountId,
    String? Function()? categoryId,
    String? title,
    String? ref,
    String? raw,
    bool? isNew,
    String? note,
  }) =>
      Txn(
        id: id,
        type: type ?? this.type,
        amount: amount,
        accountId: accountId ?? this.accountId,
        toAccountId: toAccountId != null ? toAccountId() : this.toAccountId,
        categoryId: categoryId != null ? categoryId() : this.categoryId,
        method: method,
        title: title ?? this.title,
        note: note ?? this.note,
        tags: tags,
        occurredAt: occurredAt,
        source: source,
        isNew: isNew ?? this.isNew,
        ref: ref ?? this.ref,
        raw: raw ?? this.raw,
        sourceKey: sourceKey,
      );

  factory Txn.fromRow(Row r) => Txn(
        id: r['id'] as String,
        type: TxType.values.byName(r['type'] as String),
        amount: r['amount'] as int,
        accountId: r['account_id'] as String,
        toAccountId: r['to_account_id'] as String?,
        categoryId: r['category_id'] as String?,
        method: PayMethod.values.byName(r['method'] as String),
        title: r['title'] as String,
        note: r['note'] as String,
        tags: (r['tags'] as String)
            .split(' ')
            .where((t) => t.isNotEmpty)
            .toList(),
        occurredAt:
            DateTime.fromMillisecondsSinceEpoch(r['occurred_at'] as int),
        source: TxSource.values.byName(r['source'] as String),
        isNew: (r['is_new'] as int) == 1,
        ref: (r['ref'] as String?) ?? '',
        raw: (r['raw'] as String?) ?? '',
        sourceKey: r['source_key'] as String?,
      );
}

/// Totals for the Home screen.
class Overview {
  const Overview({
    required this.bankTotal,
    required this.creditAvailable,
    required this.cardDue,
    required this.bankCount,
    required this.cardCount,
    this.unknownCount = 0,
  });

  /// Accounts left out of the totals because their balance isn't known.
  final int unknownCount;

  final int bankTotal;
  final int creditAvailable;
  final int cardDue;
  final int bankCount;
  final int cardCount;

  /// Bank balances plus unused credit limit.
  int get spendable => bankTotal + creditAvailable;
}

class MonthTotals {
  const MonthTotals(
      {required this.spent, required this.income, this.invested = 0, this.fromPeople = 0});

  /// Spending, without money put into investments (that's still yours).
  final int spent;
  final int income;
  final int invested;

  /// Money people sent back (you paid for them, gave cash...): not income.
  final int fromPeople;

  int get net => income - spent;
}


enum SnapshotKind { balance, available }

/// A balance the bank reported (or you entered) at a moment in time.
class BalanceSnapshot {
  const BalanceSnapshot({
    this.id = 0,
    required this.accountId,
    required this.at,
    required this.kind,
    required this.value,
    required this.source,
  });

  final int id;
  final String accountId;
  final DateTime at;
  final SnapshotKind kind;

  /// Paise. A balance (negative = owed), or a card's available limit.
  final int value;

  /// 'sms', 'notification', 'statement' or 'manual'.
  final String source;

  factory BalanceSnapshot.fromRow(Row r) => BalanceSnapshot(
        id: r['id'] as int,
        accountId: r['account_id'] as String,
        at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
        kind: SnapshotKind.values.byName(r['kind'] as String),
        value: r['value'] as int,
        source: r['source'] as String,
      );
}

/// Where an account's money stands right now.
class AccountMoney {
  const AccountMoney({
    required this.balance,
    this.available,
    this.dueKnown = true,
    this.known = true,
    this.snapshot,
  });

  /// False for an account KatGaya found in messages but whose balance no
  /// message (and not you) has told it yet. Left out of totals.
  final bool known;

  /// Negative = owed (cards).
  final int balance;

  /// Cards: unused credit limit.
  final int? available;

  /// False when a card's limit is unknown, so its due can't be worked out.
  final bool dueKnown;

  /// The bank-reported figure this is based on, if any.
  final BalanceSnapshot? snapshot;

  int get due => known && dueKnown && balance < 0 ? -balance : 0;
}
