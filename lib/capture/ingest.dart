/// Turns captured messages into transactions: finds the account, merges
/// duplicates, pairs self-transfers and corrects balances.
library;

import 'package:uuid/uuid.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../ai/sms_model.dart';
import 'parser.dart';
import 'deposit_booking.dart';

/// Notes the AI writes start with this, so Review can show them.
const aiNotePrefix = 'AI: ';
String aiNote(String text) => '$aiNotePrefix$text';


/// One message read from SMS or a notification.
class CapturedMessage {
  const CapturedMessage({
    required this.key,
    required this.source,
    required this.sender,
    required this.text,
    required this.time,
  });

  /// Unique per message, so it is never added twice.
  final String key;
  final TxSource source;

  /// SMS sender ID or the app's package name.
  final String sender;
  final String text;
  final DateTime time;
}

enum IngestOutcome { added, merged, paired, ignored, duplicate }

/// Same transaction seen twice (SMS + notification) lands within this.
const _sameTxnWindow = Duration(minutes: 15);

class Ingestor {
  Ingestor(this.repo, {this._now});

  /// Fixed in tests; the real clock otherwise.
  final DateTime? _now;

  final Repository repo;

  /// Older history comes in already reviewed: only the last 3 months go to
  /// Review (and to the on-device model).
  /// Review holds this month's transactions only; older ones are in the
  /// Transactions tab to change if needed.
  static bool inReviewMonth(DateTime t, DateTime now) =>
      !t.isBefore(DateTime(now.year, now.month)) && !t.isAfter(now.add(const Duration(days: 1)));
  bool _fresh(DateTime t) => inReviewMonth(t, _now ?? DateTime.now());
  final _uuid = const Uuid();

  /// Adds every message in one database transaction. Returns how many new
  /// transactions appeared.
  int ingestAll(Iterable<CapturedMessage> messages) {
    var added = 0;
    repo.batch(() {
      for (final m in messages) {
        final r = ingest(m);
        if (r == IngestOutcome.added) added++;
      }
    });
    return added;
  }

  IngestOutcome ingest(CapturedMessage m) {
    if (repo.hasSourceKey(m.key) || repo.hasSourceKey('${m.key}#0')) {
      // Already added (and maybe reviewed); still keep its balance figure.
      final st = parseStatement(m.text, sender: m.sender, received: m.time);
      if (st != null) {
        if (st.balance != null) {
          final a = _accountFor(st.last4, false, st.bank, create: false);
          if (a != null && !a.isCard) {
            repo.addSnapshot(a.id, m.time, SnapshotKind.balance, st.balance!, source: 'statement');
          }
        }
        return IngestOutcome.duplicate;
      }
      final p = parseMessage(m.text, sender: m.sender);
      final a = p == null ? null : _accountFor(p.last4, p.isCard, p.bank);
      if (a != null) _snapshot(p!, a, m);
      return IngestOutcome.duplicate;
    }

    final statement = parseStatement(m.text, sender: m.sender, received: m.time);
    if (statement != null) return _statement(statement, m);

    // "Your fixed deposit of INR 50000 with Utkarsh SFB is created": the FD
    // itself (its payment comes in the bank's own message).
    final booking = parseDepositBooking(m.text);
    if (booking != null) {
      final via = RegExp(r'stable ?money|stbmny', caseSensitive: false).hasMatch('${m.sender} ${m.text}')
          ? 'Stable Money'
          : '';
      recordBooking(repo, booking, m.time, via: via);
      return IngestOutcome.added;
    }

    final p = parseMessage(m.text, sender: m.sender);
    // An SMS with none of your account numbers, from a company that isn't
    // a bank (JioFiber "payment received", Stable Money "FD booked"): the
    // bank's own SMS for that payment is what counts.
    if (p != null && m.source == TxSource.sms && p.last4.isEmpty &&
        bankFromSender(m.sender).isEmpty) {
      return IngestOutcome.ignored;
    }
    if (p == null) {
      // "Your balance is ₹X": the truth as of this moment. Only later
      // transactions change it.
      final b = m.source == TxSource.sms ? parseBalanceReport(m.text, sender: m.sender) : null;
      if (b == null || !isBusinessSender(m.sender)) {
        // The rules can't read it, but it may still be money moving: the
        // on-device model gets a look.
        final fromBank = m.source == TxSource.notification || bankFromSender(m.sender).isNotEmpty;
        if (fromBank && worthModelReading(m.text)) {
          repo.queueForModel(m.key, m.source.name, m.sender, m.text, m.time);
        }
        return IngestOutcome.ignored;
      }
      final account = _accountFor(b.last4, false, b.bank, create: _fromBank(m));
      if (account == null) return IngestOutcome.ignored; // not your account
      repo.addSnapshot(account.id, m.time, SnapshotKind.balance, b.balance, source: 'sms');
      return IngestOutcome.merged;
    }

    final account = _accountFor(p.last4, p.isCard, p.bank, create: _fromBank(m));
    if (account == null) return IngestOutcome.ignored; // not your account
    // The statement already listed this payment (it arrived first): the
    // real message has the details, so it replaces the bare statement line.
    final line = _statementLineFor(p, m, account);
    if (line != null) repo.deleteTxn(line.id);
    final outcome = _place(p, m, account);
    if (outcome == IngestOutcome.added) repo.noteCapturedSender(m.key, m.sender);

    _snapshot(p, account, m);
    return outcome;
  }

