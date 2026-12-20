import 'package:material_ui/material_ui.dart';

import '../../capture/capture_service.dart';
import '../motion.dart';
import '../scopes.dart';

/// Warns when Android's battery saving could stop the notification reader
/// while KatGaya is closed, with a button that fixes it. "Later" hides it
/// for two weeks.
class BatteryBanner extends StatelessWidget {
  const BatteryBanner({super.key, this.controller});

  final CaptureController? controller;

  static const hiddenUntilKey = 'battery_banner_hidden_until';

  @override
  Widget build(BuildContext context) {
    final capture = controller ?? CaptureController.instance;
    final repo = RepoScope.of(context);
    return ListenableBuilder(
      listenable: capture,
      builder: (context, _) {
        final s = capture.status;
        final hiddenUntil = int.tryParse(repo.meta(hiddenUntilKey) ?? '') ?? 0;
        if (!s.readerAtRisk || DateTime.now().millisecondsSinceEpoch < hiddenUntil) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        return FadeSlideIn(
          key: const ValueKey('battery'),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Card(
              color: scheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Icon(Icons.battery_alert, color: scheme.onErrorContainer),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text('Battery saving may stop capture',
                            style: theme.textTheme.titleSmall?.copyWith(color: scheme.onErrorContainer)),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Text(
                      s.backgroundRestricted
                          ? 'KatGaya is set to "Restricted", so payment notifications are missed '
                              'while the app is closed. In App info, open App battery usage '
                              'and choose Unrestricted.'
                          : 'Android may stop KatGaya from reading payment notifications while '
                              'the app is closed. Let it run in the background; it only wakes '
                              'when a notification arrives.',
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            repo.setMeta(hiddenUntilKey,
                                '${DateTime.now().add(const Duration(days: 14)).millisecondsSinceEpoch}');
                            capture.refreshStatus();
                          },
                          child: Text('Later', style: TextStyle(color: scheme.onErrorContainer)),
                        ),
                        const SizedBox(width: 4),
                        FilledButton(
                          onPressed: capture.requestBatteryFree,
                          child: Text(s.backgroundRestricted ? 'Open App info' : 'Allow'),
                        ),
                      ],
                    ),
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
