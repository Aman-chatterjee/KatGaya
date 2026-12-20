import 'package:material_ui/material_ui.dart';
import '../widgets/dialogs.dart';

import '../../capture/capture_service.dart';
import '../scopes.dart';

/// Asks Android for SMS access with its normal Allow dialog, then reads the
/// whole SMS history. Only if Android refuses is the user told how to allow it
/// by hand. Returns whether SMS reading is now on.
Future<bool> enableSms(BuildContext context) async {
  final capture = CaptureController.instance;
  final repo = RepoScope.read(context);
  var granted = capture.status.smsGranted;
  if (!granted) granted = await capture.requestSms();
  if (!context.mounted) return false;
  if (!granted) {
    await showSmsHelp(context);
    return false;
  }
  final firstTime = repo.meta('sms_last_id') == null;
  capture.setSmsEnabled(repo, true);
  await scanWithProgress(context, first: firstTime);
  return true;
}

/// Reads new messages with a small progress dialog, then says what it found.
Future<void> scanWithProgress(BuildContext context, {bool first = false}) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  showKatDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      content: Row(children: [
        const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
        const SizedBox(width: 20),
        Expanded(
            child: Text(first
                ? 'Reading your bank messages…'
                : 'Looking for new transactions…')),
      ]),
    ),
  );
  final added = await CaptureController.instance.sync();
  navigator.pop();
  messenger.showSnackBar(SnackBar(
    content: Text(switch (added) {
      0 => 'No new transactions found',
      1 => 'Found 1 transaction. Review it on Home.',
      _ => 'Found $added transactions. Review them on Home.',
    }),
  ));
}

/// Shown only when Android refused SMS access (e.g. "Don't allow" was
/// tapped twice, after which Android stops showing its dialog).
Future<void> showSmsHelp(BuildContext context) => showKatDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.sms_outlined),
        title: const Text('SMS access is off'),
        content: const Text(
          'Android won\'t ask again, so allow it in App info:\n\n'
          '1. Tap "Open App info"\n'
          '2. Permissions › SMS › Allow\n'
          '3. Come back to KatGaya',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Not now')),
          FilledButton(
            onPressed: () {
              Navigator.pop(context);
              CaptureController.instance.openAppInfo();
            },
            child: const Text('Open App info'),
          ),
        ],
      ),
    );
