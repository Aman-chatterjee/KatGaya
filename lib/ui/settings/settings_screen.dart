import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../backup/backup.dart';
import 'backup_screen.dart';
import 'email_screen.dart';
import 'reminders_screen.dart';
import 'categories_screen.dart';

import '../../core/session.dart';
import '../../core/vault.dart';
import '../lock/pin_pad.dart';
import '../motion.dart';
import '../scopes.dart';
import '../widgets/common.dart';
import 'capture_screen.dart';
import '../widgets/hiding_scaffold.dart';

/// App configuration: security, data and privacy. Opened from the gear icon
/// on Home. (The More tab is for features, not settings.)
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);

    var i = 0;
    Widget item(Widget child) => FadeSlideIn(index: i++, child: child);

    return HidingAppBarScaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        children: [
          item(const SectionHeader('Security')),
          item(SwitchListTile(
            secondary: const Icon(Icons.fingerprint),
            title: const Text('Unlock with fingerprint'),
            subtitle: Text(session.biometricAvailable
                ? 'Your PIN always works too'
                : 'No fingerprint set up on this phone'),
            value: session.biometricEnabled,
            onChanged: !session.biometricAvailable && !session.biometricEnabled
                ? null
                : (on) => _toggleBiometric(context, session, on),
          )),
          item(ListTile(
            leading: const Icon(Icons.pin_outlined),
            title: const Text('Change PIN'),
            subtitle: session.pinLength != Session.newPinLength
                ? Text('Switch to a ${Session.newPinLength}-digit PIN')
                : null,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const ChangePinScreen())),
          )),
          item(ListTile(
            leading: const Icon(Icons.lock_clock_outlined),
            title: const Text('Auto-lock'),
            subtitle: Text(
                'After ${Session.relockAfter.inMinutes} minutes in the background'),
          )),
          item(const ScreenshotsSwitch()),
          item(ListTile(
            leading: const Icon(Icons.lock_outline),
            title: const Text('Lock now'),
            onTap: () {
              Navigator.of(context).popUntil((r) => r.isFirst);
              session.lock();
            },
          )),
          item(const SectionHeader('Automatic capture')),
          item(ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: const Text('SMS & notifications'),
            subtitle: const Text('Add bank and UPI transactions automatically'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final repo = RepoScope.read(context);
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RepoScope(repo: repo, child: const CaptureScreen())));
            },
          )),
          item(ListTile(
            leading: const Icon(Icons.mail_outline),
            title: const Text('Email (Gmail)'),
            subtitle: const Text('Bank, shopping and insurance emails, read-only'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final repo = RepoScope.read(context);
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RepoScope(repo: repo, child: const EmailScreen())));
            },
          )),
          item(const SectionHeader('Reminders')),
          item(ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Reminders'),
            subtitle: const Text('Phone notifications for bills, renewals, maturities and budgets'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final repo = RepoScope.read(context);
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RepoScope(repo: repo, child: const RemindersScreen())));
            },
          )),
          item(const SectionHeader('Data')),
          item(ListTile(
            leading: const Icon(Icons.category_outlined),
            title: const Text('Categories'),
            subtitle: const Text('Add your own, rename, or hide ones you don\'t use'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final repo = RepoScope.read(context);
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RepoScope(repo: repo, child: const CategoriesScreen())));
            },
          )),
          item(ListTile(
            leading: const Icon(Icons.backup_outlined),
            title: const Text('Encrypted backup & restore'),
            subtitle: Text(Backup.instance.isOn(RepoScope.of(context))
                ? 'Weekly, to ${Backup.instance.folderName(RepoScope.of(context)) ?? 'your folder'}'
                : 'Off'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              final repo = RepoScope.read(context);
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => RepoScope(repo: repo, child: const BackupScreen())));
            },
          )),
          item(const SectionHeader('Privacy')),
          item(const ListTile(
            leading: Icon(Icons.shield_outlined),
            title: Text('Your data stays on this phone'),
            subtitle: Text(
                'Stored encrypted. No account, no cloud, no tracking. '
                'Screenshots are blocked inside the app.'),
          )),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Future<void> _toggleBiometric(
      BuildContext context, Session session, bool on) async {
    if (!on) {
      await session.disableBiometric();
      return;
    }
    final result = await session.enableBiometric();
    if (!result.ok &&
        result.failure != UnlockFailure.cancelled &&
        context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text(result.message ?? "Couldn't turn on fingerprint unlock.")));
    }
  }
}