  /// The bank reported the balance (or card limit) *after* this
  /// transaction, at this moment. It becomes the account's starting point;
  /// only later transactions change it.
  void _snapshot(ParsedTxn p, Account account, CapturedMessage m) {
    final source = m.source.name;
    if (p.balance != null && account.kind == AccountKind.bank) {
      repo.addSnapshot(account.id, m.time, SnapshotKind.balance, p.balance!, source: source);
    }
    if (p.available != null && account.kind == AccountKind.card) {
      repo.addSnapshot(account.id, m.time, SnapshotKind.available, p.available!, source: source);
    }
  }

  /// A mini statement: older transactions plus the balance right now.
  IngestOutcome _statement(ParsedStatement s, CapturedMessage m) {
    final account = _accountFor(s.last4, false, s.bank, create: _fromBank(m));
    if (account == null) return IngestOutcome.ignored;
    var added = 0;
    // Each transaction you already have can stand for one line only (two
    // ₹500 lines are two payments).
    final used = <String>{};
    for (final (i, line) in s.lines.indexed) {
      final sameDay = dayKey(line.date) == dayKey(m.time);
      // Lines carry only a date. Keep them before the statement itself.
      final at = sameDay
          ? m.time.subtract(Duration(minutes: s.lines.length - i))
          : line.date;
      final debit = line.direction == Direction.debit;
      final known = _alreadyHave(line.amount, debit, line.date, account, used);
      if (known != null) {
        used.add(known.id);
        // It came from a UPI app with no account number: now we know it.
        if (known.type != TxType.transfer && known.accountId != account.id &&
            _isGuess(known.accountId)) {
          repo.saveTxn(known.copyWith(accountId: account.id));
        }
        continue;
      }
      repo.saveTxn(Txn(
        id: _uuid.v4(),
        type: debit ? TxType.expense : TxType.income,
        amount: line.amount,
        accountId: account.id,
        categoryId: debit ? 'other_expense' : 'other_income',
        method: PayMethod.netbanking,
        title: debit ? 'Withdrawal (statement)' : 'Deposit (statement)',
        occurredAt: at,
        source: m.source,
        isNew: _fresh(m.time),
        raw: m.text,
        sourceKey: '${m.key}#$i',
      ));
      added++;
    }
    if (s.balance != null) {
      repo.addSnapshot(account.id, m.time, SnapshotKind.balance, s.balance!,
          source: 'statement');
    }
    return added > 0 ? IngestOutcome.added : IngestOutcome.merged;
  }

  static int dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

