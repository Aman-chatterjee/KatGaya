import 'package:flutter/services.dart';

/// Dart side of the Android key vault (android/.../KeyVault.kt).
class VaultStatus {
  const VaultStatus({
    required this.isSetUp,
    required this.biometricAvailable,
    required this.biometricEnabled,
    required this.lockout,
    required this.pinLength,
  });

  /// Number of digits in the current PIN (4 for new PINs, 6 for older ones).
  final int pinLength;

  final bool isSetUp;

  /// The phone has a strong fingerprint/face sensor with something enrolled.
  final bool biometricAvailable;
  final bool biometricEnabled;

  /// Time left before another PIN may be tried.
  final Duration lockout;

  factory VaultStatus.fromMap(Map<Object?, Object?> m) => VaultStatus(
        isSetUp: m['isSetUp'] as bool,
        biometricAvailable: m['biometricAvailable'] as bool,
        biometricEnabled: m['biometricEnabled'] as bool,
        lockout: Duration(milliseconds: (m['lockoutMs'] as num).toInt()),
        pinLength: (m['pinLength'] as num?)?.toInt() ?? 6,
      );
}

enum UnlockFailure {
  wrongPin,
  lockedOut,
  cancelled,
  notEnabled,

  /// Fingerprints on the phone changed; the PIN is needed once more.
  invalidated,
  biometricLockout,
  error,
}

class UnlockResult {
  const UnlockResult.success(this.key)
      : failure = null,
        lockout = Duration.zero,
        attemptsLeft = null,
        message = null;

  const UnlockResult.failed(
    this.failure, {
    this.lockout = Duration.zero,
    this.attemptsLeft,
    this.message,
  }) : key = null;

  final String? key;
  final UnlockFailure? failure;
  final Duration lockout;
  final int? attemptsLeft;
  final String? message;

  bool get ok => failure == null;

  factory UnlockResult.fromMap(Map<Object?, Object?> m) {
    if (m['ok'] == true) return UnlockResult.success(m['key'] as String?);
    return UnlockResult.failed(
      UnlockFailure.values.asNameMap()[m['reason']] ?? UnlockFailure.error,
      lockout: Duration(milliseconds: ((m['lockoutMs'] as num?) ?? 0).toInt()),
      attemptsLeft: m['attemptsLeft'] as int?,
      message: m['message'] as String?,
    );
  }
}

class Vault {
  const Vault();

  static const _channel = MethodChannel('katgaya/vault');

  Future<VaultStatus> status() async => VaultStatus.fromMap(
      (await _channel.invokeMapMethod<Object?, Object?>('status'))!);

  /// Creates a new database key protected by [pin]. Returns the key.
  Future<String> setupPin(String pin) async =>
      (await _channel.invokeMethod<String>('setupPin', {'pin': pin}))!;

  Future<UnlockResult> unlockWithPin(String pin) async => UnlockResult.fromMap(
      (await _channel.invokeMapMethod<Object?, Object?>(
          'unlockWithPin', {'pin': pin}))!);

  Future<UnlockResult> changePin(String oldPin, String newPin) async =>
      UnlockResult.fromMap((await _channel.invokeMapMethod<Object?, Object?>(
          'changePin', {'oldPin': oldPin, 'newPin': newPin}))!);

  Future<UnlockResult> unlockWithBiometric() async => UnlockResult.fromMap(
      (await _channel.invokeMapMethod<Object?, Object?>('unlockWithBiometric'))!);

  /// Shows the fingerprint prompt and stores a fingerprint-bound copy of [key].
  Future<UnlockResult> enableBiometric(String key) async =>
      UnlockResult.fromMap((await _channel.invokeMapMethod<Object?, Object?>(
          'enableBiometric', {'key': key}))!);

  Future<void> disableBiometric() =>
      _channel.invokeMethod<void>('disableBiometric');
}
