import 'dart:io';
import 'dart:async';

import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../data/repository.dart';
import '../ai/model_review.dart';
import '../import/statement_import.dart';
import '../plans/matching.dart';
import 'gaps.dart';
import 'ingest.dart';
import 'deposit_booking.dart';

class CaptureStatus {
  const CaptureStatus({
    this.smsGranted = false,
    this.smsBlocked = false,
    this.notificationAccess = false,
    this.batteryFree = true,
    this.backgroundRestricted = false,
    this.pickedApps = const [],
    this.sdk = 0,
  });

  final bool smsGranted;

  /// Refused earlier ("Don't allow" twice): Android won't ask again, so it
  /// must be allowed from App info.
  final bool smsBlocked;
  final bool notificationAccess;

  /// Android's battery saving leaves the app alone.
  final bool batteryFree;

  /// Set to "Restricted" in App battery usage.
  final bool backgroundRestricted;

  /// The notification reader could be stopped while the app is closed.
  bool get readerAtRisk => notificationAccess && (!batteryFree || backgroundRestricted);
  final List<String> pickedApps;
  final int sdk;

  factory CaptureStatus.fromMap(Map<Object?, Object?> m) => CaptureStatus(
        smsGranted: m['smsGranted'] == true,
        smsBlocked: m['smsBlocked'] == true,
        notificationAccess: m['notificationAccess'] == true,
        batteryFree: m['batteryFree'] != false,
        backgroundRestricted: m['backgroundRestricted'] == true,
        pickedApps: [for (final a in (m['pickedApps'] as List? ?? const [])) a as String],
        sdk: (m['sdk'] as int?) ?? 0,
      );
}

class InstalledApp {
  const InstalledApp(this.package, this.label);
  final String package;
  final String label;
}

/// Payment and bank apps suggested first in the app picker.
const suggestedAppHints = [
  'com.google.android.apps.nbu.paisa', 'com.phonepe', 'net.one97.paytm',
  'in.org.npci.upiapp', 'com.dreamplug', 'in.amazon.mShop', 'com.mobikwik',
  'com.freecharge', 'money.jupiter', 'com.epifi', 'com.csam.icici', 'com.snapwork.hdfc',
  'com.hdfcbank', 'com.sbi', 'com.axis', 'com.msf.kbank', 'com.kotak', 'com.infrasofttech',
  'com.idfcfirstbank', 'com.yesbank', 'com.bankofbaroda', 'com.fss', 'com.unionbank',
  'com.canarabank', 'com.lcode.smartz', 'com.onecard', 'com.sliceit',
];

bool isSuggestedApp(String package) =>
    suggestedAppHints.any((h) => package.startsWith(h));

