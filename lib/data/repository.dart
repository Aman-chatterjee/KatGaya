import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:sqlite3/sqlite3.dart';

import '../invest/investment.dart';
import 'default_categories.dart';
import 'models.dart';
import 'plans.dart';

class WrongKeyException implements Exception {
  @override
  String toString() => 'The database could not be decrypted with this key.';
}

/// All reads and writes to KatGaya's encrypted SQLite database.
///
/// Calls are synchronous (sqlite3 over FFI); the data set of one person is
/// small enough for that. Listeners are told after every write.
class Repository extends ChangeNotifier {
  Repository(this._db) {
    _db.execute('PRAGMA foreign_keys = ON;');
    _migrate();
  }

  /// Opens (or creates) the encrypted database at [path].
  ///
  /// [hexKey] is the 256-bit key from the key vault, as 64 hex characters.
  static Repository openEncrypted(String path, String hexKey) {
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hexKey)) {
      throw ArgumentError('Bad database key');
    }
    // Make sure the encrypting build of SQLite is loaded, not a plain one
    // (a plain build ignores the key pragma and would store data in clear).
    final probe = sqlite3.openInMemory();
    try {
      probe.select('SELECT sqlite3mc_version()');
    } on SqliteException {
      throw StateError('Encrypted SQLite is not available; refusing to open.');
    } finally {
      probe.close();
    }

    final db = sqlite3.open(path);
    // The key must be set before anything else touches the file.
    final keyed = db.select("PRAGMA hexkey = '$hexKey';");
    if (keyed.isEmpty || keyed.first.values.first != 'ok') {
      db.close();
      throw StateError('Could not set the database key.');
    }
    try {
      // Reading the schema fails when the key is wrong.
      db.select('SELECT count(*) FROM sqlite_master');
    } on SqliteException {
      db.close();
      throw WrongKeyException();
    }
    return Repository(db);
  }

  /// Deletes the database file and its journals (used when setting up anew).
  static void deleteFiles(String path) {
    for (final p in [path, '$path-wal', '$path-shm', '$path-journal']) {
      final f = File(p);
      if (f.existsSync()) f.deleteSync();
    }
  }

  final Database _db;
  bool _closed = false;

  @override
  void dispose() {
    close();
    super.dispose();
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _db.close();
  }

  // ---- Schema -----------------------------------------------------------

  void _migrate() {
    _migrateV1();
    _migrateV2();
    _migrateV3();
    _migrateV4();
    _migrateV5();
    _migrateV6();
    _migrateV7();
    _migrateV8();
    _migrateV9();
    _migrateV10();
    _migrateV11();
    _migrateV12();
    _migrateV13();
    _migrateV14();
    _migrateV15();
    _migrateV16();
    _migrateV17();
    _migrateV18();
    _migrateV19();
    _migrateV20();
  }

  /// v20: documents read into an investment (EPF passbooks, a broker's
  /// holdings), kept as read so they can be shown and worked out again.
  void _migrateV20() {
    if (_db.userVersion >= 20) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE IF NOT EXISTS statements (
        account_id TEXT NOT NULL REFERENCES accounts (id) ON DELETE CASCADE,
        kind TEXT NOT NULL,
        period INTEGER NOT NULL,
        data TEXT NOT NULL,
        PRIMARY KEY (account_id, kind, period)
      )''');
    _db.userVersion = 20;
    _db.execute('COMMIT');
  }

  /// Saves one document read into [accountId] ([kind] 'epf' with [period]
  /// the financial year; 'holdings' with period 0), replacing the same one.
  void saveStatement(String accountId, String kind, int period, String data) {
    _db.execute(
        'INSERT INTO statements (account_id, kind, period, data) VALUES (?, ?, ?, ?) '
        'ON CONFLICT (account_id, kind, period) DO UPDATE SET data = excluded.data',
        [accountId, kind, period, data]);
    _changed();
  }

  /// The documents of [kind] read into [accountId], oldest period first.
  List<String> statements(String accountId, String kind) => [
        for (final r in _db.select(
            'SELECT data FROM statements WHERE account_id = ? AND kind = ? ORDER BY period', [accountId, kind]))
          r['data'] as String,
      ];

  /// Accounts that have documents of [kind].
  Set<String> accountsWithStatements(String kind) => {
        for (final r in _db.select('SELECT DISTINCT account_id FROM statements WHERE kind = ?', [kind]))
          r['account_id'] as String,
      };

  /// v17 and v18 made a Cash account (later taken out: what happens to
  /// cash after it's withdrawn can't be known). Nothing to do now.
  void _migrateV17() {
    if (_db.userVersion < 17) _db.userVersion = 17;
  }

  void _migrateV18() {
    if (_db.userVersion < 18) _db.userVersion = 18;
  }

  /// v19: takes the Cash account out again. Money moved into it (ATM
  /// withdrawals) is spending again, as before; anything paid from it waits
  /// under "Account not known" for you to pick the account.
  void _migrateV19() {
    if (_db.userVersion >= 19) return;
    const cash = 'cash';
    _db.execute('PRAGMA foreign_keys = OFF');
    _db.execute('BEGIN');
    try {
      final used = _db.select('SELECT 1 FROM accounts WHERE id = ?', [cash]).isNotEmpty;
      if (used) {
        _db.execute('''
          UPDATE transactions SET type = 'expense', category_id = 'other_expense', to_account_id = NULL,
                 method = CASE method WHEN 'cash' THEN 'card' ELSE method END
          WHERE to_account_id = ? AND account_id <> ?''', [cash, cash]);
        if (_db.select('SELECT 1 FROM transactions WHERE account_id = ?', [cash]).isNotEmpty) {
          _db.execute('''
            INSERT OR IGNORE INTO accounts (id, kind, name, institution, last4, opening_balance,
                                            credit_limit, archived, created_at, auto, confirmed)
            VALUES (?, 'bank', 'Account not known', '', '', 0, 0, 1, 0, 0, 1)''', [unsortedId]);
          // A transfer from Cash to the unknown account would point at itself.
          _db.execute("DELETE FROM transactions WHERE account_id = ? AND to_account_id = ?", [cash, unsortedId]);
          _db.execute('UPDATE transactions SET account_id = ?, is_new = 1 WHERE account_id = ?', [unsortedId, cash]);
        }
        // Anything else pointing at Cash.
        for (final t in _db.select("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")) {
          final n = t['name'] as String;
          if (n == 'accounts' || n == 'transactions') continue;
          final cols = [for (final c in _db.select('PRAGMA table_info("$n")')) c['name'] as String];
          if (cols.contains('account_id')) _db.execute('DELETE FROM "$n" WHERE account_id = ?', [cash]);
        }
        _db.execute('DELETE FROM accounts WHERE id = ?', [cash]);
      }
      _db.execute("UPDATE transactions SET method = 'upi' WHERE method = 'cash'");
      _db.userVersion = 19;
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    } finally {
      _db.execute('PRAGMA foreign_keys = ON');
    }
  }

  /// v16: whether an investment's entered balance includes interest.
  void _migrateV16() {
    if (_db.userVersion >= 16) return;
    _db.execute('BEGIN');
    _db.execute('ALTER TABLE investments ADD COLUMN value_with_interest INTEGER');
    _db.userVersion = 16;
    _db.execute('COMMIT');
  }

  /// v15: policy details read from insurance emails, waiting for a yes.
  void _migrateV15() {
    if (_db.userVersion >= 15) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE mail_policies (
        id TEXT PRIMARY KEY,
        received_at INTEGER NOT NULL,
        insurer TEXT NOT NULL DEFAULT '',
        type TEXT NOT NULL DEFAULT 'other',
        number TEXT NOT NULL DEFAULT '',
        cover INTEGER,
        premium INTEGER,
        renewal_at INTEGER,
        subject TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL DEFAULT '',
        state TEXT NOT NULL DEFAULT 'new'
      )''');
    _db.userVersion = 15;
    _db.execute('COMMIT');
  }

  /// v14: a policy's base cover, apart from the bonus on top.
  void _migrateV14() {
    if (_db.userVersion >= 14) return;
    _db.execute('BEGIN');
    _db.execute('ALTER TABLE policies ADD COLUMN base_cover INTEGER NOT NULL DEFAULT 0');
    _db.userVersion = 14;
    _db.execute('COMMIT');
  }

  /// v13: insurance policies, recurring payments, budgets.
  void _migrateV13() {
    if (_db.userVersion >= 13) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE policies (
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL,
        insurer TEXT NOT NULL DEFAULT '',
        number TEXT NOT NULL DEFAULT '',
        covers TEXT NOT NULL DEFAULT '',
        sum_insured INTEGER NOT NULL DEFAULT 0,
        premium INTEGER NOT NULL DEFAULT 0,
        every TEXT NOT NULL DEFAULT 'year',
        renewal_at INTEGER,
        app_package TEXT NOT NULL DEFAULT '',
        payee TEXT NOT NULL DEFAULT '',
        last_paid_at INTEGER,
        archived INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      )''');
    _db.execute('''
      CREATE TABLE recurring (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        type TEXT NOT NULL CHECK (type IN ('expense', 'income')),
        amount INTEGER NOT NULL,
        category_id TEXT,
        account_id TEXT,
        every TEXT NOT NULL DEFAULT 'month',
        next_due INTEGER NOT NULL,
        payee TEXT NOT NULL DEFAULT '',
        remind_days INTEGER NOT NULL DEFAULT 2,
        last_paid_at INTEGER,
        active INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL
      )''');
    _db.execute('''
      CREATE TABLE budgets (
        category_id TEXT PRIMARY KEY,
        amount INTEGER NOT NULL
      )''');
    _db.userVersion = 13;
    _db.execute('COMMIT');
  }

  /// v12: investment details per account (type, rate, dates, value), and
  /// which payee pays into which investment.
  void _migrateV12() {
    if (_db.userVersion >= 12) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE investments (
        account_id TEXT PRIMARY KEY REFERENCES accounts (id) ON DELETE CASCADE,
        type TEXT NOT NULL,
        rate REAL,
        start_at INTEGER,
        maturity_at INTEGER,
        installment INTEGER,
        value INTEGER,
        value_at INTEGER
      )''');
    _db.execute('''
      CREATE TABLE invest_rules (
        merchant TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts (id) ON DELETE CASCADE
      )''');
    _db.userVersion = 12;
    _db.execute('COMMIT');
  }

  /// v11: categories for money the messages didn't explain.
  void _migrateV11() {
    if (_db.userVersion >= 11) return;
    _db.execute('BEGIN');
    for (final c in defaultCategories.where((c) => c.id == 'untracked' || c.id == 'untracked_in')) {
      _db.execute(
          'INSERT OR IGNORE INTO categories (id, name, kind, icon, color, sort, hidden, builtin) '
          'VALUES (?, ?, ?, ?, ?, ?, 0, 1)',
          [c.id, c.name, c.kind.name, c.icon, c.color, c.sort]);
    }
    _db.userVersion = 11;
    _db.execute('COMMIT');
  }

  /// What [accountId]'s messages explain between two balance reports:
  /// after [from], up to and including [to]. Gap entries don't count.
  int netBetween(String accountId, DateTime from, DateTime to) {
    final a = from.millisecondsSinceEpoch, b = to.millisecondsSinceEpoch;
    const notGap = "AND COALESCE(source_key, '') NOT LIKE 'gap:%'";
    final r = _db.select('''
      SELECT
        COALESCE((SELECT SUM(CASE type WHEN 'income' THEN amount ELSE -amount END)
                  FROM transactions WHERE account_id = ?1 AND occurred_at > ?2
                  AND occurred_at <= ?3 $notGap), 0)
        + COALESCE((SELECT SUM(amount) FROM transactions WHERE to_account_id = ?1
                    AND occurred_at > ?2 AND occurred_at <= ?3 $notGap), 0) AS net
    ''', [accountId, a, b]).first;
    return r['net'] as int;
  }

  List<Txn> gapTxns(String accountId) => [
        for (final r in _db.select(
            "SELECT * FROM transactions WHERE account_id = ? AND source_key LIKE 'gap:%'",
            [accountId]))
          Txn.fromRow(r),
      ];

  /// You swiped this one away: don't bring it back.
  bool wasRejected(String key) => _db.select(
      'SELECT 1 FROM model_checks WHERE source_key = ? AND state = 2 LIMIT 1', [key]).isNotEmpty;

  /// v10: messages the rules couldn't read, waiting for the on-device model.
  void _migrateV10() {
    if (_db.userVersion >= 10) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE model_inbox (
        key TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        sender TEXT NOT NULL DEFAULT '',
        text TEXT NOT NULL,
        at INTEGER NOT NULL,
        state INTEGER NOT NULL DEFAULT 0,
        cls TEXT,
        output TEXT,
        ms INTEGER
      )''');
    _db.userVersion = 10;
    _db.execute('COMMIT');
  }

  /// v9: deposits (RD, FD...): yours, but not spendable.
  void _migrateV9() {
    if (_db.userVersion >= 9) return;
    _db.execute('BEGIN');
    _db.execute('ALTER TABLE accounts ADD COLUMN deposit INTEGER NOT NULL DEFAULT 0');
    _db.userVersion = 9;
    _db.execute('COMMIT');
  }

  /// v8: "Money from people" (repaid, cash swapped): not counted as income.
  void _migrateV8() {
    if (_db.userVersion >= 8) return;
    final c = defaultCategories.firstWhere((c) => c.id == 'from_people');
    _db.execute('BEGIN');
    _db.execute(
        'INSERT OR IGNORE INTO categories (id, name, kind, icon, color, sort, hidden, builtin) '
        'VALUES (?, ?, ?, ?, ?, ?, 0, 1)',
        [c.id, c.name, c.kind.name, c.icon, c.color, c.sort]);
    _db.userVersion = 8;
    _db.execute('COMMIT');
  }

  /// v7: an Investments category (FD, RD, PPF, SIP...), not counted as spending.
  void _migrateV7() {
    if (_db.userVersion >= 7) return;
    final c = defaultCategories.firstWhere((c) => c.id == 'investment');
    _db.execute('BEGIN');
    _db.execute(
        'INSERT OR IGNORE INTO categories (id, name, kind, icon, color, sort, hidden, builtin) '
        'VALUES (?, ?, ?, ?, ?, ?, 0, 1)',
        [c.id, c.name, c.kind.name, c.icon, c.color, c.sort]);
    _db.userVersion = 7;
    _db.execute('COMMIT');
  }

  /// v6: account numbers you told us about. account_id NULL = "not mine"
  /// (never make an account for it again); otherwise "same as" that
  /// account. accounts.confirmed = you said it's yours.
  void _migrateV6() {
    if (_db.userVersion >= 6) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE account_numbers (
        number TEXT PRIMARY KEY,
        account_id TEXT
      );
      ALTER TABLE accounts ADD COLUMN confirmed INTEGER NOT NULL DEFAULT 0;
      UPDATE accounts SET confirmed = 1 WHERE auto = 0;
    ''');
    _db.userVersion = 6;
    _db.execute('COMMIT');
  }

  /// v5: what the on-device model said about each captured transaction.
  void _migrateV5() {
    if (_db.userVersion >= 5) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE model_checks (
        txn_id TEXT PRIMARY KEY,
        source_key TEXT,
        sender TEXT NOT NULL DEFAULT '',
        state INTEGER NOT NULL DEFAULT 0,
        cls TEXT,
        output TEXT,
        ms INTEGER,
        at INTEGER
      );
      CREATE INDEX model_checks_key ON model_checks (source_key);
    ''');
    _db.userVersion = 5;
    _db.execute('COMMIT');
  }

  /// v4: accounts the first capture build made itself (before they were
  /// marked) are marked now, so their balance shows as unknown instead of
  /// "zero minus 90 days of spending". Ones you gave a balance are kept.
  void _migrateV4() {
    if (_db.userVersion >= 4) return;
    _db.execute('BEGIN');
    final first = _db.select(
        "SELECT MIN(created_at) AS m FROM transactions WHERE source <> 'manual'").first['m'] as int?;
    if (first != null) {
      _db.execute('''
        UPDATE accounts SET auto = 1
        WHERE auto = 0 AND opening_balance = 0 AND created_at >= ?
          AND (name LIKE '%••%' OR name IN ('Bank account', 'Credit card'))
      ''', [first - 60000]);
    }
    _db.userVersion = 4;
    _db.execute('COMMIT');
  }

  /// v3: balances anchored on bank-reported snapshots; auto-created
  /// accounts marked; captures re-read once with the smarter rules.
  void _migrateV3() {
    if (_db.userVersion >= 3) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE balance_snapshots (
        id INTEGER PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts (id),
        at INTEGER NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('balance', 'available')),
        value INTEGER NOT NULL,
        source TEXT NOT NULL DEFAULT 'manual'
      );
      CREATE INDEX snap_account ON balance_snapshots (account_id, at DESC);
      ALTER TABLE accounts ADD COLUMN auto INTEGER NOT NULL DEFAULT 0;
    ''');
    final captured = _db.select(
        "SELECT 1 FROM transactions WHERE source <> 'manual' LIMIT 1").isNotEmpty;
    if (captured) {
      _db.execute("INSERT OR REPLACE INTO meta (key, value) VALUES ('rescan', '1')");
    }
    _db.userVersion = 3;
    _db.execute('COMMIT');
  }

  /// v2 (phase 2): captured-message details, learned categories, settings.
  void _migrateV2() {
    if (_db.userVersion >= 2) return;
    _db.execute('BEGIN');
    _db.execute('''
      ALTER TABLE transactions ADD COLUMN ref TEXT NOT NULL DEFAULT '';
      ALTER TABLE transactions ADD COLUMN raw TEXT NOT NULL DEFAULT '';
      ALTER TABLE transactions ADD COLUMN source_key TEXT;
      CREATE UNIQUE INDEX tx_source_key ON transactions (source_key)
        WHERE source_key IS NOT NULL;
      CREATE INDEX tx_amount ON transactions (amount, occurred_at);
      CREATE TABLE merchant_rules (
        merchant TEXT PRIMARY KEY,
        category_id TEXT NOT NULL REFERENCES categories (id)
      );
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
    ''');
    _db.userVersion = 2;
    _db.execute('COMMIT');
  }

  void _migrateV1() {
    if (_db.userVersion >= 1) return;
    _db.execute('BEGIN');
    _db.execute('''
      CREATE TABLE accounts (
        id TEXT PRIMARY KEY,
        kind TEXT NOT NULL CHECK (kind IN ('bank', 'card')),
        name TEXT NOT NULL,
        institution TEXT NOT NULL DEFAULT '',
        last4 TEXT NOT NULL DEFAULT '',
        opening_balance INTEGER NOT NULL DEFAULT 0,
        credit_limit INTEGER NOT NULL DEFAULT 0,
        due_day INTEGER,
        archived INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('expense', 'income')),
        icon TEXT NOT NULL,
        color INTEGER NOT NULL,
        sort INTEGER NOT NULL DEFAULT 0,
        hidden INTEGER NOT NULL DEFAULT 0,
        builtin INTEGER NOT NULL DEFAULT 0
      );
      CREATE TABLE transactions (
        id TEXT PRIMARY KEY,
        type TEXT NOT NULL CHECK (type IN ('expense', 'income', 'transfer')),
        amount INTEGER NOT NULL CHECK (amount > 0),
        account_id TEXT NOT NULL REFERENCES accounts (id),
        to_account_id TEXT REFERENCES accounts (id),
        category_id TEXT REFERENCES categories (id),
        method TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        tags TEXT NOT NULL DEFAULT '',
        occurred_at INTEGER NOT NULL,
        source TEXT NOT NULL DEFAULT 'manual',
        is_new INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        CHECK ((type = 'transfer') = (to_account_id IS NOT NULL)),
        CHECK (to_account_id IS NULL OR to_account_id <> account_id)
      );
      CREATE INDEX tx_time ON transactions (occurred_at DESC);
      CREATE INDEX tx_account ON transactions (account_id);
      CREATE INDEX tx_to_account ON transactions (to_account_id);
    ''');
    final insert = _db.prepare(
        'INSERT INTO categories (id, name, kind, icon, color, sort, hidden, builtin) '
        'VALUES (?, ?, ?, ?, ?, ?, 0, 1)');
    for (final c in defaultCategories) {
      insert.execute([c.id, c.name, c.kind.name, c.icon, c.color, c.sort]);
    }
    insert.close();
    _db.userVersion = 1;
    _db.execute('COMMIT');
  }

  // ---- Accounts ---------------------------------------------------------

  /// [deposits]: null = all, false = without deposits, true = only them.
  List<Account> accounts({AccountKind? kind, bool includeArchived = false, bool? deposits}) {
    final where = <String>[];
    final args = <Object?>[];
    if (deposits != null) where.add('deposit = ${deposits ? 1 : 0}');
    if (kind != null) {
      where.add('kind = ?');
      args.add(kind.name);
    }
    if (!includeArchived) where.add('archived = 0');
    final sql = 'SELECT * FROM accounts'
        '${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'}'
        ' ORDER BY kind, created_at';
    return _db.select(sql, args).map(Account.fromRow).toList();
  }

  Account? account(String id) {
    final rows = _db.select('SELECT * FROM accounts WHERE id = ?', [id]);
    return rows.isEmpty ? null : Account.fromRow(rows.first);
  }

  void saveAccount(Account a) {
    _db.execute('''
      INSERT INTO accounts (id, kind, name, institution, last4, opening_balance,
                            credit_limit, due_day, archived, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET
        name = excluded.name, institution = excluded.institution,
        last4 = excluded.last4, opening_balance = excluded.opening_balance,
        credit_limit = excluded.credit_limit, due_day = excluded.due_day,
        archived = excluded.archived
    ''', [
      a.id, a.kind.name, a.name, a.institution, a.last4, a.openingBalance,
      a.creditLimit, a.dueDay, a.archived ? 1 : 0,
      a.createdAt.millisecondsSinceEpoch,
    ]);
    _changed();
  }

  /// Moves back when an account started (money moved in before it was
  /// added counts as its own).
  void setAccountCreated(String id, DateTime at) {
    _db.execute('UPDATE accounts SET created_at = ? WHERE id = ?', [at.millisecondsSinceEpoch, id]);
    _changed();
  }

  bool accountHasTransactions(String id) => _db.select(
      'SELECT 1 FROM transactions WHERE account_id = ? OR to_account_id = ? LIMIT 1',
      [id, id]).isNotEmpty;

  /// Deletes an unused account; one with transactions is archived instead so
  /// its history stays intact. Returns true when it was deleted.
  bool removeAccount(String id) {
    final used = accountHasTransactions(id);
    if (used) {
      _db.execute('UPDATE accounts SET archived = 1 WHERE id = ?', [id]);
    } else {
      _db.execute('DELETE FROM balance_snapshots WHERE account_id = ?', [id]);
      _db.execute('DELETE FROM accounts WHERE id = ?', [id]);
    }
    _changed();
    return !used;
  }

  /// Balance (negative = owed on a card) of every account.
  Map<String, int> balances() =>
      {for (final e in money().entries) e.key: e.value.balance};

  /// Net effect on [accountId] of transactions after [after] (exclusive),
  /// or of all of them.
  /// With [capturedAfter], captured transactions count only after that
  /// moment (your own entries always count).
  int _net(String accountId, {int? after, int? capturedAfter}) {
    final cond = after != null
        ? ' AND occurred_at > $after'
        : capturedAfter != null
            ? " AND (source = 'manual' OR occurred_at > $capturedAfter)"
            : '';
    final r = _db.select('''
      SELECT
        COALESCE((SELECT SUM(CASE type WHEN 'income' THEN amount ELSE -amount END)
                  FROM transactions WHERE account_id = ?1$cond), 0)
        + COALESCE((SELECT SUM(amount) FROM transactions
                    WHERE to_account_id = ?1$cond), 0) AS net
    ''', [accountId]).first;
    return r['net'] as int;
  }

  /// Net effect on [accountId] of transactions after [t].
  int netAfter(String accountId, DateTime t) => _net(accountId, after: t.millisecondsSinceEpoch);

  /// Spending by category between [from] and [to]: expenses (not money
  /// put into investments), by category id ('' for none). Refunds are
  /// under 'refund', as a minus.
  Map<String, int> spendingByCategory(DateTime from, DateTime to) => {
        for (final r in _db.select('''
            SELECT COALESCE(category_id, '') AS c,
                   SUM(CASE WHEN type = 'expense' THEN amount ELSE -amount END) AS s
            FROM transactions
            WHERE occurred_at >= ? AND occurred_at < ?
              AND ((type = 'expense' AND COALESCE(category_id, '') <> 'investment')
                   OR (type = 'income' AND category_id = 'refund'))
            GROUP BY c''', [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch]))
          r['c'] as String: r['s'] as int,
      };

  /// Spending each day between [from] and [to], by the day's date (local),
  /// refunds taken off.
  Map<DateTime, int> spendingByDay(DateTime from, DateTime to) {
    final out = <DateTime, int>{};
    for (final r in _db.select('''
        SELECT occurred_at AS t, CASE WHEN type = 'expense' THEN amount ELSE -amount END AS a
        FROM transactions
        WHERE occurred_at >= ? AND occurred_at < ?
          AND ((type = 'expense' AND COALESCE(category_id, '') <> 'investment')
               OR (type = 'income' AND category_id = 'refund'))''',
        [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch])) {
      final d = DateTime.fromMillisecondsSinceEpoch(r['t'] as int);
      final day = DateTime(d.year, d.month, d.day);
      out[day] = (out[day] ?? 0) + (r['a'] as int);
    }
    return out;
  }

  /// Where each account's money stands. A balance the bank reported is the
  /// starting point; only transactions *after* it change it. Without one,
  /// the opening balance plus all transactions is used.
  Map<String, AccountMoney> money() {
    final out = <String, AccountMoney>{};
    for (final r in _db.select(
        'SELECT id, kind, opening_balance, credit_limit, auto, created_at FROM accounts')) {
      final id = r['id'] as String;
      final isCard = r['kind'] == 'card';
      final limit = r['credit_limit'] as int;
      final snap = latestSnapshot(id);
      if (snap == null) {
        if ((r['auto'] as int? ?? 0) == 1) {
          // Found in messages, but nothing has said its balance yet. Adding
          // up 90 days of spends from zero would be a made-up number.
          out[id] = const AccountMoney(balance: 0, known: false, dueKnown: false);
          continue;
        }
        // Your opening balance is what the account held when you added it:
        // messages from before then are already inside it.
        final b = (r['opening_balance'] as int) +
            _net(id, capturedAfter: r['created_at'] as int);
        out[id] = AccountMoney(balance: b, available: isCard ? (limit + b).clamp(0, limit) : null);
        continue;
      }
      final net = _net(id, after: snap.at.millisecondsSinceEpoch);
      if (snap.kind == SnapshotKind.balance) {
        final b = snap.value + net;
        out[id] = AccountMoney(
            balance: b,
            available: isCard ? (limit + b).clamp(0, limit) : null,
            snapshot: snap);
      } else {
        // Card: the bank gave the available limit.
        final avail = snap.value + net;
        out[id] = AccountMoney(
          balance: limit > 0 ? avail - limit : 0,
          available: avail < 0 ? 0 : avail,
          dueKnown: limit > 0,
          snapshot: snap,
        );
      }
    }
    return out;
  }

  /// Removes a wrong bank-reported figure; the one before it (or the
  /// opening balance) is used again.
  void deleteSnapshot(int id) {
    _db.execute('DELETE FROM balance_snapshots WHERE id = ?', [id]);
    _changed();
  }

  /// The transaction read from the same message as [s], if any.
  Txn? snapshotTxn(BalanceSnapshot s) {
    final r = _db.select(
        'SELECT * FROM transactions WHERE (account_id = ?1 OR to_account_id = ?1) '
        'AND occurred_at = ?2 LIMIT 1',
        [s.accountId, s.at.millisecondsSinceEpoch]);
    return r.isEmpty ? null : Txn.fromRow(r.first);
  }

  /// Every balance figure recorded for [accountId], newest first.
  List<BalanceSnapshot> snapshots(String accountId) => _db
      .select('SELECT * FROM balance_snapshots WHERE account_id = ? ORDER BY at DESC', [accountId])
      .map(BalanceSnapshot.fromRow)
      .toList();

  BalanceSnapshot? latestSnapshot(String accountId) {
    final r = _db.select(
        'SELECT * FROM balance_snapshots WHERE account_id = ? ORDER BY at DESC, id DESC LIMIT 1',
        [accountId]);
    return r.isEmpty ? null : BalanceSnapshot.fromRow(r.first);
  }

  /// Records a balance (or card available limit) as of [at]. The same
  /// figure at the same moment is only stored once.
  void addSnapshot(String accountId, DateTime at, SnapshotKind kind, int value,
      {String source = 'manual'}) {
    final exists = _db.select(
        'SELECT 1 FROM balance_snapshots WHERE account_id = ? AND at = ? AND kind = ? AND value = ?',
        [accountId, at.millisecondsSinceEpoch, kind.name, value]).isNotEmpty;
    if (exists) return;
    _db.execute(
        'INSERT INTO balance_snapshots (account_id, at, kind, value, source) VALUES (?, ?, ?, ?, ?)',
        [accountId, at.millisecondsSinceEpoch, kind.name, value, source]);
    _changed();
  }

  Overview overview() {
    final all = money();
    var bank = 0, available = 0, due = 0, banks = 0, cards = 0, unknown = 0;
    final unconfirmed = {for (final a in accountsToCheck()) a.id};
    for (final a in accounts(deposits: false)) {
      final m = all[a.id];
      // Not yours until you say so: never in Spendable.
      if ((m != null && !m.known) || unconfirmed.contains(a.id)) {
        unknown++;
        continue;
      }
      final b = m?.balance ?? 0;
      if (a.isCard) {
        cards++;
        due += m?.due ?? 0;
        available += m?.available ?? 0;
      } else {
        banks++;
        bank += b;
      }
    }
    return Overview(
      bankTotal: bank,
      creditAvailable: available,
      cardDue: due,
      bankCount: banks,
      cardCount: cards,
      unknownCount: unknown,
    );
  }

  // ---- Categories -------------------------------------------------------

  List<Category> categories(TxType kind, {bool includeHidden = false}) => _db
      .select(
          'SELECT * FROM categories WHERE kind = ?'
          '${includeHidden ? '' : ' AND hidden = 0'} ORDER BY sort, name',
          [kind.name])
      .map(Category.fromRow)
      .toList();

  Map<String, Category> categoryMap() => {
        for (final r in _db.select('SELECT * FROM categories'))
          r['id'] as String: Category.fromRow(r),
      };

  // ---- Transactions -----------------------------------------------------

  /// Newest first. [from] is inclusive and [to] exclusive.
  List<Txn> transactions({
    DateTime? from,
    DateTime? to,
    String? accountId,
    int? limit,
  }) {
    final where = <String>[];
    final args = <Object?>[];
    if (from != null) {
      where.add('occurred_at >= ?');
      args.add(from.millisecondsSinceEpoch);
    }
    if (to != null) {
      where.add('occurred_at < ?');
      args.add(to.millisecondsSinceEpoch);
    }
    if (accountId != null) {
      where.add('(account_id = ? OR to_account_id = ?)');
      args.addAll([accountId, accountId]);
    }
    final sql = 'SELECT * FROM transactions'
        '${where.isEmpty ? '' : ' WHERE ${where.join(' AND ')}'}'
        ' ORDER BY occurred_at DESC, created_at DESC'
        '${limit == null ? '' : ' LIMIT $limit'}';
    return _db.select(sql, args).map(Txn.fromRow).toList();
  }

  void saveTxn(Txn t) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('''
      INSERT INTO transactions (id, type, amount, account_id, to_account_id,
        category_id, method, title, note, tags, occurred_at, source, is_new,
        created_at, updated_at, ref, raw, source_key)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET
        type = excluded.type, amount = excluded.amount,
        account_id = excluded.account_id, to_account_id = excluded.to_account_id,
        category_id = excluded.category_id, method = excluded.method,
        title = excluded.title, note = excluded.note, tags = excluded.tags,
        occurred_at = excluded.occurred_at, is_new = excluded.is_new,
        updated_at = excluded.updated_at,
        ref = CASE WHEN excluded.ref = '' THEN ref ELSE excluded.ref END,
        raw = CASE WHEN excluded.raw = '' OR instr(raw, excluded.raw) > 0 THEN raw
                   WHEN raw = '' THEN excluded.raw
                   ELSE raw || char(10) || char(10) || excluded.raw END,
        source_key = COALESCE(source_key, excluded.source_key)
    ''', [
      t.id, t.type.name, t.amount, t.accountId,
      t.type == TxType.transfer ? t.toAccountId : null,
      t.type == TxType.transfer ? null : t.categoryId,
      t.method.name, t.title, t.note, t.tags.join(' '),
      t.occurredAt.millisecondsSinceEpoch, t.source.name, t.isNew ? 1 : 0,
      now, now, t.ref, t.raw, t.sourceKey,
    ]);
    _changed();
  }

  // ---- Batches (used by automatic capture) --------------------------------

  bool _batching = false;
  bool _dirty = false;

  void _changed() {
    if (_batching) {
      _dirty = true;
    } else {
      notifyListeners();
    }
  }

  /// Runs [body] in one database transaction and notifies listeners once.
  T batch<T>(T Function() body) {
    if (_batching) return body();
    _batching = true;
    _db.execute('BEGIN');
    try {
      final r = body();
      _db.execute('COMMIT');
      return r;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    } finally {
      _batching = false;
      if (_dirty) {
        _dirty = false;
        notifyListeners();
      }
    }
  }

  /// True if this message was already added, or the model found it wasn't
  /// a real transaction and removed it.
  /// A message the rules skipped, for the model to read (once).
  void queueForModel(String key, String source, String sender, String text, DateTime at) =>
      _db.execute(
          'INSERT OR IGNORE INTO model_inbox (key, source, sender, text, at) VALUES (?, ?, ?, ?, ?)',
          [key, source, sender, text, at.millisecondsSinceEpoch]);

  /// Skipped messages the model hasn't read, newest first.
  List<({String key, String source, String sender, String text, DateTime at})> modelInbox(
          {int limit = 20}) =>
      [
        for (final r in _db.select(
            'SELECT * FROM model_inbox WHERE state = 0 ORDER BY at DESC LIMIT ?', [limit]))
          (
            key: r['key'] as String,
            source: r['source'] as String,
            sender: r['sender'] as String,
            text: r['text'] as String,
            at: DateTime.fromMillisecondsSinceEpoch(r['at'] as int),
          ),
      ];

  /// Messages the model added something from are read again.
  void resetModelInboxFinds() =>
      _db.execute('UPDATE model_inbox SET state = 0, cls = NULL, output = NULL WHERE state = 2');

  int modelInboxCount() =>
      _db.select('SELECT COUNT(*) AS n FROM model_inbox WHERE state = 0').first['n'] as int;

  /// [state]: 1 = read, nothing to add; 2 = added a transaction.
  void markModelInbox(String key, {required int state, String? cls, String? output, int? ms}) =>
      _db.execute('UPDATE model_inbox SET state = ?, cls = ?, output = ?, ms = ? WHERE key = ?',
          [state, cls, output, ms, key]);

  Txn? txnBySourceKey(String key) {
    final r = _db.select('SELECT * FROM transactions WHERE source_key = ? LIMIT 1', [key]);
    return r.isEmpty ? null : Txn.fromRow(r.first);
  }

  bool hasSourceKey(String key) => _db.select(
      'SELECT 1 FROM transactions WHERE source_key = ?1 '
      'UNION ALL SELECT 1 FROM model_checks WHERE source_key = ?1 AND state = 2 LIMIT 1',
      [key]).isNotEmpty;

  // ---- On-device model checks --------------------------------------------

  /// Remembers who sent the message behind a newly captured transaction.
  void noteCapturedSender(String sourceKey, String sender) => _db.execute(
      'INSERT OR IGNORE INTO model_checks (txn_id, source_key, sender) '
      'SELECT id, source_key, ? FROM transactions WHERE source_key = ?',
      [sender, sourceKey]);

  static const _pendingWhere = '''
      t.source <> 'manual' AND t.type <> 'transfer'
      AND COALESCE(t.source_key, '') NOT LIKE 'gap:%'
      AND COALESCE(t.source_key, '') NOT LIKE 'file:%'
      AND instr(COALESCE(t.source_key, ''), '#') = 0
      AND (c.txn_id IS NULL OR c.state = 0)''';

  /// Captured transactions you haven't reviewed that the model hasn't
  /// read yet, newest first.
  List<({Txn txn, String sender})> pendingModelChecks({int limit = 20}) => [
        for (final r in _db.select('''
          SELECT t.*, COALESCE(c.sender, '') AS check_sender
          FROM transactions t LEFT JOIN model_checks c ON c.txn_id = t.id
          WHERE $_pendingWhere
          ORDER BY t.is_new DESC, t.occurred_at DESC LIMIT ?''', [limit]))
          (txn: Txn.fromRow(r), sender: r['check_sender'] as String),
      ];

  int pendingModelCount() => _db.select('''
      SELECT COUNT(*) AS n FROM transactions t
      LEFT JOIN model_checks c ON c.txn_id = t.id
      WHERE $_pendingWhere''').first['n'] as int;

  /// [state]: 1 = checked, 2 = removed (not a real transaction).
  void recordModelCheck(Txn t, {required int state, String? cls, String? output, int? ms}) =>
      _db.execute('''
        INSERT INTO model_checks (txn_id, source_key, state, cls, output, ms, at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (txn_id) DO UPDATE SET state = excluded.state, cls = excluded.cls,
          output = excluded.output, ms = excluded.ms, at = excluded.at,
          source_key = COALESCE(model_checks.source_key, excluded.source_key)
      ''', [t.id, t.sourceKey, state, cls, output, ms, DateTime.now().millisecondsSinceEpoch]);

  /// Recent model results, for the test screen.
  List<Map<String, Object?>> recentModelChecks({int limit = 50}) => [
        for (final r in _db.select('''
          SELECT c.*, t.title, t.amount, t.type, t.category_id, t.raw
          FROM model_checks c LEFT JOIN transactions t ON t.id = c.txn_id
          WHERE c.state > 0 ORDER BY c.at DESC LIMIT ?''', [limit]))
          {for (final k in r.keys) k: r[k]},
      ];

  /// You said a captured item isn't a real transaction: it goes, and the
  /// message it came from is never added again.
  void rejectCapture(Txn t) => batch(() {
        recordModelCheck(t, state: 2, cls: 'rejected');
        deleteTxn(t.id);
      });

  /// Undo for [rejectCapture].
  void undoReject(Txn t) => batch(() {
        _db.execute('DELETE FROM model_checks WHERE txn_id = ?', [t.id]);
        saveTxn(t);
      });

  /// Undo for [markReviewed].
  void markUnreviewed(Iterable<String> ids) {
    for (final id in ids) {
      _db.execute('UPDATE transactions SET is_new = 1 WHERE id = ?', [id]);
    }
    _changed();
  }

  /// Lets the model read every unreviewed capture again.
  void resetModelChecks() {
    _db.execute('UPDATE model_checks SET state = 0 WHERE state = 1');
    _changed();
  }

  /// Transactions of exactly [amount] within [window] of [at].
  List<Txn> transactionsNear(int amount, DateTime at, Duration window) => _db
      .select(
          'SELECT * FROM transactions WHERE amount = ? AND occurred_at BETWEEN ? AND ? '
          'ORDER BY occurred_at',
          [
            amount,
            at.subtract(window).millisecondsSinceEpoch,
            at.add(window).millisecondsSinceEpoch,
          ])
      .map(Txn.fromRow)
      .toList();

  /// Time of the newest transaction touching [accountId], if any.
  DateTime? latestTxnTime(String accountId) {
    final v = _db.select(
        'SELECT MAX(occurred_at) AS m FROM transactions '
        'WHERE account_id = ? OR to_account_id = ?',
        [accountId, accountId]).first['m'] as int?;
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  /// Makes [accountId]'s balance equal [balance] by moving its opening
  /// balance (used when the bank reports the real balance).
  void matchBalance(String accountId, int balance) =>
      addSnapshot(accountId, DateTime.now(), SnapshotKind.balance, balance);

  /// Removes captured transactions you haven't reviewed yet, the balances
  /// read from messages, and accounts KatGaya invented that are now empty,
  /// so everything can be read again with better rules. Returns the
  /// removed transactions' original messages (needed again for
  /// notifications, which can't be re-read from the phone).
  List<({String raw, TxSource source, DateTime at})> takeUnreviewedCaptures() {
    final first = _db.select(
        "SELECT MIN(created_at) AS m FROM transactions WHERE source <> 'manual'").first['m'] as int?;
    final rows = _db.select(
        "SELECT raw, source, occurred_at FROM transactions WHERE source <> 'manual' AND is_new = 1 "
        "AND COALESCE(source_key, '') NOT LIKE 'file:%'");
    // Lines imported from a statement file can't be read again: they stay.
    _db.execute("DELETE FROM transactions WHERE source <> 'manual' AND is_new = 1 "
        "AND COALESCE(source_key, '') NOT LIKE 'file:%'");
    _db.execute("DELETE FROM balance_snapshots WHERE source NOT IN ('manual', 'file')");
    _db.execute('''
      DELETE FROM accounts
      WHERE (auto = 1 OR created_at >= ?)
        AND NOT EXISTS (SELECT 1 FROM transactions t
                        WHERE t.account_id = accounts.id OR t.to_account_id = accounts.id)
        AND NOT EXISTS (SELECT 1 FROM balance_snapshots s WHERE s.account_id = accounts.id)
    ''', [first == null ? 1 << 62 : first - 60000]);
    _changed();
    return [
      for (final r in rows)
        (
          raw: r['raw'] as String,
          source: TxSource.values.byName(r['source'] as String),
          at: DateTime.fromMillisecondsSinceEpoch(r['occurred_at'] as int),
        ),
    ];
  }

  // ---- Which accounts are yours -------------------------------------------

  /// What you said about an account number: (notMine: true) or the account
  /// it belongs to; null if you haven't said.
  ({bool notMine, String? accountId})? numberRule(String last4) {
    if (last4.isEmpty) return null;
    for (final r in _db.select('SELECT number, account_id FROM account_numbers')) {
      final n = r['number'] as String;
      if (n.endsWith(last4) || last4.endsWith(n)) {
        final id = r['account_id'] as String?;
        return (notMine: id == null, accountId: id);
      }
    }
    return null;
  }

  /// Accounts KatGaya found on its own that you haven't confirmed yet.
  List<Account> accountsToCheck() => _db
      .select('SELECT * FROM accounts WHERE auto = 1 AND confirmed = 0 ORDER BY kind, created_at')
      .map(Account.fromRow)
      .toList();

  int accountsToCheckCount() => _db
      .select('SELECT count(*) AS n FROM accounts WHERE auto = 1 AND confirmed = 0')
      .first['n'] as int;

  /// Why KatGaya thinks an account exists: how many messages, over what
  /// dates, whether the bank reported a balance, and one sample message.
  ({int txns, DateTime? first, DateTime? last, int balances, String sample}) accountEvidence(
      String id) {
    final t = _db.select('''
      SELECT count(*) AS n, MIN(occurred_at) AS f, MAX(occurred_at) AS l
      FROM transactions WHERE account_id = ? OR to_account_id = ?''', [id, id]).first;
    final b = _db.select(
        "SELECT count(*) AS n FROM balance_snapshots WHERE account_id = ? AND source <> 'manual'",
        [id]).first['n'] as int;
    final s = _db.select('''
      SELECT raw FROM transactions WHERE account_id = ? AND raw <> ''
      ORDER BY occurred_at DESC LIMIT 1''', [id]);
    DateTime? d(Object? v) => v == null ? null : DateTime.fromMillisecondsSinceEpoch(v as int);
    return (
      txns: t['n'] as int,
      first: d(t['f']),
      last: d(t['l']),
      balances: b,
      sample: s.isEmpty ? '' : s.first['raw'] as String,
    );
  }

  /// "It's a deposit" (RD, FD...): yours, kept under Investments.
  void markDeposit(String id) {
    _db.execute('UPDATE accounts SET deposit = 1, confirmed = 1, archived = 0 WHERE id = ?', [id]);
    _changed();
  }

  // ---- Insurance ------------------------------------------------------------

  List<Policy> policies({bool includeArchived = false}) => _db
      .select('SELECT * FROM policies${includeArchived ? '' : ' WHERE archived = 0'} '
          'ORDER BY COALESCE(renewal_at, 9e15), type')
      .map(Policy.fromRow)
      .toList();

  void savePolicy(Policy p) {
    _db.execute('''
      INSERT INTO policies (id, type, insurer, number, covers, sum_insured, premium, every,
                            renewal_at, app_package, payee, last_paid_at, archived, created_at,
                            base_cover)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET type = excluded.type, insurer = excluded.insurer,
        number = excluded.number, covers = excluded.covers, sum_insured = excluded.sum_insured,
        premium = excluded.premium, every = excluded.every, renewal_at = excluded.renewal_at,
        app_package = excluded.app_package, payee = excluded.payee,
        last_paid_at = excluded.last_paid_at, archived = excluded.archived,
        base_cover = excluded.base_cover''', [
      p.id, p.type.name, p.insurer, p.number, p.covers, p.sumInsured, p.premium, p.every.name,
      p.renewal?.millisecondsSinceEpoch, p.appPackage, p.payee, p.lastPaid?.millisecondsSinceEpoch,
      p.archived ? 1 : 0, p.createdAt.millisecondsSinceEpoch, p.baseCover,
    ]);
    _changed();
  }

  /// Adds a policy read from an email (once per email).
  void saveMailPolicy(MailPolicy p) {
    _db.execute('''
      INSERT OR IGNORE INTO mail_policies (id, received_at, insurer, type, number, cover, premium,
                                           renewal_at, subject, body, state)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''', [
      p.id, p.received.millisecondsSinceEpoch, p.insurer, p.type.name, p.number, p.cover, p.premium,
      p.renewal?.millisecondsSinceEpoch, p.subject, p.body, p.state,
    ]);
    _changed();
  }

  /// Policy emails, newest first; [state] 'new' (waiting), 'used' or 'ignored'.
  List<MailPolicy> mailPolicies({String? state = 'new'}) => _db
      .select('SELECT * FROM mail_policies${state == null ? '' : ' WHERE state = ?'} ORDER BY received_at DESC',
          [?state])
      .map(MailPolicy.fromRow)
      .toList();

  /// Forgets policy emails you haven't acted on yet.
  void dropNewMailPolicies() {
    _db.execute("DELETE FROM mail_policies WHERE state = 'new'");
    _changed();
  }

  void setMailPolicyState(Iterable<String> ids, String state) {
    for (final id in ids) {
      _db.execute('UPDATE mail_policies SET state = ? WHERE id = ?', [state, id]);
    }
    _changed();
  }

  void deletePolicy(String id) {
    _db.execute('DELETE FROM policies WHERE id = ?', [id]);
    _changed();
  }

  // ---- Recurring --------------------------------------------------------------

  List<Recurring> recurring({bool includeStopped = false}) => _db
      .select('SELECT * FROM recurring${includeStopped ? '' : ' WHERE active = 1'} ORDER BY next_due')
      .map(Recurring.fromRow)
      .toList();

  void saveRecurring(Recurring r) {
    _db.execute('''
      INSERT INTO recurring (id, title, type, amount, category_id, account_id, every, next_due,
                             payee, remind_days, last_paid_at, active, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET title = excluded.title, type = excluded.type,
        amount = excluded.amount, category_id = excluded.category_id,
        account_id = excluded.account_id, every = excluded.every, next_due = excluded.next_due,
        payee = excluded.payee, remind_days = excluded.remind_days,
        last_paid_at = excluded.last_paid_at, active = excluded.active''', [
      r.id, r.title, r.type.name, r.amount, r.categoryId, r.accountId, r.every.name,
      r.nextDue.millisecondsSinceEpoch, r.payee, r.remindDays, r.lastPaid?.millisecondsSinceEpoch,
      r.active ? 1 : 0, r.createdAt.millisecondsSinceEpoch,
    ]);
    _changed();
  }

  void deleteRecurring(String id) {
    _db.execute('DELETE FROM recurring WHERE id = ?', [id]);
    _changed();
  }

  // ---- Budgets ------------------------------------------------------------------

  List<Budget> budgets() => [
        for (final r in _db.select('SELECT * FROM budgets ORDER BY category_id'))
          Budget(r['category_id'] as String, r['amount'] as int),
      ];

  void saveBudget(Budget b) {
    _db.execute(
        'INSERT INTO budgets (category_id, amount) VALUES (?, ?) '
        'ON CONFLICT (category_id) DO UPDATE SET amount = excluded.amount',
        [b.categoryId, b.amount]);
    _changed();
  }

  void deleteBudget(String categoryId) {
    _db.execute('DELETE FROM budgets WHERE category_id = ?', [categoryId]);
    _changed();
  }

  /// Spending per category between [from] and [to] (money put into
  /// investments isn't spending).
  Map<String, int> spentByCategory(DateTime from, DateTime to) => {
        for (final r in _db.select('''
            SELECT COALESCE(category_id, '') AS c, SUM(amount) AS s FROM transactions
            WHERE type = 'expense' AND COALESCE(category_id, '') <> 'investment'
              AND occurred_at >= ? AND occurred_at < ?
            GROUP BY c''', [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch]))
          r['c'] as String: r['s'] as int,
      };

  // ---- Categories you manage -------------------------------------------------------

  /// Adds a category, or renames / hides / shows one.
  void saveCategory(Category c) {
    _db.execute('''
      INSERT INTO categories (id, name, kind, icon, color, sort, hidden, builtin)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET name = excluded.name, icon = excluded.icon,
        color = excluded.color, hidden = excluded.hidden''',
        [c.id, c.name, c.kind.name, c.icon, c.color, c.sort, c.hidden ? 1 : 0, c.builtin ? 1 : 0]);
    _changed();
  }

  // ---- Investments ----------------------------------------------------------

  Investment? investment(String accountId) {
    final r = _db.select('SELECT * FROM investments WHERE account_id = ?', [accountId]);
    return r.isEmpty ? null : _investmentFrom(r.first);
  }

  /// Details of every investment, by account id.
  Map<String, Investment> investments() => {
        for (final r in _db.select('SELECT * FROM investments'))
          r['account_id'] as String: _investmentFrom(r),
      };

  Investment _investmentFrom(Row r) {
    DateTime? at(String c) =>
        r[c] == null ? null : DateTime.fromMillisecondsSinceEpoch(r[c] as int);
    return Investment(
      accountId: r['account_id'] as String,
      type: InvestType.byNameOrNull(r['type'] as String) ?? InvestType.other,
      rate: (r['rate'] as num?)?.toDouble(),
      start: at('start_at'),
      maturity: at('maturity_at'),
      installment: r['installment'] as int?,
      value: r['value'] as int?,
      valueAt: at('value_at'),
      valueWithInterest: r['value_with_interest'] == null ? null : r['value_with_interest'] == 1,
    );
  }

  /// Saves the details and keeps the account out of spendable money.
  void saveInvestment(Investment i) {
    batch(() {
      _db.execute('''
        INSERT INTO investments (account_id, type, rate, start_at, maturity_at, installment, value, value_at,
          value_with_interest)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (account_id) DO UPDATE SET type = excluded.type, rate = excluded.rate,
          start_at = excluded.start_at, maturity_at = excluded.maturity_at,
          installment = excluded.installment, value = excluded.value, value_at = excluded.value_at,
          value_with_interest = excluded.value_with_interest''', [
        i.accountId,
        i.type.name,
        i.rate,
        i.start?.millisecondsSinceEpoch,
        i.maturity?.millisecondsSinceEpoch,
        i.installment,
        i.value,
        i.valueAt?.millisecondsSinceEpoch,
        i.valueWithInterest == null ? null : (i.valueWithInterest! ? 1 : 0),
      ]);
      _db.execute('UPDATE accounts SET deposit = 1, confirmed = 1 WHERE id = ?', [i.accountId]);
    });
    _changed();
  }

  /// Money that went into (+) or came out of (−) an investment, oldest
  /// first. Balances the bank or post office reported count as the money
  /// paid in up to then; only transactions after the last report are added.
  List<Flow> investmentFlows(String accountId) {
    final out = <Flow>[];
    final snaps = _db.select(
        "SELECT at, value FROM balance_snapshots WHERE account_id = ? AND kind = 'balance' ORDER BY at, id",
        [accountId]);
    var prev = 0;
    int? lastAt;
    for (final r in snaps) {
      final v = r['value'] as int;
      if (v != prev) out.add(Flow(DateTime.fromMillisecondsSinceEpoch(r['at'] as int), v - prev));
      prev = v;
      lastAt = r['at'] as int;
    }
    final acc = _db.select('SELECT opening_balance, created_at FROM accounts WHERE id = ?', [accountId]);
    if (acc.isEmpty) return out;
    final created = acc.first['created_at'] as int;
    if (lastAt == null && (acc.first['opening_balance'] as int) != 0) {
      final inv = investment(accountId);
      final when = inv?.type == InvestType.fd && inv?.start != null
          ? inv!.start!
          : DateTime.fromMillisecondsSinceEpoch(created);
      out.add(Flow(when, acc.first['opening_balance'] as int));
    }
    final cond = lastAt != null
        ? 'occurred_at > $lastAt'
        : "(source = 'manual' OR occurred_at > $created)";
    for (final r in _db.select('''
        SELECT occurred_at, CASE
            WHEN to_account_id = ?1 THEN amount
            WHEN type = 'income' THEN amount
            ELSE -amount END AS amt
        FROM transactions
        WHERE (account_id = ?1 OR to_account_id = ?1) AND $cond
        ORDER BY occurred_at''', [accountId])) {
      out.add(Flow(DateTime.fromMillisecondsSinceEpoch(r['occurred_at'] as int), r['amt'] as int));
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// Balances reported for [accountId], as the change each one made.
  List<Flow> reportedSteps(String accountId) {
    final out = <Flow>[];
    var prev = 0;
    for (final r in _db.select(
        "SELECT at, value FROM balance_snapshots WHERE account_id = ? AND kind = 'balance' ORDER BY at, id",
        [accountId])) {
      final v = r['value'] as int;
      out.add(Flow(DateTime.fromMillisecondsSinceEpoch(r['at'] as int), v - prev));
      prev = v;
    }
    return out;
  }

  /// The investment a payee's money goes into, once you've said so.
  String? investRule(String merchantKey) {
    if (merchantKey.isEmpty) return null;
    final r = _db.select(
        'SELECT i.account_id FROM invest_rules i JOIN accounts a ON a.id = i.account_id '
        'WHERE i.merchant = ?', [merchantKey]);
    return r.isEmpty ? null : r.first['account_id'] as String;
  }

  void learnInvestRule(String merchantKey, String accountId) {
    if (merchantKey.isEmpty) return;
    _db.execute(
        'INSERT INTO invest_rules (merchant, account_id) VALUES (?, ?) '
        'ON CONFLICT (merchant) DO UPDATE SET account_id = excluded.account_id',
        [merchantKey, accountId]);
  }

  /// Numbers you said aren't yours.
  List<String> notMineNumbers() => [
        for (final r in _db.select(
            'SELECT number FROM account_numbers WHERE account_id IS NULL ORDER BY number'))
          r['number'] as String,
      ];

  /// "It's mine after all": the number is read again, and so is every
  /// message (the full re-read happens on the next sync).
  void undoNotMine(String number) {
    _db.execute('DELETE FROM account_numbers WHERE number = ? AND account_id IS NULL', [number]);
    _db.execute("DELETE FROM model_checks WHERE cls = 'not_my_account'");
    setMeta('sms_history', '');
    _changed();
  }

  /// The bank of an account found by number alone, learned from a later
  /// message ("Bank account ••7145" becomes "India Post Payments Bank ••7145").
  void learnInstitution(String id, String bank) {
    final a = account(id);
    if (a == null || a.institution.isNotEmpty || bank.isEmpty) return;
    final rename = a.name.startsWith('Bank account') || a.name.startsWith('Credit card');
    _db.execute('UPDATE accounts SET institution = ?, name = ? WHERE id = ?', [
      bank,
      rename ? (a.last4.isEmpty ? bank : '$bank ••${a.last4}') : a.name,
      id,
    ]);
    _changed();
  }

  /// "This is mine."
  void confirmAccount(String id) {
    _db.execute('UPDATE accounts SET confirmed = 1, archived = 0 WHERE id = ?', [id]);
    _changed();
  }

  /// "Not mine": the account, its captured transactions and balances go,
  /// and its number is never turned into an account again. Manual
  /// transactions you added to it are kept, without an account... so we
  /// refuse instead when there are any.
  bool rejectAccount(String id) {
    final a = account(id);
    if (a == null) return false;
    final manual = _db.select(
        "SELECT 1 FROM transactions WHERE (account_id = ? OR to_account_id = ?) AND source = 'manual' LIMIT 1",
        [id, id]);
    if (manual.isNotEmpty) return false;
    batch(() {
      for (final t in _db
          .select('SELECT * FROM transactions WHERE account_id = ? OR to_account_id = ?', [id, id])
          .map(Txn.fromRow)) {
        recordModelCheck(t, state: 2, cls: 'not_my_account');
        _db.execute('DELETE FROM transactions WHERE id = ?', [t.id]);
      }
      _db.execute('DELETE FROM balance_snapshots WHERE account_id = ?', [id]);
      _db.execute('DELETE FROM accounts WHERE id = ?', [id]);
      if (a.last4.isNotEmpty) {
        _db.execute(
            'INSERT OR REPLACE INTO account_numbers (number, account_id) VALUES (?, NULL)', [a.last4]);
      }
    });
    _changed();
    return true;
  }

  /// "Same as": [fromId]'s transactions and balances move to [intoId], and
  /// its number points there from now on.
  void mergeAccount(String fromId, String intoId) {
    final a = account(fromId);
    if (a == null || fromId == intoId) return;
    batch(() {
      _db.execute('UPDATE transactions SET account_id = ? WHERE account_id = ?', [intoId, fromId]);
      _db.execute('UPDATE transactions SET to_account_id = ? WHERE to_account_id = ?', [intoId, fromId]);
      _db.execute('UPDATE balance_snapshots SET account_id = ? WHERE account_id = ?', [intoId, fromId]);
      _db.execute('DELETE FROM accounts WHERE id = ?', [fromId]);
      if (a.last4.isNotEmpty) {
        _db.execute('INSERT OR REPLACE INTO account_numbers (number, account_id) VALUES (?, ?)',
            [a.last4, intoId]);
      }
      _db.execute('UPDATE accounts SET confirmed = 1, archived = 0 WHERE id = ?', [intoId]);
    });
    _changed();
  }

  /// Captured transactions with their message and sender, for re-reading.
  List<(Txn, String)> capturedWithSender() => [
        for (final r in _db.select('''
          SELECT t.*, COALESCE(c.sender, '') AS snd FROM transactions t
          LEFT JOIN model_checks c ON c.txn_id = t.id
          WHERE t.source <> 'manual' AND t.raw <> '' AND t.type <> 'transfer'
            AND instr(t.source_key, '#') = 0'''))
          (Txn.fromRow(r), r['snd'] as String),
      ];

  /// Undo for the first "Not mine", which removed every transaction on the
  /// account, even ones only guessed onto it: forget those removals so the
  /// messages can be read again (with today's rules).
  int forgetNotMineRemovals() {
    final n = _db.select(
        "SELECT count(*) AS n FROM model_checks WHERE cls = 'not_my_account'").first['n'] as int;
    _db.execute("DELETE FROM model_checks WHERE cls = 'not_my_account'");
    return n;
  }

  /// The database layout version (newer KatGaya, higher number).
  int get schemaVersion => _db.userVersion;

  /// Writes an encrypted copy of everything to [path] (a new file), locked
  /// with [passphrase]: tables, indexes and all rows, in one transaction so
  /// the copy is never half-written.
  void writeEncryptedCopy(String path, String passphrase) {
    _db.execute('ATTACH DATABASE ? AS bak KEY ?', [path, passphrase]);
    try {
      _db.execute('BEGIN');
      try {
        final items = _db.select(
            "SELECT type, name, sql FROM main.sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' "
            "ORDER BY CASE type WHEN 'table' THEN 0 ELSE 1 END");
        final head = RegExp(r'^\s*CREATE\s+(TABLE|UNIQUE\s+INDEX|INDEX|TRIGGER|VIEW)\s+(IF\s+NOT\s+EXISTS\s+)?',
            caseSensitive: false);
        for (final r in items) {
          final sql = r['sql'] as String;
          final m = head.firstMatch(sql)!;
          _db.execute('${sql.substring(0, m.end)}bak.${sql.substring(m.end)}');
        }
        for (final r in items.where((r) => r['type'] == 'table')) {
          final n = (r['name'] as String).replaceAll('"', '""');
          _db.execute('INSERT INTO bak."$n" SELECT * FROM main."$n"');
        }
        _db.execute('PRAGMA bak.user_version = ${_db.userVersion}');
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      _db.execute('DETACH DATABASE bak');
    }
  }

  /// Replaces everything with the copy at [path] (made by
  /// [writeEncryptedCopy] and brought up to this version), all at once:
  /// if anything fails, nothing changes. Settings whose keys start with one
  /// of [keepMeta] stay as they are on this phone.
  void replaceAllFrom(String path, String passphrase, {List<String> keepMeta = const []}) {
    _db.execute('ATTACH DATABASE ? AS bak KEY ?', [path, passphrase]);
    _db.execute('PRAGMA foreign_keys = OFF');
    try {
      _db.execute('BEGIN');
      try {
        final kept = [
          for (final r in _db.select('SELECT key, value FROM main.meta'))
            if (keepMeta.any((k) => (r['key'] as String).startsWith(k))) (r['key'] as String, r['value'] as String),
        ];
        final theirs = {
          for (final r in _db.select("SELECT name FROM bak.sqlite_master WHERE type = 'table'")) r['name'] as String,
        };
        for (final r in _db.select(
            "SELECT name FROM main.sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")) {
          final name = r['name'] as String;
          final n = name.replaceAll('"', '""');
          _db.execute('DELETE FROM main."$n"');
          if (!theirs.contains(name)) continue;
          final mine = [for (final c in _db.select('PRAGMA main.table_info("$n")')) c['name'] as String];
          final have = {for (final c in _db.select('PRAGMA bak.table_info("$n")')) c['name'] as String};
          final cols = mine.where(have.contains).map((c) => '"${c.replaceAll('"', '""')}"').join(', ');
          if (cols.isNotEmpty) _db.execute('INSERT INTO main."$n" ($cols) SELECT $cols FROM bak."$n"');
        }
        for (final (k, v) in kept) {
          _db.execute('INSERT OR REPLACE INTO main.meta (key, value) VALUES (?, ?)', [k, v]);
        }
        if (_db.select('PRAGMA main.foreign_key_check').isNotEmpty) {
          throw StateError('The backup\'s records don\'t fit together.');
        }
        _db.execute('COMMIT');
      } catch (_) {
        _db.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      _db.execute('PRAGMA foreign_keys = ON');
      _db.execute('DETACH DATABASE bak');
    }
    _changed();
  }

  /// Writes an unencrypted copy of every table to [path], for debugging
  /// over USB (see CaptureService._debugExport). The live database stays
  /// encrypted.
  void exportPlainCopy(String path) {
    _db.execute("ATTACH DATABASE ? AS plain KEY ''", [path]);
    try {
      final tables = _db.select(
          "SELECT name FROM main.sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'");
      for (final t in tables) {
        final n = t['name'] as String;
        _db.execute('CREATE TABLE plain."$n" AS SELECT * FROM main."$n"');
      }
    } finally {
      _db.execute('DETACH DATABASE plain');
    }
  }

  static const unsortedId = 'unsorted';

  /// Where payments wait when no message says which account they used.
  /// Archived, so it's never in account lists, pickers or balances; its
  /// name shows on those transactions so you can pick the right account.
  Account unsortedAccount() {
    _db.execute('''
      INSERT OR IGNORE INTO accounts (id, kind, name, institution, last4, opening_balance,
                                      credit_limit, archived, created_at, auto, confirmed)
      VALUES (?, 'bank', 'Account not known', '', '', 0, 0, 1, 0, 0, 1)''', [unsortedId]);
    return account(unsortedId)!;
  }

  Set<String> autoAccountIds() =>
      {for (final r in _db.select('SELECT id FROM accounts WHERE auto = 1')) r['id'] as String};

  void deleteAccountAndSnapshots(String id) {
    _db.execute('DELETE FROM balance_snapshots WHERE account_id = ?', [id]);
    _db.execute('DELETE FROM accounts WHERE id = ?', [id]);
    _changed();
  }

  /// Accounts KatGaya invented that no longer have anything on them.
  int removeEmptyAutoAccounts() {
    final ids = _db.select('''
      SELECT id FROM accounts a WHERE auto = 1 AND confirmed = 0
        AND NOT EXISTS (SELECT 1 FROM transactions t WHERE t.account_id = a.id OR t.to_account_id = a.id)
        AND NOT EXISTS (SELECT 1 FROM balance_snapshots s WHERE s.account_id = a.id)''');
    for (final r in ids) {
      _db.execute('DELETE FROM accounts WHERE id = ?', [r['id']]);
    }
    if (ids.isNotEmpty) _changed();
    return ids.length;
  }

  /// Accounts KatGaya made itself from a message (you may rename them).
  void markAutoCreated(String accountId) =>
      _db.execute('UPDATE accounts SET auto = 1 WHERE id = ?', [accountId]);

  int newCount() => _db
      .select('SELECT count(*) AS n FROM transactions WHERE is_new = 1')
      .first['n'] as int;

  List<Txn> newTransactions() => _db
      .select('SELECT * FROM transactions WHERE is_new = 1 ORDER BY occurred_at DESC')
      .map(Txn.fromRow)
      .toList();

  /// Review holds this month only: older ones leave it. Returns how many.
  int settleBefore(DateTime monthStart) {
    _db.execute('UPDATE transactions SET is_new = 0 WHERE is_new = 1 AND occurred_at < ?',
        [monthStart.millisecondsSinceEpoch]);
    final n = _db.updatedRows;
    if (n > 0) _changed();
    return n;
  }

  void markReviewed(Iterable<String> ids) {
    for (final id in ids) {
      _db.execute('UPDATE transactions SET is_new = 0 WHERE id = ?', [id]);
    }
    _changed();
  }

  // ---- Learned categories -------------------------------------------------

  String? learnedCategory(String merchantKey) {
    if (merchantKey.isEmpty) return null;
    final r = _db.select(
        'SELECT category_id FROM merchant_rules WHERE merchant = ?', [merchantKey]);
    return r.isEmpty ? null : r.first['category_id'] as String;
  }

  void learnCategory(String merchantKey, String categoryId) {
    if (merchantKey.isEmpty) return;
    _db.execute(
        'INSERT INTO merchant_rules (merchant, category_id) VALUES (?, ?) '
        'ON CONFLICT (merchant) DO UPDATE SET category_id = excluded.category_id',
        [merchantKey, categoryId]);
  }

  // ---- Settings stored in the encrypted database --------------------------

  String? meta(String key) {
    final r = _db.select('SELECT value FROM meta WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  /// [notify]: screens showing it should refresh.
  void setMeta(String key, String value, {bool notify = false}) {
    _db.execute(
        'INSERT INTO meta (key, value) VALUES (?, ?) '
        'ON CONFLICT (key) DO UPDATE SET value = excluded.value',
        [key, value]);
    if (notify) _changed();
  }

  void deleteMeta(List<String> keys) {
    for (final k in keys) {
      _db.execute('DELETE FROM meta WHERE key = ?', [k]);
    }
    _changed();
  }

  void deleteTxn(String id) {
    _db.execute('DELETE FROM transactions WHERE id = ?', [id]);
    _changed();
  }

  /// Spending and income between [from] (inclusive) and [to] (exclusive).
  /// Transfers between your own accounts are not counted.
  MonthTotals totals(DateTime from, DateTime to) {
    final r = _db.select('''
      SELECT
        -- A refund takes its purchase back out of spending; it isn't income.
        COALESCE(SUM(CASE WHEN type = 'expense' AND COALESCE(category_id, '') <> 'investment'
                          THEN amount
                          WHEN type = 'income' AND category_id = 'refund' THEN -amount END), 0) AS spent,
        COALESCE(SUM(CASE
            WHEN type = 'expense' AND category_id = 'investment' THEN amount
            -- Money moved into an investment counts as invested; taken out, less.
            WHEN type = 'transfer' AND to_account_id IN (SELECT id FROM accounts WHERE deposit = 1)
                 AND account_id NOT IN (SELECT id FROM accounts WHERE deposit = 1) THEN amount
            WHEN type = 'transfer' AND account_id IN (SELECT id FROM accounts WHERE deposit = 1)
                 AND to_account_id NOT IN (SELECT id FROM accounts WHERE deposit = 1) THEN -amount
            END), 0) AS invested,
        COALESCE(SUM(CASE WHEN type = 'income' AND COALESCE(category_id, '') NOT IN ('from_people', 'refund')
                          THEN amount END), 0) AS income,
        COALESCE(SUM(CASE WHEN type = 'income' AND category_id = 'from_people'
                          THEN amount END), 0) AS people
      FROM transactions WHERE occurred_at >= ? AND occurred_at < ?
    ''', [from.millisecondsSinceEpoch, to.millisecondsSinceEpoch]).first;
    return MonthTotals(
        spent: r['spent'] as int,
        income: r['income'] as int,
        invested: r['invested'] as int,
        fromPeople: r['people'] as int);
  }
}
