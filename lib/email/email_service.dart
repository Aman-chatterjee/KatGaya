import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../capture/ingest.dart';
import '../data/models.dart';
import '../data/plans.dart';
import '../data/repository.dart';
import 'gmail_reader.dart';
import 'mail_reading.dart';
import 'senders.dart';
import '../capture/deposit_booking.dart';

/// What one email check did.
class MailResult {
  const MailResult({this.read = 0, this.added = 0, this.orders = 0, this.policies = 0, this.error, this.log = const []});

  /// Per email: [date ms, sender, subject, what was done].
  final List<List<Object>> log;
  final int read;
  final int added;
  final int orders;
  final int policies;

  /// 'login', 'offline' or 'error'; null when it worked.
  final String? error;

  MailResult operator +(MailResult o) => MailResult(
        read: read + o.read,
        added: added + o.added,
        orders: orders + o.orders,
        policies: policies + o.policies,
        error: error ?? o.error,
        log: [...log, ...o.log],
      );
}

/// One Gmail account KatGaya reads, and where its reading got to.
class MailAccount {
  const MailAccount({
    required this.address,
    this.on = true,
    this.prefix = 'mail:',
    this.uid = 0,
    this.validity = 0,
    this.checked = 0,
    this.state = '',
    this.counts = '',
  });

  final String address;
  final bool on;

  /// Starts the keys of the payments it adds, so each account's emails are
  /// told apart ("mail:" for the first one, kept from before).
  final String prefix;
  final int uid;
  final int validity;
  final int checked;

  /// '', 'ok', 'login', 'offline' or 'error'.
  final String state;

  /// "read|added|orders|policies" of the last check.
  final String counts;

  MailAccount copyWith({bool? on, int? uid, int? validity, int? checked, String? state, String? counts}) =>
      MailAccount(
        address: address,
        on: on ?? this.on,
        prefix: prefix,
        uid: uid ?? this.uid,
        validity: validity ?? this.validity,
        checked: checked ?? this.checked,
        state: state ?? this.state,
        counts: counts ?? this.counts,
      );

  Map<String, Object> toJson() => {
        'address': address, 'on': on, 'prefix': prefix, 'uid': uid, 'validity': validity,
        'checked': checked, 'state': state, 'counts': counts,
      };

  factory MailAccount.fromJson(Map<String, dynamic> j) => MailAccount(
        address: j['address'] as String,
        on: j['on'] as bool? ?? true,
        prefix: j['prefix'] as String? ?? 'mail:',
        uid: j['uid'] as int? ?? 0,
        validity: j['validity'] as int? ?? 0,
        checked: j['checked'] as int? ?? 0,
        state: j['state'] as String? ?? '',
        counts: j['counts'] as String? ?? '',
      );
}

/// Gmail, read-only, only while the app is open and unlocked.
class EmailService {
  EmailService._();
  static final instance = EmailService._();
  static const _secret = MethodChannel('katgaya/mailsecret');

  /// Not more often than this, unless you ask (Check now).
  static const minGap = Duration(minutes: 15);

  bool _busy = false;
  bool get busy => _busy;

  /// Your Gmail accounts, the oldest first. The one account from before
  /// becomes the first.
  static List<MailAccount> accounts(Repository repo) {
    final saved = repo.meta('mail_accounts') ?? '';
    if (saved.isNotEmpty) {
      try {
        return [for (final j in jsonDecode(saved) as List) MailAccount.fromJson(j as Map<String, dynamic>)];
      } on FormatException {
        return const [];
      }
    }
    final old = repo.meta('mail_address') ?? '';
    if (old.isEmpty) return const [];
    return [
      MailAccount(
        address: old,
        on: repo.meta('mail_on') == '1',
        uid: int.tryParse(repo.meta('mail_uid') ?? '') ?? 0,
        validity: int.tryParse(repo.meta('mail_validity') ?? '') ?? 0,
        checked: int.tryParse(repo.meta('mail_checked') ?? '') ?? 0,
        state: repo.meta('mail_state') ?? '',
        counts: repo.meta('mail_counts') ?? '',
      ),
    ];
  }

