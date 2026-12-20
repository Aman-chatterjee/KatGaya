import 'package:material_ui/material_ui.dart';

import '../../core/session.dart';
import '../motion.dart';
import '../scopes.dart';
import 'pin_pad.dart';
import '../widgets/brand.dart';

/// First run: welcome, create PIN, confirm PIN, optional fingerprint.
class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

enum _Step { welcome, create, confirm, biometric, working }

class _SetupScreenState extends State<SetupScreen> {
  _Step _step = _Step.welcome;
  String _firstPin = '';
  String? _error;

  Future<bool> _created(String pin) async {
    if (Session.isWeakPin(pin)) {
      setState(() => _error = 'Too easy to guess. Avoid 1111 or 1234.');
      return false;
    }
    setState(() {
      _firstPin = pin;
      _error = null;
      _step = _Step.confirm;
    });
    return true;
  }

  Future<bool> _confirmed(String pin) async {
    if (pin != _firstPin) {
      setState(() => _error = "PINs didn't match. Try again.");
      return false;
    }
    final session = SessionScope.read(context);
    if (session.biometricAvailable) {
      setState(() {
        _error = null;
        _step = _Step.biometric;
      });
    } else {
      await _finish(useBiometric: false);
    }
    return true;
  }

  Future<void> _finish({required bool useBiometric}) async {
    final session = SessionScope.read(context);
    setState(() => _step = _Step.working);
    // Creating the database switches the app to its main screens; the
    // fingerprint prompt then appears on top of them.
    await session.setup(_firstPin);
    if (useBiometric) await session.enableBiometric();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final child = switch (_step) {
      _Step.welcome => _welcome(theme),
      _Step.create => _pinStep(theme, 'Create a ${Session.newPinLength}-digit PIN',
          'You\'ll use it to open KatGaya.', _created),
      _Step.confirm =>
        _pinStep(theme, 'Enter it again', 'Just to be sure.', _confirmed),
      _Step.biometric => _biometricStep(theme),
      _Step.working => const Center(child: CircularProgressIndicator()),
    };
    return Scaffold(
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: Motion.of(context, Motion.medium),
          switchInCurve: Motion.enter,
          switchOutCurve: Motion.exit,
          transitionBuilder: fadeScaleTransition,
          child: KeyedSubtree(key: ValueKey(_step), child: child),
        ),
      ),
    );
  }

  Widget _welcome(ThemeData theme) {
    final scheme = theme.colorScheme;
    Widget point(IconData icon, String title, String body) => ListTile(
          contentPadding: EdgeInsets.zero,
          leading: CircleAvatar(
            backgroundColor: scheme.primaryContainer,
            child: Icon(icon, color: scheme.onPrimaryContainer),
          ),
          title: Text(title),
          subtitle: Text(body),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 24),
      children: [
        const Center(child: KatMark(size: 72)),
        const SizedBox(height: 16),
        Text('Welcome to KatGaya',
            style: theme.textTheme.headlineMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        Text('Find out where your money went, without it leaving your phone.',
            style: theme.textTheme.bodyLarge),
        const SizedBox(height: 24),
        point(Icons.phone_android, 'Stays on this phone',
            'No account, no cloud. Your data is never uploaded.'),
        point(Icons.enhanced_encryption_outlined, 'Encrypted',
            'Everything is stored in an encrypted database.'),
        point(Icons.fingerprint, 'Locked',
            'Opens only with your PIN or fingerprint.'),
        const SizedBox(height: 16),
        Text(
          'If you forget your PIN and fingerprint unlock is off, the data '
          'cannot be recovered. Keep a backup once backups are available.',
          style: theme.textTheme.bodySmall
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 24),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: () => setState(() => _step = _Step.create),
          child: const Text('Set up a PIN'),
        ),
      ],
    );
  }

  Widget _pinStep(ThemeData theme, String title, String subtitle,
      Future<bool> Function(String) onDone) {
    return PinLayout(
      icon: Icons.pin_outlined,
      title: title,
      subtitle: subtitle,
      message: _error,
      pad: PinPad(length: Session.newPinLength, onCompleted: onDone),
      footer: _step == _Step.confirm
          ? TextButton(
              onPressed: () => setState(() => _step = _Step.create),
              child: const Text('Start over'),
            )
          : null,
    );
  }

  Widget _biometricStep(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.fingerprint, size: 96, color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text('Unlock with fingerprint?',
              style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            'Faster than typing your PIN. Your PIN still works, and is needed '
            'if fingerprints on the phone change.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 32),
          FilledButton.icon(
            style:
                FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => _finish(useBiometric: true),
            icon: const Icon(Icons.fingerprint),
            label: const Text('Use fingerprint'),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _finish(useBiometric: false),
            child: const Text('Not now'),
          ),
        ],
      ),
    );
  }
}
