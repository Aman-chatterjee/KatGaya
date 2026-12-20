import 'package:sqlite3/sqlite3.dart';

import 'models.dart';

/// How often something is paid.
enum Every {
  week('Every week', 'a week'),
  month('Every month', 'a month'),
  quarter('Every 3 months', 'a quarter'),
  halfYear('Every 6 months', 'every 6 months'),
  year('Every year', 'a year'),
  once('Once', 'once');

  const Every(this.label, this.per);
  final String label;

  /// "₹500 a month".
  final String per;

  /// The next date after [d].
  DateTime after(DateTime d) => switch (this) {
        week => d.add(const Duration(days: 7)),
        month => _addMonths(d, 1),
        quarter => _addMonths(d, 3),
        halfYear => _addMonths(d, 6),
        year => _addMonths(d, 12),
        once => d,
      };

  /// How many times a year.
  double get perYear => switch (this) {
        week => 52,
        month => 12,
        quarter => 4,
        halfYear => 2,
        year => 1,
        once => 0,
      };

  static Every byName(String? s) =>
      values.firstWhere((e) => e.name == s, orElse: () => Every.month);
}

/// Same day [n] months later, kept inside short months (31 Jan → 28 Feb).
DateTime _addMonths(DateTime d, int n) {
  final first = DateTime(d.year, d.month + n, 1);
  final last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, d.day > last ? last : d.day, d.hour, d.minute);
}

enum PolicyType {
  health('Health'),
  life('Life'),
  term('Term life'),
  bike('Two-wheeler'),
  car('Car'),
  home('Home'),
  travel('Travel'),
  other('Other');

  const PolicyType(this.label);
  final String label;

  static PolicyType byName(String? s) =>
      values.firstWhere((e) => e.name == s, orElse: () => PolicyType.other);
}

/// An insurance policy. Its premiums are spending, never investments.
class Policy {
  const Policy({
    required this.id,
    required this.type,
    this.insurer = '',
    this.number = '',
    this.covers = '',
    this.sumInsured = 0,
    this.baseCover = 0,
    this.premium = 0,
    this.every = Every.year,
    this.renewal,
    this.appPackage = '',
    this.payee = '',
    this.lastPaid,
    this.archived = false,
    required this.createdAt,
  });

  final String id;
  final PolicyType type;
  final String insurer;

  /// Policy number, as on the papers.
  final String number;

  /// Who or what it covers ("Self and parents", "KA 01 AB 1234").
  final String covers;

  /// What you can claim now: the base cover plus any no-claim bonus.
  final int sumInsured;

  /// The cover you bought, before any bonus (0: not given).
  final int baseCover;
  final int premium;
  final Every every;

  /// Next renewal (or premium due) date.
  final DateTime? renewal;

  /// An app to open for it (the insurer's or Policybazaar), if installed.
  final String appPackage;

  /// Words in the payment that mean "this policy's premium" (e.g.
  /// "policybazaar", "icici lombard"). Empty: the insurer's name.
  final String payee;
  final DateTime? lastPaid;
  final bool archived;
  final DateTime createdAt;

  String get title => [type.label, if (insurer.isNotEmpty) insurer].join(' · ');

  /// Premium per year, whatever the schedule.
  int get yearlyPremium => every == Every.once ? 0 : (premium * every.perYear).round();

  /// What payments are matched against: who it's paid to, and the insurer.
  String get matchWords => [payee, insurer].where((s) => s.trim().isNotEmpty).join(',');

  /// The bonus on top of the base cover.
  int get bonus => baseCover > 0 && sumInsured > baseCover ? sumInsured - baseCover : 0;

  Policy copyWith({DateTime? renewal, DateTime? lastPaid, bool? archived, int? premium, String? payee}) => Policy(
        id: id,
        type: type,
        insurer: insurer,
        number: number,
        covers: covers,
        sumInsured: sumInsured,
        baseCover: baseCover,
        premium: premium ?? this.premium,
        every: every,
        renewal: renewal ?? this.renewal,
        appPackage: appPackage,
        payee: payee ?? this.payee,
        lastPaid: lastPaid ?? this.lastPaid,
        archived: archived ?? this.archived,
        createdAt: createdAt,
      );