  static void saveAccounts(Repository repo, List<MailAccount> list) =>
      repo.setMeta('mail_accounts', jsonEncode([for (final a in list) a.toJson()]), notify: true);

  static void _update(Repository repo, String address, MailAccount Function(MailAccount) f) => saveAccounts(
      repo, [for (final a in accounts(repo)) a.address == address ? f(a) : a]);

  static bool anyOn(Repository repo) => accounts(repo).any((a) => a.on);

  static void setOn(Repository repo, String address, bool on) => _update(repo, address, (a) => a.copyWith(on: on));

  static List<String> extraSenders(Repository repo) =>
      (repo.meta('mail_extra') ?? '').split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  /// The first account's password was kept under one name before.
  Future<void> _adoptOldPassword(Repository repo) async {
    final list = accounts(repo);
    if (list.isEmpty || repo.meta('mail_secret_named') == '1') return;
    await _secret.invokeMethod('adopt', {'name': list.first.address});
    repo.setMeta('mail_secret_named', '1');
  }

  Future<bool> hasPassword(String address) async {
    try {
      return await _secret.invokeMethod<bool>('has', {'name': address}) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Adds (or reconnects) [address] with its app password.
  Future<void> addAccount(Repository repo, String address, String password) async {
    await _adoptOldPassword(repo);
    final a = address.trim().toLowerCase();
    await _secret.invokeMethod('save', {'name': a, 'value': password.replaceAll(' ', '')});
    final list = accounts(repo);
    if (list.any((x) => x.address == a)) {
      saveAccounts(repo, [for (final x in list) x.address == a ? x.copyWith(on: true, state: '') : x]);
    } else {
      // A short tag from the address keeps its payments' keys apart.
      final tag = a.codeUnits.fold<int>(7, (h, c) => (h * 31 + c) & 0x7fffffff).toRadixString(36);
      saveAccounts(repo, [...list, MailAccount(address: a, prefix: list.isEmpty ? 'mail:' : 'mail:$tag:')]);
    }
  }

  /// Stops reading [address] and deletes its app password from the phone.
  Future<void> removeAccount(Repository repo, String address) async {
    await _adoptOldPassword(repo);
    await _secret.invokeMethod('delete', {'name': address});
    saveAccounts(repo, [for (final a in accounts(repo)) if (a.address != address) a]);
  }

  /// Checks every account that's on, if mail wasn't checked in the last
  /// [minGap]; [force] checks now. Returns null when nothing was done.
  Future<MailResult?> check(Repository repo, {bool force = false, String? only}) async {
    if (_busy || !anyOn(repo)) {
      if (force) debugPrint('KG: mail check skipped (busy=$_busy, on=${anyOn(repo)})');
      return null;
    }
    final last = int.tryParse(repo.meta('mail_checked') ?? '') ?? 0;
    final now = DateTime.now();
    if (!force && now.millisecondsSinceEpoch - last < minGap.inMilliseconds) return null;
    _busy = true;
    debugPrint('KG: mail check started${force ? ' (asked)' : ''}');
    try {
      await _adoptOldPassword(repo);
      // Saved now so accounts() keeps working once the old keys go.
      if ((repo.meta('mail_accounts') ?? '').isEmpty) saveAccounts(repo, accounts(repo));
      // Once: the policy emails found before were read too loosely
      // (greetings, sign-in codes, tips). Drop the ones you haven't acted on
      // and read every account again; nothing is added twice.
      if (repo.meta('mail_policies_v2') != '1') {
        repo.dropNewMailPolicies();
        saveAccounts(repo, [for (final a in accounts(repo)) a.copyWith(uid: 0)]);
        repo.setMeta('mail_log', '');
        repo.setMeta('mail_policies_v2', '1');
      }
      var total = const MailResult();
      for (final a in accounts(repo)) {
        if (!a.on || (only != null && a.address != only)) continue;
        total = total + await _checkOne(repo, a, now);
      }
      repo.setMeta('mail_checked', '${now.millisecondsSinceEpoch}');
      repo.setMeta('mail_log', mergeMailLog(repo.meta('mail_log'), total.log), notify: true);
      debugPrint('KG: mail read ${total.read}, added ${total.added}, orders ${total.orders}, '
          'policies ${total.policies}${total.error == null ? '' : ', error ${total.error}'}');
      return total;
    } finally {
      _busy = false;
    }
  }

  Future<MailResult> _checkOne(Repository repo, MailAccount a, DateTime now) async {
    MailResult result;
    try {
      final password = await _secret.invokeMethod<String>('load', {'name': a.address});
      if (password == null || password.isEmpty) throw const MailLoginError();
      final extra = extraSenders(repo);
      // First time: 3 months of payments and orders, 13 of insurance (a
      // yearly policy's last renewal). Later: only mail since then.
      final payments = gmailQuery([SenderKind.bank, SenderKind.shop], now.subtract(const Duration(days: 92)), extra: extra)
          .replaceFirst(' -category:promotions', '');
      final insurance = gmailQuery([SenderKind.insurance], now.subtract(const Duration(days: 400)))
          .replaceFirst(' -category:promotions', '');
      final batch = await readGmail(MailQuery(
        address: a.address,
        password: password,
        // Insurers' renewal mail often lands in Promotions; their sales mail
        // is told apart when it's read.
        query: '{($payments -category:promotions) ($insurance)}',
        afterUid: a.uid,
        uidValidity: a.validity,
      ));
      result = applyMail(repo, batch.items, keyPrefix: '${a.prefix}${batch.uidValidity}', extra: extra);
      _update(repo, a.address, (x) => x.copyWith(
          uid: batch.lastUid, validity: batch.uidValidity, checked: now.millisecondsSinceEpoch, state: 'ok',
          counts: '${result.read}|${result.added}|${result.orders}|${result.policies}'));
      return result;
    } on MailLoginError {
      result = const MailResult(error: 'login');
    } catch (e) {
      final offline = e.toString().contains('SocketException') || e.toString().contains('Failed host lookup');
      // Never the message itself: it may carry mail content.
      debugPrint('KG: mail check failed (${e.runtimeType})');
      result = MailResult(error: offline ? 'offline' : 'error');
    }
    _update(repo, a.address, (x) => x.copyWith(checked: now.millisecondsSinceEpoch, state: result.error));
    return result;
  }
}

/// The saved list of emails read, with [rows] (oldest first) put on top;
/// the newest 150 kept. A missing or broken list starts afresh.
String mergeMailLog(String? saved, List<List<Object>> rows) {
  var old = const <dynamic>[];
  try {
    if (saved != null && saved.isNotEmpty) old = jsonDecode(saved) as List;
  } on FormatException {
    old = const [];
  }
  return jsonEncode([...rows.reversed, ...old].take(150).toList());
}

/// Uses what the emails say: bank mail becomes transactions (merged with
/// the same payment's SMS), order mail tells what a payment bought, and
/// insurance mail fills in policies.
MailResult applyMail(Repository repo, List<MailItem> items,
    {required String keyPrefix, List<String> extra = const [], DateTime? now}) {
  final messages = <CapturedMessage>[];
  final log = <List<Object>>[];
  var orders = 0, policies = 0, read = 0;
  repo.batch(() {
    for (final m in items) {
      final s = senderFor(m.from, extra: extra);
      if (s == null) continue;
      read++;
      final key = '$keyPrefix:${m.uid}';
      var did = 'nothing to use';
      // "Congratulations on booking your Fixed Deposit": the FD itself.
      final bookingText = '${m.subject}. ${m.text}';
      if ((s.kind == SenderKind.bank || s.kind == SenderKind.invest) && parseDepositBooking(bookingText) != null) {
        messages.add(CapturedMessage(
            key: key, source: TxSource.email, sender: 'EM-${s.bankKey.isEmpty ? 'INVEST' : s.bankKey}',
            text: bookingText, time: m.date));
        log.add([m.date.millisecondsSinceEpoch, m.from, m.subject, 'deposit booked']);
        continue;
      }
      switch (s.kind) {
        case SenderKind.bank:
          final text = bankMailText(m);
          if (text != null) {
            messages.add(CapturedMessage(
                key: key, source: TxSource.email, sender: 'EM-${s.bankKey.isEmpty ? 'BANK' : s.bankKey}',
                text: text, time: m.date));
            did = 'payment';
          }
        case SenderKind.shop:
          final o = readOrder(m, s);
          if (o == null) {
            did = 'not an order';
          } else if (_applyOrder(repo, o)) {
            orders++;
            did = 'order: ${o.items}';
          } else {
            did = 'order, no matching payment (${o.total == null ? 'no total' : 'total ${o.total! ~/ 100}'})';
          }
        case SenderKind.insurance:
          final p = readPolicy(m, s);
          if (p != null && _applyPolicy(repo, p, m, key)) {
            policies++;
            did = 'policy';
          } else {
            did = 'no policy details';
          }
        case SenderKind.invest:
          did = 'investments (later)';
      }
      // A bank email that wasn't read as a payment: the start of it, kept on
      // this phone only, so the reader can be taught its wording.
      if ((s.kind == SenderKind.bank && did == 'nothing to use' && _looksLikeAlert(m)) ||
          RegExp(r'fixed deposit|recurring deposit', caseSensitive: false).hasMatch(m.subject)) {
        did = 'not read: ${m.text.length > 300 ? m.text.substring(0, 300) : m.text}';
      }
      log.add([m.date.millisecondsSinceEpoch, m.from, m.subject, did]);
    }
  });
  final added = messages.isEmpty ? 0 : Ingestor(repo, now: now).ingestAll(messages);
  return MailResult(read: read, added: added, orders: orders, policies: policies, log: log);
}

bool _looksLikeAlert(MailItem m) =>
    RegExp(r'transaction|txn|debit|credit|alert|spent|purchase', caseSensitive: false).hasMatch(m.subject);

/// Puts "Bought: …" on the payment of that amount around that day.
bool _applyOrder(Repository repo, OrderInfo o) {
  if (o.total == null || o.items.isEmpty) return false;
  final near = repo.transactions(
      from: o.date.subtract(const Duration(days: 2)), to: o.date.add(const Duration(days: 3)));
  final t = near
      .where((t) => t.type == TxType.expense && (t.amount - o.total!).abs() <= 100 && !t.note.contains('Bought:'))
      .firstOrNull;
  if (t == null) return false;
  final line = 'Bought: ${o.items} (${o.shop})';
  repo.saveTxn(t.copyWith(note: t.note.trim().isEmpty ? line : '${t.note.trim()}\n$line'));
  return true;
}

/// A policy whose number is in the email is brought up to date; anything
/// else waits on the Insurance screen for you to say which policy it is.
bool _applyPolicy(Repository repo, PolicyInfo p, MailItem m, String key) {
  if (p.number.isNotEmpty) {
    String digits(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final mine = repo.policies(includeArchived: true).where((x) => digits(x.number) == digits(p.number)).firstOrNull;
    if (mine != null) {
      updatePolicyFrom(repo, mine, p.renewal, p.premium, p.cover);
      return true;
    }
  }
  repo.saveMailPolicy(MailPolicy(
    id: key,
    received: m.date,
    insurer: p.insurer,
    type: p.type,
    number: p.number,
    cover: p.cover,
    premium: p.premium,
    renewal: p.renewal,
    subject: m.subject,
    body: m.text.length > 4000 ? m.text.substring(0, 4000) : m.text,
  ));
  return true;
}

/// Takes the newer renewal date, and the premium and cover an email gives.
void updatePolicyFrom(Repository repo, Policy p, DateTime? renewal, int? premium, int? cover, {String? number}) {
  final newer = renewal != null && (p.renewal == null || renewal.isAfter(p.renewal!));
  repo.savePolicy(Policy(
    id: p.id,
    type: p.type,
    insurer: p.insurer,
    number: (number != null && p.number.isEmpty) ? number : p.number,
    covers: p.covers,
    sumInsured: cover ?? p.sumInsured,
    baseCover: p.baseCover,
    premium: premium ?? p.premium,
    every: p.every,
    renewal: newer ? renewal : p.renewal,
    appPackage: p.appPackage,
    payee: p.payee,
    lastPaid: p.lastPaid,
    archived: p.archived,
    createdAt: p.createdAt,
  ));
}
