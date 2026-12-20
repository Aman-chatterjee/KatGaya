import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../core/phone_files.dart';
import '../data/repository.dart';

/// Backup files: everything in KatGaya, encrypted with a key made from your
/// app PIN, so the file is useless without it and can be restored on a new
/// phone.
///
/// File layout: "KGBK" · format (1 byte) · PBKDF2 iterations (4 bytes) ·
/// salt (16) · made at (8, ms since 1970) · the encrypted database.
/// Email passwords are not in it (they stay in this phone's key store).
class BackupFormat {
  static const magic = [0x4B, 0x47, 0x42, 0x4B]; // KGBK
  static const version = 1;
  static const headerSize = 4 + 1 + 4 + 16 + 8;
  static const iterations = 600000;
  static const extension = 'kgbackup';
  static const mime = 'application/octet-stream';

  static Uint8List header(Uint8List salt, int iterations, DateTime madeAt) {
    final b = ByteData(headerSize);
    for (var i = 0; i < 4; i++) {
      b.setUint8(i, magic[i]);
    }
    b.setUint8(4, version);
    b.setUint32(5, iterations);
    for (var i = 0; i < 16; i++) {
      b.setUint8(9 + i, salt[i]);
    }
    b.setInt64(25, madeAt.millisecondsSinceEpoch);
    return b.buffer.asUint8List();
  }

  /// The header of [file], or null if it isn't a KatGaya backup.
  static ({int iterations, Uint8List salt, DateTime madeAt})? read(Uint8List file) {
    if (file.length < headerSize + 512) return null;
    for (var i = 0; i < 4; i++) {
      if (file[i] != magic[i]) return null;
    }
    if (file[4] != version) return null;
    final b = ByteData.sublistView(file);
    final iterations = b.getUint32(5);
    if (iterations < 1 || iterations > 10000000) return null;
    return (
      iterations: iterations,
      salt: Uint8List.fromList(file.sublist(9, 25)),
      madeAt: DateTime.fromMillisecondsSinceEpoch(b.getInt64(25)),
    );
  }
}

/// Turns a PIN into a backup key (on Android's side, off the UI thread).
typedef KeyMaker = Future<String> Function(String pin, Uint8List salt, int iterations);

Future<String> _androidKey(String pin, Uint8List salt, int iterations) async =>
    (await const MethodChannel('katgaya/vault')
        .invokeMethod<String>('backupKey', {'pin': pin, 'salt': salt, 'iterations': iterations}))!;

Future<String> _appTemp() async => (await getTemporaryDirectory()).path;

/// What a backup file holds.
class BackupContents {
  const BackupContents(this.madeAt, this.transactions, this.accounts);
  final DateTime madeAt;
  final int transactions;
  final int accounts;
}

class BackupError implements Exception {
  const BackupError(this.message);
  final String message;
  @override
  String toString() => message;
}

class WrongBackupPin implements Exception {
  const WrongBackupPin();
}

class Backup {
  Backup({KeyMaker? keyMaker, Future<String> Function()? tempDir, this.files = const PhoneFiles(),
      this.iterations = BackupFormat.iterations})
      : _key = keyMaker ?? _androidKey,
        _tempDir = tempDir ?? _appTemp;

  static final instance = Backup();

  final KeyMaker _key;
  final Future<String> Function() _tempDir;
  final PhoneFiles files;

  /// PBKDF2 rounds for new backups (fewer only in tests).
  final int iterations;

  // Settings, in the encrypted database. All start with "backup_", which a
  // restore keeps as they are on this phone.
  static const _folder = 'backup_folder', _folderName = 'backup_folder_name';
  static const _keyHex = 'backup_key', _salt = 'backup_salt', _iter = 'backup_iter';
  static const _last = 'backup_last', _lastName = 'backup_last_name', _state = 'backup_state';
  static const keepOnRestore = ['backup_'];
  static const every = Duration(days: 7);