  IngestOutcome _place(ParsedTxn p, CapturedMessage m, Account account) {
    final debit = p.direction == Direction.debit;

    // 1. Already have it (the bank SMS and the GPay notification)?
    // Mini-statement lines give only the day (kept at noon): any time
    // that day can be the same payment.
    final near = [
      ...repo.transactionsNear(p.amount, m.time, _sameTxnWindow),
      ...repo
          .transactionsNear(p.amount, m.time, const Duration(hours: 24))
          .where((t) => _dayOnly(t) && dayKey(t.occurredAt) == dayKey(m.time)),
    ];
    for (final t in near) {
      if (_isSame(t, p, account, m)) {
        repo.saveTxn(t.copyWith(
          ref: p.ref.isEmpty ? null : p.ref,
          raw: m.text,
          title: t.title.isEmpty ? p.merchant : null,
          // A guessed account is replaced by the one the bank names.
          accountId: t.source == TxSource.notification &&
                  m.source == TxSource.sms &&
                  p.last4.isNotEmpty &&
                  t.type != TxType.transfer
              ? account.id
              : null,
        ));
        return IngestOutcome.merged;
      }
    }

    // 2. Money out of one of your accounts and into another = transfer.
    for (final t in near) {
      if (t.type == TxType.transfer || t.source == TxSource.manual) continue;
      final otherDebit = t.type == TxType.expense;
      if (otherDebit == debit || t.accountId == account.id) continue;
      final from = debit ? account.id : t.accountId;
      final to = debit ? t.accountId : account.id;
      final toAcc = repo.account(to);
      repo.saveTxn(t.copyWith(
        type: TxType.transfer,
        accountId: from,
        toAccountId: () => to,
        categoryId: () => null,
        title: toAcc?.kind == AccountKind.card ? 'Card bill payment' : 'Transfer',
        ref: p.ref.isEmpty ? null : p.ref,
        raw: m.text,
        isNew: _fresh(m.time),
      ));
      return IngestOutcome.paired;
    }

    // 2b. The card said "payment received" first; now the bank says where
    // it came from.
    if (debit && account.kind == AccountKind.bank) {
      for (final t in near) {
        if (t.type == TxType.transfer &&
            t.accountId == Repository.unsortedId &&
            t.toAccountId != null &&
            t.toAccountId != account.id) {
          repo.saveTxn(t.copyWith(accountId: account.id, isNew: _fresh(m.time)));
          return IngestOutcome.paired;
        }
      }
    }

    // 2c. The card says its bill was paid, and the bank's side hasn't come
    // (yet): a transfer into the card from a bank not known yet. Not income.
    if (!debit && p.isCardBillPayment && account.kind == AccountKind.card) {
      repo.saveTxn(Txn(
        id: _uuid.v4(),
        type: TxType.transfer,
        amount: p.amount,
        accountId: repo.unsortedAccount().id,
        toAccountId: account.id,
        method: p.method,
        title: 'Card bill payment',
        occurredAt: m.time,
        source: m.source,
        isNew: _fresh(m.time),
        ref: p.ref,
        raw: m.text,
        sourceKey: m.key,
      ));
      return IngestOutcome.added;
    }

    // 3. Paying a card bill from the bank, when the card is known.
    if (debit && p.isCardBillPayment && account.kind == AccountKind.bank) {
      final card = _cardMentioned(m.text);
      if (card != null) {
        repo.saveTxn(Txn(
          id: _uuid.v4(),
          type: TxType.transfer,
          amount: p.amount,
          accountId: account.id,
          toAccountId: card.id,
          method: p.method,
          title: 'Card bill payment',
          occurredAt: m.time,
          source: m.source,
          isNew: _fresh(m.time),
          ref: p.ref,
          raw: m.text,
          sourceKey: m.key,
        ));
        return IngestOutcome.added;
      }
    }

    // 4. A plain expense or income.
    final key = merchantKey(p.merchant);
    // Money to a payee you said pays into an investment (your PPF, an SIP)
    // moves into that investment.
    final into = debit ? repo.investRule(key) : null;
    if (into != null && into != account.id) {
      repo.saveTxn(Txn(
        id: _uuid.v4(),
        type: TxType.transfer,
        amount: p.amount,
        accountId: account.id,
        toAccountId: into,
        method: p.method,
        title: _title(p, 'investment', m.text),
        occurredAt: m.time,
        source: m.source,
        isNew: _fresh(m.time),
        ref: p.ref,
        raw: m.text,
        sourceKey: m.key,
      ));
      return IngestOutcome.added;
    }
    // The payment for an FD you have (booked through Stable Money, say).
    final fd = debit && account.kind == AccountKind.bank
        ? depositFunded(repo, amount: p.amount, at: m.time, text: m.text)
        : null;
    if (fd != null) {
      fundDeposit(
          repo,
          Txn(
            id: _uuid.v4(),
            type: TxType.expense,
            amount: p.amount,
            accountId: account.id,
            method: p.method,
            title: 'Fixed deposit',
            occurredAt: m.time,
            source: m.source,
            isNew: _fresh(m.time),
            ref: p.ref,
            raw: m.text,
            sourceKey: m.key,
          ),
          fd);
      return IngestOutcome.added;
    }
    final category = repo.learnedCategory(key) ??
        (p.titleHint.isNotEmpty && debit ? 'insurance' : null) ??
        (p.isCardBillPayment ? 'bills' : null) ??
        guessCategory(p.merchant, m.text, p.direction, isRefund: p.isRefund) ??
        (debit ? 'other_expense' : 'other_income');
    repo.saveTxn(Txn(
      id: _uuid.v4(),
      type: debit ? TxType.expense : TxType.income,
      amount: p.amount,
      accountId: account.id,
      categoryId: category,
      method: p.method,
      title: _title(p, category, m.text),
      occurredAt: m.time,
      source: m.source,
      isNew: _fresh(m.time),
      ref: p.ref,
      raw: m.text,
      sourceKey: m.key,
    ));
    return IngestOutcome.added;
  }

