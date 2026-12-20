import 'package:material_ui/material_ui.dart';

import '../../plans/reminders.dart';
import '../scopes.dart';
import '../widgets/dialogs.dart';

/// The first time something with reminders is set up: explain, then ask
/// Android for permission to notify. Only once; afterwards the Reminders
/// settings page has the switch.
Future<void> offerNotifications(BuildContext context) async {
  final repo = RepoScope.read(context);
  if (repo.meta('notify_offered') == '1') return;
  final s = await ReminderService.instance.status();
  if (s.granted) {
    repo.setMeta('notify_offered', '1');
    return;
  }
  if (!context.mounted) return;
  repo.setMeta('notify_offered', '1');
  final yes = await showKatDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.notifications_active_outlined),
      title: const Text('Get reminders on your phone?'),
      content: const Text(
          'KatGaya can remind you before bills, renewals and maturities, and when a budget '
          'runs low, even when the app is closed. Reminders are worked out on this phone; '
          'nothing is sent anywhere. The lock screen only shows "KatGaya reminder".'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Allow')),
      ],
    ),
  );
  if (yes == true) {
    await ReminderService.instance.request();
    await ReminderService.instance.refresh(repo);
  }
}
