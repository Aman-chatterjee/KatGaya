import 'package:material_ui/material_ui.dart';
import 'email_screen.dart';

import '../../capture/capture_service.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import '../widgets/hiding_scaffold.dart';
import 'capture_actions.dart';
import 'model_screen.dart';

/// Turn on SMS and notification capture, with a guided setup for
/// Android's "restricted settings".
class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key});

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  final _capture = CaptureController.instance;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Coming back from Android settings: re-check what was allowed.
    _lifecycle = AppLifecycleListener(onResume: _capture.refreshStatus);
    _capture.refreshStatus();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _toggleSms(bool on) async {
    if (!on) {
      _capture.setSmsEnabled(RepoScope.read(context), false);
      return;
    }
    await enableSms(context);
  }

  @override
  Widget build(BuildContext context) {
    final repo = RepoScope.of(context);
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _capture,
      builder: (context, _) {
        final s = _capture.status;
        final smsOn = _capture.smsEnabled(repo);
        final notifOn = s.notificationAccess;
        var i = 0;
        Widget item(Widget w) => FadeSlideIn(index: i++, child: w);
        return HidingAppBarScaffold(
          appBar: AppBar(title: const Text('Automatic capture')),
          body: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              item(Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Text(
                  'KatGaya reads bank and UPI messages on this phone and adds the '
                  'transactions for you. Nothing is uploaded; there is no internet '
                  'access. OTPs, offers and personal chats are ignored.',
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              )),
              item(const SectionHeader('Bank & UPI SMS')),
              item(SwitchListTile(
                secondary: const Icon(Icons.sms_outlined),
                title: const Text('Read bank SMS'),
                subtitle: Text(smsOn
                    ? 'On. New messages are added when you open the app.'
                    : s.smsBlocked
                        ? 'Off in Android. Tap to see how to allow it.'
                        : 'First time: reads all bank SMS on the phone'),
                value: smsOn,
                onChanged: _capture.syncing ? null : _toggleSms,
              )),
              item(const SectionHeader('App notifications')),
              item(ListTile(
                leading: const Icon(Icons.notifications_outlined),
                title: const Text('Notification access'),
                subtitle: Text(notifOn ? 'Allowed' : 'Needed to read GPay, PhonePe, bank apps…'),
                trailing: notifOn
                    ? Icon(Icons.check_circle, color: theme.colorScheme.primary)
                    : FilledButton(
                        onPressed: _capture.openNotificationAccess,
                        child: const Text('Allow'),
                      ),
              )),
              if (notifOn)
                item(ListTile(
                  leading: const Icon(Icons.battery_charging_full),
                  title: const Text('Run in background'),
                  subtitle: Text(s.readerAtRisk
                      ? 'Battery saving may stop capture while the app is closed'
                      : 'Allowed. Notifications are caught even when the app is closed.'),
                  trailing: s.readerAtRisk
                      ? FilledButton(
                          onPressed: _capture.requestBatteryFree,
                          child: Text(s.backgroundRestricted ? 'Open App info' : 'Allow'),
                        )
                      : Icon(Icons.check_circle, color: theme.colorScheme.primary),
                )),
              item(ListTile(
                enabled: notifOn,
                leading: const Icon(Icons.apps),
                title: const Text('Apps to read'),
                subtitle: Text(s.pickedApps.isEmpty
                    ? 'None picked yet'
                    : '${s.pickedApps.length} app${s.pickedApps.length == 1 ? '' : 's'}'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => const AppPickerScreen())),
              )),
              item(const SectionHeader('Smarter reading')),
              item(ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: const Text('On-device AI'),
                subtitle: const Text('Names merchants, picks categories, drops failed payments'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => RepoScope(repo: repo, child: const ModelScreen()))),
              )),
              item(const SectionHeader('Email')),
              item(ListTile(
                leading: const Icon(Icons.mail_outline),
                title: const Text('Email (Gmail)'),
                subtitle: const Text('Bank, shopping and insurance emails, read-only'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => RepoScope(repo: repo, child: const EmailScreen()))),
              )),
              const SizedBox(height: 8),
              item(Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: OutlinedButton.icon(
                  onPressed: _capture.syncing || (!smsOn && !notifOn)
                      ? null
                      : () => scanWithProgress(context),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Check for new transactions now'),
                ),
              )),
            ],
          ),
        );
      },
    );
  }
}

/// Pick which apps' notifications KatGaya may read.
class AppPickerScreen extends StatefulWidget {
  const AppPickerScreen({super.key});

  @override
  State<AppPickerScreen> createState() => _AppPickerScreenState();
}

class _AppPickerScreenState extends State<AppPickerScreen> {
  final _capture = CaptureController.instance;
  List<InstalledApp>? _apps;
  late final Set<String> _picked = _capture.status.pickedApps.toSet();
  String _filter = '';

  @override
  void initState() {
    super.initState();
    _capture.installedApps().then((apps) {
      if (mounted) setState(() => _apps = apps);
    });
  }

  void _toggle(String pkg, bool on) {
    setState(() => on ? _picked.add(pkg) : _picked.remove(pkg));
    _capture.setPickedApps(_picked.toList());
  }

  /// Picks (or clears) every app in [apps].
  void _setAll(Iterable<InstalledApp> apps, bool on) {
    setState(() {
      for (final a in apps) {
        on ? _picked.add(a.package) : _picked.remove(a.package);
      }
    });
    _capture.setPickedApps(_picked.toList());
  }

  @override
  Widget build(BuildContext context) {
    final apps = _apps;
    final f = _filter.toLowerCase();
    final shown = apps == null
        ? const <InstalledApp>[]
        : apps.where((a) => f.isEmpty || a.label.toLowerCase().contains(f)).toList();
    final suggested = shown.where((a) => isSuggestedApp(a.package)).toList();
    final others = shown.where((a) => !isSuggestedApp(a.package)).toList();
    var i = 0;
    Widget tile(InstalledApp a) => FadeSlideIn(
          key: ValueKey(a.package),
          index: i++,
          child: CheckboxListTile(
            title: Text(a.label),
            value: _picked.contains(a.package),
            onChanged: (v) => _toggle(a.package, v ?? false),
          ),
        );
    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Apps to read')),
      body: apps == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                      hintText: 'Find an app',
                    ),
                    onChanged: (v) => setState(() => _filter = v),
                  ),
                ),
                if (shown.isNotEmpty)
                  Builder(builder: (context) {
                    final picked = shown.where((a) => _picked.contains(a.package)).length;
                    return CheckboxListTile(
                      tristate: true,
                      title: Text(f.isEmpty ? 'Select all' : 'Select all shown'),
                      subtitle: Text('$picked of ${shown.length} picked'),
                      value: picked == 0 ? false : picked == shown.length ? true : null,
                      // Partly picked: a tap picks the rest.
                      onChanged: (_) => _setAll(shown, picked != shown.length),
                    );
                  }),
                if (suggested.isNotEmpty) ...[
                  const SectionHeader('Payment & bank apps'),
                  for (final a in suggested) tile(a),
                ],
                if (others.isNotEmpty) ...[
                  const SectionHeader('Other apps'),
                  for (final a in others) tile(a),
                ],
              ],
            ),
    );
  }
}