  /// A transaction you already have that a statement line (or a message
  /// about a statement line) stands for: same amount and direction, within
  /// two days (banks list the posting date), on this account or on one that
  /// was only a guess.
  Txn? _alreadyHave(int amount, bool debit, DateTime date, Account account, Set<String> used,
      {bool realOnly = false}) {
    final noon = DateTime(date.year, date.month, date.day, 12);
    Txn? best;
    for (final t in repo.transactionsNear(amount, noon, const Duration(days: 2, hours: 12))) {
      if (used.contains(t.id)) continue;
      if (realOnly && _isStatementLine(t)) continue;
      final ok = switch (t.type) {
        TxType.expense => debit && _sameOrGuess(t.accountId, account),
        TxType.income => !debit && _sameOrGuess(t.accountId, account),
        TxType.transfer => debit ? t.accountId == account.id : t.toAccountId == account.id,
      };
      if (!ok) continue;
      if (best == null ||
          (t.occurredAt.difference(noon)).abs() < (best.occurredAt.difference(noon)).abs()) {
        best = t;
      }
    }
    return best;
  }

  Txn? _statementLineFor(ParsedTxn p, CapturedMessage m, Account account) {
    if (account.kind != AccountKind.bank) return null;
    final debit = p.direction == Direction.debit;
    for (final t in repo.transactionsNear(p.amount, m.time, const Duration(days: 2, hours: 12))) {
      if (!_isStatementLine(t)) continue;
      if ((t.type == TxType.expense) != debit || t.type == TxType.transfer) continue;
      if (t.accountId != account.id && !_isGuess(account.id)) continue;
      return t;
    }
    return null;
  }

  /// One-time cleanup: statement lines added before the matching above
  /// could see them as payments you already had. Returns how many went.
  int removeStatementDuplicates() {
    var removed = 0;
    final used = <String>{};
    repo.batch(() {
      for (final t in repo.transactions()) {
        if (!_isStatementLine(t) || t.type == TxType.transfer) continue;
        final account = repo.account(t.accountId);
        if (account == null) continue;
        final real = _alreadyHave(t.amount, t.type == TxType.expense, t.occurredAt, account, used,
            realOnly: true);
        if (real == null) continue;
        used.add(real.id);
        repo.deleteTxn(t.id);
        removed++;
      }
    });
    return removed;
  }

  /// One-time: bank emails added before they were matched with the
  /// mini-statement line for the same day. Returns how many went.
  int removeEmailDayDuplicates() {
    var removed = 0;
    repo.batch(() {
      for (final t in repo.transactions()) {
        if (t.source != TxSource.email) continue;
        final twin = repo
            .transactionsNear(t.amount, t.occurredAt, const Duration(hours: 24))
            .where((s) =>
                s.id != t.id &&
                _dayOnly(s) &&
                dayKey(s.occurredAt) == dayKey(t.occurredAt) &&
                ((s.type == t.type && s.accountId == t.accountId && s.toAccountId == t.toAccountId) ||
                    // The email didn't say which account.
                    (t.accountId == Repository.unsortedId &&
                        (s.type == TxType.transfer || (s.type == TxType.income) == (t.type == TxType.income)))))
            .firstOrNull;
        if (twin == null) continue;
        repo.saveTxn(twin.copyWith(raw: twin.raw.isEmpty ? t.raw : null, ref: twin.ref.isEmpty && t.ref.isNotEmpty ? t.ref : null));
        repo.deleteTxn(t.id);
        removed++;
      }
    });
    return removed;
  }

