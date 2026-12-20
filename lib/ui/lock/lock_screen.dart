import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/vault.dart';
import '../scopes.dart';
import 'pin_pad.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key});

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  String? _message;
  DateTime? _waitUntil;
  Timer? _ticker;
  bool _promptShown = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final session = SessionScope.read(context);
      final lockout = session.status?.lockout ?? Duration.zero;
      if (lockout > Duration.zero) _startWait(lockout);
      if (session.biometricEnabled && !_promptShown) {
        _promptShown = true;
        _biometric();
      }
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _startWait(Duration d) {
    _waitUntil = DateTime.now().add(d);
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (DateTime.now().isAfter(_waitUntil!)) {
        t.cancel();
        setState(() {
          _waitUntil = null;
          _message = null;
        });
      } else {
        setState(() {});
      }
    });
    setState(() {});
  }

  Duration get _remaining {
    final until = _waitUntil;
    if (until == null) return Duration.zero;
    final d = until.difference(DateTime.now());
    return d.isNegative ? Duration.zero : d;
  }

  Future<bool> _pin(String pin) async {
    final result = await SessionScope.read(context).unlockWithPin(pin);
    if (!mounted || result.ok) return result.ok;
    setState(() => _message = _describe(result));
    if (result.lockout > Duration.zero) _startWait(result.lockout);
    return false;
  }

  Future<void> _biometric() async {
    final result = await SessionScope.read(context).unlockWithBiometric();
    if (!mounted || result.ok) return;
    if (result.failure == UnlockFailure.cancelled) return;
    setState(() => _message = _describe(result));
  }

  String _describe(UnlockResult r) => switch (r.failure) {
        UnlockFailure.wrongPin => r.attemptsLeft == null
            ? 'Wrong PIN.'
            : 'Wrong PIN. ${r.attemptsLeft} '
                '${r.attemptsLeft == 1 ? 'try' : 'tries'} left before a wait.',
        UnlockFailure.lockedOut => 'Too many wrong PINs.',
        UnlockFailure.invalidated =>
          'Fingerprints on this phone changed. Enter your PIN, then turn '
              'fingerprint unlock on again in More.',
        UnlockFailure.biometricLockout =>
          'Fingerprint is locked for now. Use your PIN.',
        UnlockFailure.notEnabled => 'Fingerprint unlock is off. Use your PIN.',
        _ => r.message ?? 'Something went wrong. Try your PIN.',
      };

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final waiting = _remaining > Duration.zero;

    return Scaffold(
      body: PinLayout(
        icon: Icons.lock_outline,
        title: 'KatGaya',
        subtitle: 'Enter your PIN',
        message: waiting
            ? '${_message ?? 'Too many wrong PINs.'} '
                'Try again in ${_format(_remaining)}.'
            : _message,
        pad: PinPad(
          length: session.pinLength,
          enabled: !waiting,
          onCompleted: _pin,
          leftAction: session.biometricEnabled
              ? IconButton(
                  tooltip: 'Use fingerprint',
                  onPressed: _biometric,
                  icon: const Icon(Icons.fingerprint),
                )
              : null,
        ),
      ),
    );
  }

  String _format(Duration d) {
    final s = d.inSeconds + 1;
    if (s < 60) return '$s s';
    final m = s ~/ 60;
    final rest = s % 60;
    return rest == 0 ? '$m min' : '$m min $rest s';
  }
}
