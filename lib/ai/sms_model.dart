import 'dart:convert';

import 'package:flutter/services.dart';

import 'paisa_prompts.dart';

/// What the on-device model read from one message.
class ModelReading {
  const ModelReading({
    required this.smsClass,
    this.amount,
    this.isDebit,
    this.merchant = '',
    this.counterpartyType = '',
    this.last4 = '',
    this.balance,
    this.ref = '',
    this.channel = '',
    this.category = '',
  });

  /// transaction, failed_transaction, otp, promo, scam, bill_reminder,
  /// account_info, other.
  final String smsClass;

  /// Paise.
  final int? amount;
  final bool? isDebit;
  final String merchant;
  final String counterpartyType;
  final String last4;

  /// Paise.
  final int? balance;
  final String ref;
  final String channel;
  final String category;

  bool get isTransaction => smsClass == 'transaction';

  /// Money did not actually move: the rules were wrong to add it.
  bool get noMoneyMoved => const {
        'failed_transaction', 'otp', 'promo', 'scam', 'bill_reminder',
      }.contains(smsClass);

  static int? _paise(Object? v) {
    if (v == null) return null;
    final n = v is num ? v.toDouble() : double.tryParse('$v'.replaceAll(',', ''));
    if (n == null || n.isNaN || n < 0) return null;
    return (n * 100).round();
  }

  static String _s(Object? v) => v == null ? '' : '$v'.trim();

  /// Parses the model's reply; null if it isn't the expected JSON.
  static ModelReading? parse(String text) {
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start < 0 || end <= start) return null;
    try {
      final j = jsonDecode(text.substring(start, end + 1));
      if (j is! Map) return null;
      final cls = _s(j['sms_class']);
      if (cls.isEmpty) return null;
      final type = _s(j['type']).toLowerCase();
      final last4 = _s(j['account_last4']).replaceAll(RegExp(r'\D'), '');
      return ModelReading(
        smsClass: cls,
        amount: _paise(j['amount']),
        isDebit: type == 'debit' ? true : type == 'credit' ? false : null,
        merchant: _s(j['merchant']),
        counterpartyType: _s(j['counterparty_type']),
        last4: last4.length > 4 ? last4.substring(last4.length - 4) : last4,
        balance: _paise(j['balance']),
        ref: _s(j['ref']),
        channel: _s(j['channel']),
        category: _s(j['category']),
      );
    } on FormatException {
      return null;
    }
  }
}

/// The model file's state on this phone.
class ModelStatus {
  const ModelStatus({this.present = false, this.sizeBytes = 0, this.loaded = false, this.path = ''});

  final bool present;
  final int sizeBytes;
  final bool loaded;

  /// Where to copy the model file.
  final String path;
}

/// The on-device model, run by llama.cpp inside the app (no network).
class SmsModel {
  SmsModel._();
  static final instance = SmsModel._();

  static const _channel = MethodChannel('katgaya/model');

  static const _prefix = '<|im_start|>system\n$paisaSysParse<|im_end|>\n';

  /// The fixed start of every prompt is evaluated once per load.
  bool _ready = false;
  int? loadMs;

  Future<ModelStatus> status() async {
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('status') ?? const {};
      return ModelStatus(
        present: m['present'] == true,
        sizeBytes: (m['sizeBytes'] as num?)?.toInt() ?? 0,
        loaded: m['loaded'] == true,
        path: m['expectedPath'] as String? ?? '',
      );
    } on MissingPluginException {
      return const ModelStatus();
    }
  }

  /// Loads the model (a few seconds the first time). Returns an error
  /// message, or null when ready.
  Future<String?> load() async {
    if (_ready) return null;
    final r = await _channel.invokeMapMethod<String, Object?>(
            'load', {'prefix': _prefix, 'threads': 4}) ??
        const {};
    if (r['ok'] != true) return r['error'] as String? ?? 'could not load';
    loadMs = ((r['loadMs'] as num?) ?? 0).toInt() + ((r['prefixMs'] as num?) ?? 0).toInt();
    _ready = true;
    return null;
  }

  /// Reads one message. Returns the parsed reading (null if the reply
  /// wasn't usable), the raw reply and how long it took.
  Future<({ModelReading? reading, String raw, int ms})> read(String sender, String text) async {
    final err = await load();
    if (err != null) return (reading: null, raw: 'error: $err', ms: 0);
    final body = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final suffix = '<|im_start|>user\nSender: ${sender.isEmpty ? 'BANK' : sender}\nSMS: $body<|im_end|>\n'
        '<|im_start|>assistant\n<think>\n\n</think>\n\n';
    final r = await _channel.invokeMapMethod<String, Object?>(
            'complete', {'suffix': suffix, 'maxTokens': 220, 'stopAtJson': true}) ??
        const {};
    if (r['ok'] != true) return (reading: null, raw: 'error: ${r['error']}', ms: 0);
    final raw = r['text'] as String? ?? '';
    return (reading: ModelReading.parse(raw), raw: raw, ms: ((r['ms'] as num?) ?? 0).toInt());
  }

  Future<void> unload() async {
    _ready = false;
    await _channel.invokeMethod<Object?>('unload');
  }

  Future<String> engineInfo() async {
    final r = await _channel.invokeMapMethod<String, Object?>('info') ?? const {};
    return r['text'] as String? ?? '';
  }
}