  bool _sameOrGuess(String accountId, Account account) =>
      accountId == account.id || _isGuess(accountId);

  /// A bank account picked without an account number in the message.
  bool _isGuess(String accountId) {
    final a = repo.account(accountId);
    return a != null && a.kind == AccountKind.bank && a.last4.isEmpty;
  }

  static bool _isStatementLine(Txn t) => (t.sourceKey ?? '').contains('#');

  /// Known only by its day: a mini-statement line, or a line from a
  /// statement file you imported (both kept at noon).
  static bool _dayOnly(Txn t) =>
      _isStatementLine(t) ||
      ((t.sourceKey ?? '').startsWith('file:') && t.occurredAt.hour == 12 && t.occurredAt.minute == 0);

  /// "Two-wheeler insurance · ICICI Lombard", "Swiggy", "Food & Dining"…
  String _title(ParsedTxn p, String categoryId, String text) {
    final merchant = p.merchant;
    if (p.titleHint.isNotEmpty) {
      return merchant.isEmpty || merchant == p.titleHint
          ? p.titleHint
          : '${p.titleHint} · $merchant';
    }
    if (merchant.isNotEmpty) return merchant;
    if (p.isRefund) return 'Refund';
    if (RegExp(r'cash ?back', caseSensitive: false).hasMatch(text)) return 'Cashback';
    final cat = repo.categoryMap()[categoryId];
    if (cat != null && !categoryId.startsWith('other')) return cat.name;
    if (p.direction == Direction.credit) return 'Money received';
    return switch (p.method) {
      PayMethod.upi => 'UPI payment',
      PayMethod.card => 'Card payment',
      PayMethod.autodebit => 'Auto-debit',
      PayMethod.netbanking =>
        RegExp(r'\b(?:neft|imps|rtgs)\b', caseSensitive: false).hasMatch(text)
            ? 'Bank transfer'
            : 'Payment',
    };
  }

  /// Is [t] the same transaction as the one in this message?
  bool _isSame(Txn t, ParsedTxn p, Account account, CapturedMessage m) {
    if (p.ref.isNotEmpty && t.ref == p.ref) return true;
    final debit = p.direction == Direction.debit;
    final sameDirection = switch (t.type) {
      TxType.expense => debit,
      TxType.income => !debit,
      // An email that doesn't say which card ("Account not known") can be
      // either side of a transfer you already have.
      TxType.transfer => account.id == Repository.unsortedId ||
          (p.last4.isEmpty && m.source == TxSource.email) ||
          (debit ? t.accountId == account.id : t.toAccountId == account.id),
    };
    if (!sameDirection) return false;
    // Two sources (SMS + notification) about one payment.
    if (t.source != m.source && t.source != TxSource.manual) return true;
    // You typed it in yourself, then the bank SMS came: keep yours.
    if (t.source == TxSource.manual &&
        (t.accountId == account.id || t.toAccountId == account.id)) {
      return true;
    }
    return false;
  }

  /// Payments waiting under "Account not known" go to their account once
  /// it can be told (a bank learned its name, or you added the account).
  /// Returns how many moved.
  int resortUnknown() {
    var n = 0;
    repo.batch(() {
      for (final t in repo.transactions(accountId: Repository.unsortedId)) {
        if (t.type == TxType.transfer || t.raw.isEmpty) continue;
        final (_, sender) = repo.capturedWithSender().firstWhere((e) => e.$1.id == t.id,
            orElse: () => (t, ''));
        final p = parseMessage(t.raw.split('\n\n').first, sender: sender);
        if (p == null) continue;
        final a = _accountFor(p.last4, p.isCard, p.bank,
            avoid: Repository.unsortedId, create: false);
        if (a == null || a.id == Repository.unsortedId) continue;
        repo.saveTxn(t.copyWith(accountId: a.id));
        n++;
      }
    });
    return n;
  }