class ChangePinScreen extends StatefulWidget {
  const ChangePinScreen({super.key});

  @override
  State<ChangePinScreen> createState() => _ChangePinScreenState();
}

class _ChangePinScreenState extends State<ChangePinScreen> {
  int _step = 0;
  String _old = '';
  String _new = '';
  String? _message;

  Future<bool> _entered(String pin) async {
    switch (_step) {
      case 0:
        setState(() {
          _old = pin;
          _step = 1;
          _message = null;
        });
        return true;
      case 1:
        if (Session.isWeakPin(pin)) {
          setState(() => _message = 'Too easy to guess. Avoid 1111 or 1234.');
          return false;
        }
        setState(() {
          _new = pin;
          _step = 2;
          _message = null;
        });
        return true;
      default:
        if (pin != _new) {
          setState(() => _message = "PINs didn't match. Try again.");
          return false;
        }
        final result = await SessionScope.read(context).changePin(_old, _new);
        if (!mounted) return result.ok;
        if (result.ok) {
          // New backups use the new PIN.
          final repo = SessionScope.read(context).repo;
          if (Backup.instance.isOn(repo)) await Backup.instance.setPin(repo, _new);
          if (!mounted) return true;
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('PIN changed')));
          Navigator.of(context).pop();
          return true;
        }
        setState(() {
          _step = 0;
          _message = switch (result.failure) {
            UnlockFailure.lockedOut =>
              'Too many wrong PINs. Try again in ${result.lockout.inSeconds} s.',
            UnlockFailure.wrongPin => 'Current PIN is wrong.',
            _ => result.message ?? 'Something went wrong.',
          };
        });
        return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    const newLength = Session.newPinLength;
    final (title, subtitle) = switch (_step) {
      0 => ('Enter your current PIN', null),
      1 => ('Enter a new PIN', '$newLength digits'),
      _ => ('Enter the new PIN again', 'Just to be sure.'),
    };
    return Scaffold(
      appBar: AppBar(title: const Text('Change PIN')),
      body: PinLayout(
        title: title,
        subtitle: subtitle,
        message: _message,
        pad: PinPad(
          key: ValueKey(_step),
          length: _step == 0 ? session.pinLength : newLength,
          onCompleted: _entered,
        ),
      ),
    );
  }
}

/// Screenshots are allowed by default; turning this off blocks them. While on, the app
/// also shows in the recent-apps preview and can be screen-recorded.
class ScreenshotsSwitch extends StatefulWidget {
  const ScreenshotsSwitch({super.key});

  static const channel = MethodChannel('katgaya/window');

  @override
  State<ScreenshotsSwitch> createState() => _ScreenshotsSwitchState();
}

class _ScreenshotsSwitchState extends State<ScreenshotsSwitch> {
  bool? _on;

  @override
  void initState() {
    super.initState();
    ScreenshotsSwitch.channel
        .invokeMethod<bool>('screenshotsAllowed')
        .then((v) => mounted ? setState(() => _on = v ?? true) : null, onError: (_) {});
  }

  Future<void> _set(bool on) async {
    setState(() => _on = on);
    try {
      await ScreenshotsSwitch.channel.invokeMethod('allowScreenshots', on);
    } on Object {
      if (mounted) setState(() => _on = !on);
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
        secondary: const Icon(Icons.screenshot_outlined),
        title: const Text('Allow screenshots'),
        subtitle: Text(_on == true
            ? 'On. Your balances also show in recent apps and screen recordings.'
            : 'Off. Screenshots, screen recording and the recent-apps preview are blocked.'),
        value: _on ?? true,
        onChanged: _on == null ? null : _set,
      );
}
