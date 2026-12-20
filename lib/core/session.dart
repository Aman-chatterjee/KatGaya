import 'package:flutter/foundation.dart';

import '../data/repository.dart';
import 'vault.dart';

enum AuthState { starting, needsSetup, locked, unlocked }

/// Owns the lock state. The database is open only while unlocked; locking
/// closes it and forgets the key.
class Session extends ChangeNotifier {
  Session({required this.dbPath, this.vault = const Vault()});

  /// Re-lock after the app has been in the background this long.
  static const relockAfter = Duration(minutes: 5);

  final String dbPath;
  final Vault vault;

  AuthState _state = AuthState.starting;
  VaultStatus? _status;
  Repository? _repo;
  String? _key;
  DateTime? _hiddenAt;

  AuthState get state => _state;
  VaultStatus? get status => _status;
  Repository get repo => _repo!;

  bool get biometricAvailable => _status?.biometricAvailable ?? false;
  bool get biometricEnabled => _status?.biometricEnabled ?? false;

  /// Digits in the PIN the user has now.
  int get pinLength => _status?.pinLength ?? newPinLength;

  /// Digits for any new PIN.
  static const newPinLength = 4;

  /// Rejects PINs that are trivial to guess: one repeated digit (1111) or a
  /// straight run (1234, 9876).
  static bool isWeakPin(String pin) {
    if (pin.split('').toSet().length == 1) return true;
    const up = '01234567890';
    const down = '09876543210';
    return up.contains(pin) || down.contains(pin);
  }

  Future<void> init() async {
    _status = await vault.status();
    _state = _status!.isSetUp ? AuthState.locked : AuthState.needsSetup;
    notifyListeners();
  }

  Future<void> refreshStatus() async {
    _status = await vault.status();
    notifyListeners();
  }

  /// First run: creates the key and a fresh database, protected by [pin].
  /// Any old database (unreadable without its key) is removed.
  Future<void> setup(String pin) async {
    final key = await vault.setupPin(pin);
    Repository.deleteFiles(dbPath);
    _open(key);
    await refreshStatus();
  }

  Future<UnlockResult> unlockWithPin(String pin) async {
    final result = await vault.unlockWithPin(pin);
    if (result.ok) _open(result.key!);
    await refreshStatus();
    return result;
  }

  Future<UnlockResult> unlockWithBiometric() async {
    final result = await vault.unlockWithBiometric();
    if (result.ok) _open(result.key!);
    await refreshStatus();
    return result;
  }

  Future<UnlockResult> enableBiometric() async {
    final result = await vault.enableBiometric(_key!);
    await refreshStatus();
    return result;
  }

  Future<void> disableBiometric() async {
    await vault.disableBiometric();
    await refreshStatus();
  }

  Future<UnlockResult> changePin(String oldPin, String newPin) async {
    final result = await vault.changePin(oldPin, newPin);
    await refreshStatus();
    return result;
  }

  void lock() {
    if (_state != AuthState.unlocked) return;
    _repo?.close();
    _repo = null;
    _key = null;
    _state = AuthState.locked;
    notifyListeners();
    refreshStatus();
  }

  void appHidden() => _hiddenAt ??= DateTime.now();

  void appShown() {
    final hiddenAt = _hiddenAt;
    _hiddenAt = null;
    if (hiddenAt != null &&
        DateTime.now().difference(hiddenAt) >= relockAfter) {
      lock();
    }
  }

  void _open(String key) {
    _repo?.close();
    _repo = Repository.openEncrypted(dbPath, key);
    _key = key;
    _state = AuthState.unlocked;
    notifyListeners();
  }

  @override
  void dispose() {
    _repo?.close();
    super.dispose();
  }
}
