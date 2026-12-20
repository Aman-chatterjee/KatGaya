import 'package:material_ui/material_ui.dart';

import '../../capture/capture_service.dart';
import '../motion.dart';
import '../scopes.dart';
import 'capture_actions.dart';
import 'capture_screen.dart';

/// Shown once after the PIN is set up (or on the first unlock after an
/// update): turns on automatic capture in two taps. Can be skipped and
/// changed later in Settings.
class CaptureSetupScreen extends StatefulWidget {
  const CaptureSetupScreen({super.key});

  /// Key in the encrypted settings table; set once the screen was seen.
  static const seenKey = 'capture_setup_seen';

  @override
  State<CaptureSetupScreen> createState() => _CaptureSetupScreenState();
}

class _CaptureSetupScreenState extends State<CaptureSetupScreen> {
  final _capture = CaptureController.instance;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Back from Android's notification-access page: re-check.
    _lifecycle = AppLifecycleListener(onResume: _capture.refreshStatus);
    _capture.refreshStatus();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _finish() {
    RepoScope.read(context).setMeta(CaptureSetupScreen.seenKey, '1');
    Navigator.of(context).pop();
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
        final appsPicked = s.pickedApps.isNotEmpty;
        final anything = smsOn || notifOn;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _finish();
          },
          child: Scaffold(
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FadeSlideIn(
                      child: Icon(Icons.auto_awesome,
                          size: 48, color: theme.colorScheme.primary),
                    ),
                    const SizedBox(height: 16),
                    FadeSlideIn(
                      index: 1,
                      child: Text('Add transactions automatically',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w700)),
                    ),
                    const SizedBox(height: 8),
                    FadeSlideIn(
                      index: 2,
                      child: Text(
                        'KatGaya can read bank SMS and payment-app notifications on '
                        'this phone. Nothing leaves the phone; OTPs, offers and '
                        'personal chats are ignored.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ),
                    const SizedBox(height: 24),
                    FadeSlideIn(
                      index: 3,
                      child: _Step(
                        number: 1,
                        icon: Icons.sms_outlined,
                        title: 'Bank & UPI SMS',
                        body: 'Reads all your bank SMS now, then new ones.',
                        done: smsOn,
                        action: 'Allow',
                        onTap: () => enableSms(context),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FadeSlideIn(
                      index: 4,
                      child: _Step(
                        number: 2,
                        icon: Icons.notifications_outlined,
                        title: 'Payment app notifications',
                        body: notifOn
                            ? 'Allowed.'
                            : 'Opens Android\'s page: turn on KatGaya there, then '
                                'come back.',
                        done: notifOn,
                        action: 'Open',
                        onTap: _capture.openNotificationAccess,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FadeSlideIn(
                      index: 5,
                      child: _Step(
                        number: 3,
                        icon: Icons.apps,
                        title: 'Pick the apps',
                        body: appsPicked
                            ? '${s.pickedApps.length} picked'
                            : 'GPay, PhonePe, your bank app…',
                        done: appsPicked,
                        enabled: notifOn,
                        action: 'Pick',
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                            builder: (_) => const AppPickerScreen())),
                      ),
                    ),
                    const Spacer(),
                    AnimatedSwitcher(
                      duration: Motion.of(context, Motion.medium),
                      transitionBuilder: fadeScaleTransition,
                      child: anything
                          ? FilledButton(
                              key: const ValueKey('done'),
                              style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52)),
                              onPressed: _finish,
                              child: const Text('Done'),
                            )
                          : TextButton(
                              key: const ValueKey('skip'),
                              style: TextButton.styleFrom(
                                  minimumSize: const Size.fromHeight(52)),
                              onPressed: _finish,
                              child: const Text('Skip for now'),
                            ),
                    ),
                    const SizedBox(height: 4),
                    Text('You can change this any time in Settings.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.icon,
    required this.title,
    required this.body,
    required this.done,
    required this.action,
    required this.onTap,
    this.enabled = true,
  });

  final int number;
  final IconData icon;
  final String title;
  final String body;
  final bool done;
  final bool enabled;
  final String action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedOpacity(
      opacity: enabled || done ? 1 : 0.5,
      duration: Motion.of(context, Motion.fast),
      child: Card(
        color: done ? scheme.primaryContainer : scheme.surfaceContainerHigh,
        child: ListTile(
          contentPadding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(body),
          trailing: AnimatedSwitcher(
            duration: Motion.of(context, Motion.medium),
            transitionBuilder: fadeScaleTransition,
            child: done
                ? Icon(Icons.check_circle, key: const ValueKey('ok'), color: scheme.primary)
                : FilledButton(
                    key: const ValueKey('go'),
                    onPressed: enabled ? onTap : null,
                    child: Text(action),
                  ),
          ),
        ),
      ),
    );
  }
}
