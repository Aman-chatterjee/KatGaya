/// Email bodies as plain lines of text, for the same readers as SMS.
library;

const _entities = {
  'nbsp': ' ', 'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", '#39': "'",
  'rsquo': "'", 'lsquo': "'", 'rdquo': '"', 'ldquo': '"', 'ndash': '-', 'mdash': '-',
  'bull': '•', 'middot': '·', 'hellip': '...', 'zwnj': '', 'zwj': '', 'shy': '',
};

String _entity(String name) {
  final known = _entities[name.toLowerCase()];
  if (known != null) return known;
  final hex = RegExp(r'^#[xX]([0-9a-fA-F]+)$').firstMatch(name);
  final dec = RegExp(r'^#(\d+)$').firstMatch(name);
  final code = hex != null ? int.tryParse(hex.group(1)!, radix: 16) : dec != null ? int.tryParse(dec.group(1)!) : null;
  if (code == null || code > 0x10FFFF) return ' ';
  return String.fromCharCode(code);
}

/// "<tr><td>Amount</td><td>₹ 500</td></tr>" → "Amount ₹ 500", one line per
/// row or paragraph.
String htmlToText(String html) {
  var s = html
      .replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ' ')
      .replaceAll(RegExp(r'<(style|script|head|title)[^>]*>.*?</\1>', caseSensitive: false, dotAll: true), ' ')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</(p|div|tr|li|h[1-6]|table|section)>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</t[dh]>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ');
  s = s.replaceAllMapped(RegExp(r'&(#?[A-Za-z0-9]+);'), (m) => _entity(m.group(1)!));
  return cleanMailText(s);
}

/// Tidies spacing, drops empty lines and quoted links.
String cleanMailText(String s) => s
    .replaceAll('\r', '')
    .replaceAll(RegExp(r'https?://\S+'), ' ')
    .replaceAll(RegExp(r'[ \t\u00a0\u200b]+'), ' ')
    .split('\n')
    .map((l) => l.trim())
    .where((l) => l.isNotEmpty)
    .join('\n');