  /// A message the rules couldn't read, as the on-device model read it.
  /// What it adds goes to Review, marked as read by the AI.
  IngestOutcome ingestModelReading(CapturedMessage m, ModelReading r) {
    if (repo.hasSourceKey(m.key)) return IngestOutcome.duplicate;
    final amount = r.amount;
    if (amount == null || amount <= 0 || r.isDebit == null) return IngestOutcome.ignored;
    // The amount must really be in the message.
    final plain = m.text.replaceAll(',', '');
    final inText = RegExp(r'\d+(?:\.\d{1,2})?').allMatches(plain).any(
        (x) => ((double.tryParse(x.group(0)!) ?? -1) * 100).round() == amount);
    if (!inText) return IngestOutcome.ignored;

    // Which of your accounts: the rules' reading, never the model's. The
    // model takes debit card and reference numbers for account numbers.
    final last4 = ownAccountNumber(m.text, debit: r.isDebit);
    final isCard = r.channel == 'card' &&
        RegExp(r'credit card|\bcc\b', caseSensitive: false).hasMatch(m.text);
    final p = ParsedTxn(
      direction: r.isDebit! ? Direction.debit : Direction.credit,
      amount: amount,
      method: switch (r.channel) {
        'upi' => PayMethod.upi,
        'card' => PayMethod.card,
        'emi' || 'nach' || 'autopay' || 'auto_debit' => PayMethod.autodebit,
        _ => PayMethod.netbanking,
      },
      last4: last4,
      isCard: isCard,
      bank: m.source == TxSource.sms ? bankFromSender(m.sender) : '',
      merchant: cleanMerchantName(r.merchant),
      ref: r.ref,
    );
    if (m.source == TxSource.sms && p.last4.isEmpty && bankFromSender(m.sender).isEmpty) {
      return IngestOutcome.ignored;
    }
    final account = _accountFor(p.last4, p.isCard, p.bank, create: _fromBank(m));
    if (account == null) return IngestOutcome.ignored;
    final outcome = _place(p, m, account);
    if (outcome == IngestOutcome.added) {
      repo.noteCapturedSender(m.key, m.sender);
      final t = repo.txnBySourceKey(m.key);
      if (t != null) {
        // Old history arrives reviewed, as the rules' own finds do.
        repo.saveTxn(t.copyWith(
            isNew: _fresh(m.time), note: aiNote('Found by the on-device AI. Check it.')));
      }
    }
    return outcome;
  }

  /// One-time: undo the first fallback run, which took card and reference
  /// numbers from the model and made accounts of them. Its finds are read
  /// again with the fix; mini-statement lines lose the model's wrong doubts.
  /// Returns accounts removed.
  int undoFirstFallback() {
    var gone = 0;
    repo.batch(() {
      for (final t in repo.transactions()) {
        final ai = t.note.split('\n').where((l) => l.startsWith(aiNotePrefix)).toList();
        if (ai.isEmpty) continue;
        if (ai.any((l) => l.contains('Found by the on-device AI'))) {
          repo.deleteTxn(t.id);
        } else if ((t.sourceKey ?? '').contains('#')) {
          final mine = t.note.split('\n').where((l) => !l.startsWith(aiNotePrefix)).join('\n');
          repo.saveTxn(t.copyWith(note: mine.trim(), isNew: false));
        }
      }
      repo.resetModelInboxFinds();
      gone = repo.removeEmptyAutoAccounts();
    });
    return gone;
  }

  /// One-time: AI finds older than the review window leave Review.
  int settleOldAiFinds() {
    var n = 0;
    repo.batch(() {
      for (final t in repo.transactions()) {
        if (t.isNew && !_fresh(t.occurredAt) && t.note.contains('${aiNotePrefix}Found by')) {
          repo.saveTxn(t.copyWith(isNew: false));
          n++;
        }
      }
    });
    return n;
  }

  bool _fromBank(CapturedMessage m) =>
      (m.source == TxSource.sms || m.source == TxSource.email) && bankFromSender(m.sender).isNotEmpty;

