import 'package:material_ui/material_ui.dart';

import '../../plans/reminders.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';

/// Phone notifications: allowed or not, which kinds, and at what time.
class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  NotificationStatus? _status;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _load);
    _load();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final s = await ReminderService.instance.status();
    if (mounted) setState(() => _status = s);
  }

  Future<void> _allow() async {
    final s = _status;
    if (s != null && s.asked) {
      await ReminderService.instance.openSettings();
      return;
    }
    await ReminderService.instance.request();
    await _load();
    if (mounted) await ReminderService.instance.refresh(RepoScope.read(context));
  }

  Future<void> _pickHour() async {
    final repo = RepoScope.read(context);
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: ReminderPrefs.of(repo).hour, minute: 0),
      helpText: 'Reminders come at (the hour is used)',
    );
    if (t == null) return;
    repo.setMeta('reminder_hour', '${t.hour}', notify: true);
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final prefs = ReminderPrefs.of(repo);
    final theme = Theme.of(context);
    final granted = _status?.granted ?? false;
    final upcoming = planReminders(repo).take(5).toList();
    var i = 0;
    Widget item(Widget w) => FadeSlideIn(index: i++, child: w);
    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Reminders')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          item(ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Phone notifications'),
            subtitle: Text(_status == null
                ? 'Checking…'
                : granted
                    ? 'Allowed. They come even when the app is closed.'
                    : 'Off. Reminders only show inside the app.'),
            trailing: _status == null || granted
                ? (granted ? Icon(Icons.check_circle, color: theme.colorScheme.primary) : null)
                : FilledButton(
                    onPressed: _allow,
                    child: Text(_status!.asked ? 'Open settings' : 'Allow'),
                  ),
          )),
          item(ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Time of day'),
            subtitle: Text(MaterialLocalizations.of(context)
                .formatTimeOfDay(TimeOfDay(hour: prefs.hour, minute: 0))),
            trailing: const Icon(Icons.chevron_right),
            onTap: _pickHour,
          )),
          item(const SectionHeader('Remind me about')),
          for (final k in ReminderKind.values)
            item(SwitchListTile(
              title: Text(k.label),
              subtitle: Text(k.description),
              value: prefs.on(k),
              onChanged: (on) {
                ReminderPrefs.set(repo, k, on);
                repo.setMeta('reminders_off', repo.meta('reminders_off') ?? '', notify: true);
              },
            )),
          if (upcoming.isNotEmpty) ...[
            item(const SectionHeader('Coming up')),
            for (final r in upcoming)
              item(ListTile(
                dense: true,
                leading: const Icon(Icons.alarm),
                title: Text(r.title),
                subtitle: Text('${MaterialLocalizations.of(context).formatMediumDate(r.at)} · ${r.body}'),
              )),
          ],
          item(Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(
              'Reminders are worked out on this phone each time you unlock KatGaya; nothing is '
              'sent anywhere. The lock screen shows only "KatGaya reminder".',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          )),
        ],
      ),
    );
  }
}