/// Reads SMS and captured notifications and files them into the database.
/// Only runs while the app is unlocked (the database is encrypted).
class CaptureController extends ChangeNotifier {
  CaptureController._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _onChanged();
    });
  }

  static final instance = CaptureController._();
  static const _channel = MethodChannel('katgaya/capture');

  /// First setup reads this far back.
  /// Bumped when every SMS on the phone should be read once more (dupes
  /// are skipped), e.g. to pick up history and balance-only messages.
  // Bumped when the rules learn to read more: every SMS is read again
  // (already-added ones are skipped).
  static const _historyVersion = '4';

  CaptureStatus status = const CaptureStatus();
  Repository? _repo;
  bool syncing = false;
  Timer? _debounce;

  /// Set when the app unlocks, cleared when it locks.
  void attach(Repository? repo) {
    _repo = repo;
    _channel.invokeMethod('watch', {'on': repo != null}).catchError((_) {});
  }

  void _onChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => sync());
  }

  Future<CaptureStatus> refreshStatus() async {
    try {
      final m = await _channel.invokeMapMethod<Object?, Object?>('status');
      status = CaptureStatus.fromMap(m ?? const {});
    } on MissingPluginException {
      status = const CaptureStatus();
    } on PlatformException {
      status = const CaptureStatus();
    }
    notifyListeners();
    return status;
  }

  bool smsEnabled(Repository repo) =>
      status.smsGranted && repo.meta('sms_enabled') != '0';

  void setSmsEnabled(Repository repo, bool on) {
    repo.setMeta('sms_enabled', on ? '1' : '0');
    notifyListeners();
  }

  Future<bool> requestSms() async {
    final ok = await _channel.invokeMethod<bool>('requestSms') ?? false;
    await refreshStatus();
    return ok;
  }

  Future<void> requestBatteryFree() => _channel.invokeMethod('requestBatteryFree');
  Future<void> openNotificationAccess() => _channel.invokeMethod('openNotificationAccess');
  Future<void> openAppInfo() => _channel.invokeMethod('openAppInfo');

  Future<List<InstalledApp>> installedApps() async {
    final list = await _channel.invokeListMethod<Object?>('installedApps') ?? const [];
    return [
      for (final e in list)
        if (e is Map) InstalledApp(e['package'] as String, e['label'] as String),
    ];
  }

  Future<void> setPickedApps(List<String> apps) async {
    await _channel.invokeMethod('setPickedApps', {'apps': apps});
    await refreshStatus();
  }

  /// Debugging over USB: if someone with adb placed a request file in the
  /// app's external folder, write a plain copy of the database next to it
  /// (only after you unlocked with your PIN). Removed again over adb.
  Future<void> _debugExport(Repository repo) async {
    // Only in the dev app: the one you keep never copies your data out.
    if (appFlavor != 'dev') return;
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return;
      // PDFs placed over adb in debug-pdf/: their text as this phone reads
      // it, next to them (to teach the readers a document's layout).
      final pdfs = Directory('${dir.path}/debug-pdf');
      if (pdfs.existsSync()) {
        for (final f in pdfs.listSync().whereType<File>().where((f) => f.path.endsWith('.pdf'))) {
          final r = await const MethodChannel('katgaya/files')
              .invokeMapMethod<String, Object?>('pdfText', {'bytes': f.readAsBytesSync(), 'password': ''});
          File('${f.path}.txt').writeAsStringSync('${r?['text'] ?? r?['error']}');
          f.deleteSync();
        }
        debugPrint('KG: debug pdf text written');
      }
      final req = File('${dir.path}/debug-export-request');
      if (!req.existsSync()) return;
      req.deleteSync();
      final out = File('${dir.path}/debug.db');
      if (out.existsSync()) out.deleteSync();
      repo.exportPlainCopy(out.path);
      debugPrint('KG: debug copy written');
    } catch (e) {
      debugPrint('KG: debug copy failed: $e');
    }
  }

  /// Clean-ups that run once after an update changed the rules.
  void _oneTimeFixes(Repository repo, Ingestor ingestor) {
    final now = DateTime.now();
    final settled = repo.settleBefore(DateTime(now.year, now.month));
    if (settled > 0) debugPrint('KG: $settled from before this month left Review');

    if (repo.meta('statement_dedupe') != '1') {
      final n = ingestor.removeStatementDuplicates();
      debugPrint('KG: removed $n statement lines you already had');
      repo.setMeta('statement_dedupe', '1');
    }
    final sorted = ingestor.resortUnknown();
    if (sorted > 0) debugPrint('KG: sorted $sorted payments onto their account');
    // Payments for an FD that were filed as spending or a card bill (also
    // for FDs you add later, after their payment came in).
    final funded = linkDepositPayments(repo);
    if (funded > 0) debugPrint('KG: moved $funded payments into their FD');
    if (repo.meta('recheck_v4') != '1') {
      final (removed, retitled) = ingestor.recheckExisting();
      debugPrint('KG: recheck removed $removed, retitled $retitled');
      repo.setMeta('recheck_v4', '1');
    }
    if (repo.meta('numberless_accounts') != '1') {
      debugPrint('KG: removed ${ingestor.removeNumberlessAccounts()} accounts with no number');
      repo.setMeta('numberless_accounts', '1');
    }
    if (repo.meta('own_accounts') != '1') {
      final (moved, removed) = ingestor.reassignAccounts();
      debugPrint('KG: moved $moved to your own account, removed $removed accounts');
      repo.setMeta('own_accounts', '1');
    }
    if (repo.meta('fallback_fix_v1') != '1') {
      debugPrint('KG: fallback fix removed ${ingestor.undoFirstFallback()} accounts');
      repo.setMeta('fallback_fix_v1', '1');
    }
    if (repo.meta('old_ai_finds') != '1') {
      debugPrint('KG: ${ingestor.settleOldAiFinds()} old AI finds left Review');
      repo.setMeta('old_ai_finds', '1');
    }
    if (repo.meta('import_fix_v1') != '1') {
      debugPrint('KG: ${repairImports(repo)} imported lines made transfers');
      repo.setMeta('import_fix_v1', '1');
    }
    if (repo.meta('email_day_dupes_v2') != '1') {
      final n = ingestor.removeEmailDayDuplicates();
      repo.setMeta('email_day_dupes_v2', '1');
      if (n > 0) debugPrint('KG: removed $n email payments you already had from a mini statement');
    }
    if (repo.meta('bank_fee_fix_v1') != '1') {
      final n = fixBankFees(repo);
      repo.setMeta('bank_fee_fix_v1', '1');
      if (n > 0) debugPrint('KG: $n bank fees taken out of Insurance');
    }
    if (repo.meta('ai_invest_fix_v1') != '1') {
      debugPrint('KG: ${fixAiInvestments(repo)} payments taken out of Investments');
      repo.setMeta('ai_invest_fix_v1', '1');
    }
    // Spending the messages missed, from the bank's balance reports.
    final (gaps, gone) = GapFinder(repo).run();
    if (gaps + gone > 0) debugPrint('KG: gaps $gaps added or changed, $gone removed');
  }

  /// Reads everything new and adds it. Returns how many transactions were
  /// added (0 when locked or nothing new).
  Future<int> sync() async {
    final repo = _repo;
    if (repo == null || syncing) return 0;
    syncing = true;
    notifyListeners();
    try {
      await refreshStatus();
      final messages = <CapturedMessage>[];

      // After an update with smarter rules: read unreviewed captures again.
      if (repo.meta('rescan') == '1') {
        repo.batch(() {
          for (final r in repo.takeUnreviewedCaptures()) {
            final parts = r.raw.split('\n\n');
            // SMS come back from the inbox; notifications only live here.
            final notes = r.source == TxSource.notification ? parts : parts.skip(1);
            for (final text in notes) {
              if (text.trim().isEmpty) continue;
              messages.add(CapturedMessage(
                key: 'n:redo:${text.hashCode}:${r.at.millisecondsSinceEpoch ~/ 3600000}',
                source: TxSource.notification,
                sender: '',
                text: text,
                time: r.at,
              ));
            }
          }
          repo.setMeta('sms_last_id', '0');
          repo.setMeta('rescan', '0');
        });
      }

      // Notifications waiting in the encrypted queue.
      final queued = await _channel.invokeListMethod<Object?>('drainNotifications') ?? const [];
      for (final e in queued) {
        if (e is! Map) continue;
        final pkg = e['package'] as String? ?? '';
        final title = e['title'] as String? ?? '';
        final text = e['text'] as String? ?? '';
        final time = DateTime.fromMillisecondsSinceEpoch((e['time'] as int?) ?? 0);
        final body = '$title. $text';
        messages.add(CapturedMessage(
          // Apps repost the same notification; one per text per hour.
          key: 'n:$pkg:${body.hashCode}:${time.millisecondsSinceEpoch ~/ 3600000}',
          source: TxSource.notification,
          sender: pkg,
          text: body,
          time: time,
        ));
      }

      // The first "Not mine" removed real transactions that were only
      // guessed onto that account: forget that, and read all SMS again.
      if (repo.meta('restore_not_mine') != '1') {
        final n = repo.forgetNotMineRemovals();
        if (n > 0) repo.setMeta('sms_history', '');
        debugPrint('KG: restoring $n removed messages');
        repo.setMeta('restore_not_mine', '1');
      }

      // New SMS since last time (all of them on the first run).
      final fullRead = repo.meta('sms_history') != _historyVersion;
      var lastId = fullRead ? 0 : int.tryParse(repo.meta('sms_last_id') ?? '') ?? 0;
      if (smsEnabled(repo)) {
        // Everything on the phone, however old.
        const since = 0;
        while (true) {
          final batch = await _channel.invokeListMethod<Object?>(
                  'readSms', {'afterId': lastId, 'sinceMs': since, 'limit': 500}) ??
              const [];
          for (final e in batch) {
            if (e is! Map) continue;
            final id = (e['id'] as num).toInt();
            if (id > lastId) lastId = id;
            messages.add(CapturedMessage(
              key: 's:$id',
              source: TxSource.sms,
              sender: e['address'] as String? ?? '',
              text: e['body'] as String? ?? '',
              time: DateTime.fromMillisecondsSinceEpoch((e['date'] as num).toInt()),
            ));
          }
          if (batch.length < 500) break;
        }
      }

      final ingestor = Ingestor(repo);
      // One-time fixes run even when no new message arrived.
      if (messages.isEmpty) {
        _oneTimeFixes(repo, ingestor);
        await _debugExport(repo);
        return 0;
      }
      // Oldest first, so balances and transfers line up in time order.
      messages.sort((a, b) => a.time.compareTo(b.time));
      final added = ingestor.ingestAll(messages);
      _oneTimeFixes(repo, ingestor);
      repo.setMeta('sms_last_id', '$lastId');
      if (smsEnabled(repo)) repo.setMeta('sms_history', _historyVersion);
      await _debugExport(repo);
      return added;
    } on MissingPluginException {
      return 0;
    } catch (e, s) {
      debugPrint('Capture failed: $e\n$s');
      return 0;
    } finally {
      syncing = false;
      notifyListeners();
      // Then let the on-device model re-read what the rules found.
      unawaited(ModelReviewer.instance.run(repo));
    }
  }

}