  /// One-time after the rules got stricter: captured SMS transactions that
  /// today's rules don't read as money moving ("will be credited", a
  /// mandate paused) go, and junk titles ("Block", "Rs30") are fixed.
  /// Returns (removed, retitled).
  (int, int) recheckExisting() {
    var removed = 0, retitled = 0;
    final junk = RegExp(r'^(?:rs\.?|inr|₹)\s*\d|^(?:to )?block\b|^\d{5,}|\bto block\b',
        caseSensitive: false);
    repo.batch(() {
      for (final (t, sender) in repo.capturedWithSender()) {
        if (t.source != TxSource.sms) continue;
        final text = t.raw.split('\n\n').first;
        final p = parseMessage(text, sender: sender);
        if (p == null) {
          if (parseStatement(text, sender: sender, received: t.occurredAt) != null) continue;
          repo.deleteTxn(t.id);
          removed++;
        } else if (junk.hasMatch(t.title)) {
          repo.saveTxn(t.copyWith(title: p.merchant.isNotEmpty ? p.merchant : t.method.label));
          retitled++;
        } else {
          // Wrong categories from earlier rules: a card's brand read as
          // investing, cashback as a refund, an income category on money
          // going out (or the other way round).
          final cats = repo.categoryMap();
          final kindWrong = t.categoryId != null &&
              cats[t.categoryId] != null &&
              (cats[t.categoryId]!.kind == TxType.expense) != (t.type == TxType.expense);
          final brandWrong = t.categoryId == 'investment' && looksLikeCardSpend(text);
          final cashbackWrong = t.categoryId == 'refund' &&
              RegExp(r'cash ?back', caseSensitive: false).hasMatch(text);
          if (t.type != TxType.transfer && (kindWrong || brandWrong || cashbackWrong)) {
            final cat = guessCategory(brandWrong ? '' : p.merchant, text, p.direction,
                    isRefund: p.isRefund) ??
                (p.direction == Direction.debit ? 'other_expense' : 'other_income');
            final title = brandWrong || t.title == 'Investments' ? _title(p, cat, text) : t.title;
            repo.saveTxn(t.copyWith(categoryId: () => cat, title: title));
            retitled++;
          }
        }
      }
    });
    return (removed, retitled);
  }

  /// One-time: accounts made from a bank's name alone (no number) go.
  /// Their transactions move to the right account, or to "Account not
  /// known". Ones you confirmed as yours stay. Returns how many went.
  int removeNumberlessAccounts() {
    var n = 0;
    repo.batch(() {
      for (final a in repo.accountsToCheck()) {
        if (a.last4.isNotEmpty) continue;
        for (final t in repo.transactions(accountId: a.id)) {
          if (t.type == TxType.transfer) {
            repo.saveTxn(t.accountId == a.id
                ? t.copyWith(accountId: repo.unsortedAccount().id)
                : t.copyWith(toAccountId: () => repo.unsortedAccount().id));
            continue;
          }
          final p = t.raw.isEmpty ? null : parseMessage(t.raw.split('\n\n').last);
          final target = p == null
              ? repo.unsortedAccount()
              : _accountFor(p.last4, p.isCard, p.bank, avoid: a.id) ?? repo.unsortedAccount();
          repo.saveTxn(t.copyWith(accountId: target.id == a.id ? repo.unsortedAccount().id : target.id));
        }
        repo.deleteAccountAndSnapshots(a.id);
        n++;
      }
    });
    return n;
  }

  /// One-time fix for the old rule that took the *first* account number in
  /// a message as yours ("to A/c XX5678" made an account for the person you
  /// paid). Re-reads every captured message, moves it to your account, and
  /// deletes accounts that end up empty. Returns (moved, accounts removed).
  (int, int) reassignAccounts() {
    var moved = 0;
    repo.batch(() {
      for (final (t, sender) in repo.capturedWithSender()) {
        final p = parseMessage(t.raw, sender: sender);
        if (p == null) continue;
        final current = repo.account(t.accountId);
        final same = current != null &&
            current.last4.isNotEmpty &&
            p.last4.isNotEmpty &&
            (current.last4.endsWith(p.last4) || p.last4.endsWith(current.last4));
        if (same) continue;
        // No number of yours in it and it's already on a bank account: leave it.
        if (p.last4.isEmpty && current != null && current.last4.isEmpty) continue;
        final target = _accountFor(p.last4, p.isCard, p.bank, avoid: t.accountId);
        if (target == null || target.id == t.accountId) continue;
        repo.saveTxn(t.copyWith(accountId: target.id));
        moved++;
      }
    });
    return (moved, repo.removeEmptyAutoAccounts());
  }