  bool isOn(Repository repo) => repo.meta(_folder) != null && repo.meta(_keyHex) != null;
  String? folderName(Repository repo) => repo.meta(_folderName);
  String? lastName(Repository repo) => repo.meta(_lastName);
  DateTime? last(Repository repo) {
    final v = int.tryParse(repo.meta(_last) ?? '');
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  /// Why the last automatic backup failed, if it did.
  String? problem(Repository repo) {
    final s = repo.meta(_state) ?? '';
    return s.isEmpty ? null : s;
  }

  /// Makes the backup key from [pin] (already checked by the caller) with a
  /// new salt. Old backup files keep the PIN they were made with.
  Future<void> setPin(Repository repo, String pin) async {
    final salt = Uint8List.fromList(List.generate(16, (_) => Random.secure().nextInt(256)));
    final key = await _key(pin, salt, iterations);
    repo.setMeta(_salt, _hex(salt));
    repo.setMeta(_iter, '$iterations');
    repo.setMeta(_keyHex, key, notify: true);
  }

  void setFolder(Repository repo, String folder, String name) {
    repo.setMeta(_folder, folder);
    repo.setMeta(_folderName, name, notify: true);
  }

  void turnOff(Repository repo) {
    repo.deleteMeta([_folder, _folderName, _keyHex, _salt, _iter, _state]);
  }

  /// The backup file's bytes, as of [now].
  Future<Uint8List> makeFile(Repository repo, DateTime now) async {
    final key = repo.meta(_keyHex);
    final salt = repo.meta(_salt);
    final iter = int.tryParse(repo.meta(_iter) ?? '');
    if (key == null || salt == null || iter == null) throw const BackupError('Backups aren\'t set up.');
    final path = '${await _tempDir()}/kg_backup_${now.microsecondsSinceEpoch}.db';
    try {
      repo.writeEncryptedCopy(path, key);
      final db = await File(path).readAsBytes();
      return Uint8List.fromList([...BackupFormat.header(_unhex(salt), iter, now), ...db]);
    } finally {
      for (final f in [path, '$path-journal', '$path-wal']) {
        final file = File(f);
        if (file.existsSync()) file.deleteSync();
      }
    }
  }

  static String fileName(DateTime now) =>
      'KatGaya_backup_${DateFormat('yyyy-MM-dd_HHmm').format(now)}.${BackupFormat.extension}';

  /// Backs up into the chosen folder now. Returns the file's name.
  Future<String> run(Repository repo, {DateTime? now}) async {
    final at = now ?? DateTime.now();
    final folder = repo.meta(_folder);
    if (folder == null) throw const BackupError('Pick a folder for backups first.');
    try {
      final bytes = await makeFile(repo, at);
      final name = await files.writeInFolder(folder, fileName(at), BackupFormat.mime, bytes);
      repo.setMeta(_last, '${at.millisecondsSinceEpoch}');
      repo.setMeta(_lastName, name);
      repo.setMeta(_state, '', notify: true);
      return name;
    } on PhoneFileError catch (e) {
      final why = e.folderGone
          ? 'KatGaya may no longer write to the backup folder. Pick it again.'
          : 'Couldn\'t write the backup: ${e.reason}';
      repo.setMeta(_state, why, notify: true);
      throw BackupError(why);
    } on BackupError catch (e) {
      repo.setMeta(_state, e.message, notify: true);
      rethrow;
    } catch (e) {
      final why = 'Couldn\'t make the backup: $e';
      repo.setMeta(_state, why, notify: true);
      throw BackupError(why);
    }
  }

  /// The weekly backup, when the app is unlocked: only if it's on and a
  /// week has passed. Never throws; a failure shows on the Backup screen.
  Future<bool> runIfDue(Repository repo, {DateTime? now}) async {
    if (!isOn(repo)) return false;
    final at = now ?? DateTime.now();
    final was = last(repo);
    if (was != null && at.difference(was) < every) return false;
    try {
      await run(repo, now: at);
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---- Restore ------------------------------------------------------------

  /// Opens [file] with [pin]: what it holds, and a ready copy to restore
  /// from (the caller hands it to [restore], or [discard]s it).
  Future<(BackupContents, RestoreCopy)> open(Repository repo, Uint8List file, String pin) async {
    final head = BackupFormat.read(file);
    if (head == null) throw const BackupError('This isn\'t a KatGaya backup file.');
    final key = await _key(pin, head.salt, head.iterations);
    final path = '${await _tempDir()}/kg_restore_${DateTime.now().microsecondsSinceEpoch}.db';
    await File(path).writeAsBytes(file.sublist(BackupFormat.headerSize), flush: true);
    final copy = RestoreCopy(path, key);
    try {
      final db = sqlite3.open(path);
      try {
        db.execute("PRAGMA key = '$key'");
        try {
          db.select('SELECT count(*) FROM sqlite_master');
        } on SqliteException {
          throw const WrongBackupPin();
        }
        if (db.userVersion > repo.schemaVersion) {
          throw const BackupError('This backup was made by a newer KatGaya. Update the app first.');
        }
        // Bring an older backup up to this version, as an update would.
        final r = Repository(db);
        final txns = db.select('SELECT count(*) AS n FROM transactions').first['n'] as int;
        final accounts = db.select('SELECT count(*) AS n FROM accounts WHERE archived = 0').first['n'] as int;
        r.close();
        return (BackupContents(head.madeAt, txns, accounts), copy);
      } catch (_) {
        db.close();
        rethrow;
      }
    } catch (_) {
      copy.discard();
      rethrow;
    }
  }

  /// Replaces everything in [repo] with [copy]. This phone's backup
  /// settings stay.
  void restore(Repository repo, RestoreCopy copy) {
    try {
      repo.replaceAllFrom(copy.path, copy.key, keepMeta: keepOnRestore);
    } finally {
      copy.discard();
    }
  }

  static String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  static Uint8List _unhex(String s) =>
      Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
}

/// A backup opened and checked, waiting in the app's private storage
/// (still encrypted).
class RestoreCopy {
  RestoreCopy(this.path, this.key);
  final String path;
  final String key;

  void discard() {
    for (final f in [path, '$path-journal', '$path-wal']) {
      final file = File(f);
      if (file.existsSync()) file.deleteSync();
    }
  }
}