  factory Policy.fromRow(Row r) => Policy(
        id: r['id'] as String,
        type: PolicyType.byName(r['type'] as String?),
        insurer: r['insurer'] as String,
        number: r['number'] as String,
        covers: r['covers'] as String,
        sumInsured: r['sum_insured'] as int,
        baseCover: (r['base_cover'] as int?) ?? 0,
        premium: r['premium'] as int,
        every: Every.byName(r['every'] as String?),
        renewal: _date(r['renewal_at']),
        appPackage: r['app_package'] as String,
        payee: r['payee'] as String,
        lastPaid: _date(r['last_paid_at']),
        archived: (r['archived'] as int) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      );
}

/// Rent, a SIP, an EMI, a subscription, salary: money that comes or goes on
/// a schedule.
class Recurring {
  const Recurring({
    required this.id,
    required this.title,
    required this.type,
    required this.amount,
    this.categoryId,
    this.accountId,
    this.every = Every.month,
    required this.nextDue,
    this.payee = '',
    this.remindDays = 2,
    this.lastPaid,
    this.active = true,
    required this.createdAt,
  });

  final String id;
  final String title;

  /// [TxType.expense] or [TxType.income].
  final TxType type;
  final int amount;
  final String? categoryId;
  final String? accountId;
  final Every every;
  final DateTime nextDue;

  /// Words in a payment that mean "this one" (e.g. "airtel"). Empty: the title.
  final String payee;

  /// Remind this many days before it's due (0: on the day).
  final int remindDays;
  final DateTime? lastPaid;
  final bool active;
  final DateTime createdAt;

  String get matchWords => payee.trim().isNotEmpty ? payee : title;

  Recurring copyWith({DateTime? nextDue, DateTime? lastPaid, bool? active}) => Recurring(
        id: id,
        title: title,
        type: type,
        amount: amount,
        categoryId: categoryId,
        accountId: accountId,
        every: every,
        nextDue: nextDue ?? this.nextDue,
        payee: payee,
        remindDays: remindDays,
        lastPaid: lastPaid ?? this.lastPaid,
        active: active ?? this.active,
        createdAt: createdAt,
      );

  factory Recurring.fromRow(Row r) => Recurring(
        id: r['id'] as String,
        title: r['title'] as String,
        type: TxType.values.byName(r['type'] as String),
        amount: r['amount'] as int,
        categoryId: r['category_id'] as String?,
        accountId: r['account_id'] as String?,
        every: Every.byName(r['every'] as String?),
        nextDue: DateTime.fromMillisecondsSinceEpoch(r['next_due'] as int),
        payee: r['payee'] as String,
        remindDays: r['remind_days'] as int,
        lastPaid: _date(r['last_paid_at']),
        active: (r['active'] as int) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      );
}

/// A monthly limit for one category ('' = all spending).
class Budget {
  const Budget(this.categoryId, this.amount);
  final String categoryId;
  final int amount;
  bool get overall => categoryId.isEmpty;
}

DateTime? _date(Object? v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);

/// Policy details read from an insurer's or broker's email.
class MailPolicy {
  const MailPolicy({
    required this.id,
    required this.received,
    required this.insurer,
    required this.type,
    this.number = '',
    this.cover,
    this.premium,
    this.renewal,
    this.subject = '',
    this.body = '',
    this.state = 'new',
  });

  /// The email's key.
  final String id;
  final DateTime received;
  final String insurer;
  final PolicyType type;
  final String number;
  final int? cover;
  final int? premium;
  final DateTime? renewal;
  final String subject;
  final String body;
  final String state;

  /// Same policy in different emails: its number, or insurer and type.
  String get policyKey => number.isNotEmpty ? number : '${insurer.toLowerCase()}|${type.name}';

  factory MailPolicy.fromRow(Row r) => MailPolicy(
        id: r['id'] as String,
        received: DateTime.fromMillisecondsSinceEpoch(r['received_at'] as int),
        insurer: r['insurer'] as String,
        type: PolicyType.byName(r['type'] as String?),
        number: r['number'] as String,
        cover: r['cover'] as int?,
        premium: r['premium'] as int?,
        renewal: _date(r['renewal_at']),
        subject: r['subject'] as String,
        body: r['body'] as String,
        state: r['state'] as String,
      );
}