  /// "Not mine" for [accountId]. Only messages that name its number go
  /// (they're about someone else's account). Messages that were only
  /// guessed onto it move to where they belong. Returns (removed, moved),
  /// or null when it has transactions you added yourself.
  (int, int)? notMine(String accountId) {
    final a = repo.account(accountId);
    if (a == null) return (0, 0);
    final txns = repo.transactions(accountId: accountId);
    if (txns.any((t) => t.source == TxSource.manual)) return null;
    var removed = 0, moved = 0;
    final ok = repo.batch(() {
      for (final t in txns) {
        final p = t.raw.isEmpty ? null : parseMessage(t.raw.split('\n\n').last);
        final names = p != null &&
            a.last4.isNotEmpty &&
            p.last4.isNotEmpty &&
            (a.last4.endsWith(p.last4) || p.last4.endsWith(a.last4));
        final target = p == null || names || t.type == TxType.transfer
            ? null
            : _accountFor(p.last4, p.isCard, p.bank, avoid: accountId);
        if (target == null || target.id == accountId) {
          repo.rejectCapture(t);
          removed++;
        } else {
          repo.saveTxn(t.copyWith(accountId: target.id));
          moved++;
        }
      }
      return repo.rejectAccount(accountId);
    });
    return ok ? (removed, moved) : null;
  }

  /// The account a message is about; null when you said that number isn't
  /// yours. Archived accounts still match, so archiving never makes an
  /// account come back as a new one.
  Account? _accountFor(String last4, bool isCard, String bank, {String? avoid, bool create = true}) {
    final rule = repo.numberRule(last4);
    if (rule != null) {
      if (rule.notMine) return null;
      final a = repo.account(rule.accountId!);
      if (a != null) return a;
    }
    final all = repo.accounts(includeArchived: true);
    if (last4.isNotEmpty) {
      final matches = all.where((a) => a.last4.isNotEmpty &&
          (a.last4.endsWith(last4) || last4.endsWith(a.last4)));
      final byKind = matches.where((a) => (a.kind == AccountKind.card) == isCard);
      final found = byKind.isNotEmpty ? byKind.first : (matches.isNotEmpty ? matches.first : null);
      if (found != null) {
        repo.learnInstitution(found.id, bank);
        return found;
      }
      // Only your bank's own SMS can introduce a new account: a broker or
      // shop quoting an account number can't.
      if (create) return _create(isCard ? AccountKind.card : AccountKind.bank, bank, last4);
    }
    // No number in the message (typical for UPI app notifications). Never
    // make an account from a bank's name alone ("Yes Bank" appears in
    // PhonePe messages). Real accounts only: yours, or ones with a number.
    final auto = repo.autoAccountIds();
    final banks = all
        .where((a) =>
            a.kind == AccountKind.bank &&
            !a.archived &&
            a.id != avoid &&
            (a.last4.isNotEmpty || !auto.contains(a.id)))
        .toList();
    if (bank.isNotEmpty) {
      final named = banks.where((a) => a.institution.toLowerCase() == bank.toLowerCase()).toList();
      if (named.length == 1) return named.single;
    }
    // Only one bank account: it must be that one. Otherwise don't guess:
    // it waits under "Account not known" (not counted in any balance).
    if (banks.length == 1) return banks.single;
    return repo.unsortedAccount();
  }

  Account? _cardMentioned(String text) {
    final cards = repo.accounts(kind: AccountKind.card);
    if (cards.isEmpty) return null;
    final lower = text.toLowerCase();
    for (final c in cards) {
      if (c.last4.isNotEmpty && text.contains(c.last4)) return c;
    }
    for (final c in cards) {
      final inst = c.institution.toLowerCase().split(' ').first;
      if (inst.isNotEmpty && lower.contains(inst)) return c;
    }
    return cards.length == 1 ? cards.first : null;
  }

  Account _create(AccountKind kind, String bank, String last4) {
    final base = switch ((kind, bank.isEmpty)) {
      (AccountKind.card, false) => '$bank card',
      (AccountKind.card, true) => 'Credit card',
      (AccountKind.bank, false) => bank,
      (AccountKind.bank, true) => 'Bank account',
    };
    final a = Account(
      id: _uuid.v4(),
      kind: kind,
      name: last4.isEmpty ? base : '$base ••$last4',
      institution: bank,
      last4: last4,
      openingBalance: 0,
      creditLimit: 0,
      archived: false,
      createdAt: DateTime.now(),
    );
    repo.saveAccount(a);
    repo.markAutoCreated(a.id);
    return a;
  }
}
