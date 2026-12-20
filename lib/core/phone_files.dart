import 'package:flutter/services.dart';

/// Files on the phone, through Android's own file screens: no storage
/// permission, the user hands over one file or one folder.
class PhoneFiles {
  const PhoneFiles();

  static const _channel = MethodChannel('katgaya/files');

  /// Asks where to save [bytes] as [name]. The name it was saved as, or
  /// null if the user backed out. Throws [PhoneFileError] if it failed.
  Future<String?> save(String name, String mime, Uint8List bytes) async {
    final r = await _channel.invokeMapMethod<String, Object?>('save', {'name': name, 'mime': mime, 'bytes': bytes});
    if (r == null) return null;
    if (r['error'] != null) throw PhoneFileError(r['error'] as String);
    return r['name'] as String? ?? name;
  }

  /// A folder the app may keep writing to: (address, name to show), or
  /// null if the user backed out.
  Future<(String, String)?> pickFolder() async {
    final r = await _channel.invokeMapMethod<String, Object?>('pickFolder');
    if (r == null) return null;
    if (r['error'] != null) throw PhoneFileError(r['error'] as String);
    return (r['folder'] as String, r['name'] as String);
  }

  /// Writes a new file in [folder]. The name it got (Android adds " (1)"
  /// if one already has it).
  Future<String> writeInFolder(String folder, String name, String mime, Uint8List bytes) async {
    final r = (await _channel.invokeMapMethod<String, Object?>(
        'writeInFolder', {'folder': folder, 'name': name, 'mime': mime, 'bytes': bytes}))!;
    if (r['error'] != null) throw PhoneFileError(r['error'] as String);
    return r['name'] as String;
  }

  /// A PDF's text as the phone reads it, or 'password' / another reason in
  /// the error. Returns (text, error).
  Future<(String?, String?)> pdfText(Uint8List bytes, {String password = ''}) async {
    final r = await _channel.invokeMapMethod<String, Object?>('pdfText', {'bytes': bytes, 'password': password});
    return (r?['text'] as String?, r?['error'] as String?);
  }

  /// One file the user picks: (name, bytes), or null if they backed out.
  Future<(String, Uint8List)?> pick() async {
    final r = await _channel.invokeMapMethod<String, Object?>('pick');
    if (r == null) return null;
    if (r['error'] != null) throw PhoneFileError(r['error'] as String);
    return (r['name'] as String? ?? '', r['bytes'] as Uint8List);
  }
}

class PhoneFileError implements Exception {
  const PhoneFileError(this.reason);

  /// 'gone' when the app may no longer write to a folder.
  final String reason;
  bool get folderGone => reason == 'gone';

  @override
  String toString() => folderGone ? 'KatGaya may no longer write to that folder.' : reason;
}
