import 'dart:convert';
import 'dart:typed_data';

/// Reads the first worksheet of an old-style Excel file (.xls, Excel
/// 97-2003, "BIFF8" inside an OLE2 compound file) into rows of text.
/// Numbers come out as plain decimals; dates as Excel day numbers.
List<List<String>> readXlsRows(Uint8List bytes) {
  final book = _workbookStream(bytes);
  return _biffRows(book);
}

class XlsError implements Exception {
  const XlsError(this.message);
  final String message;
  @override
  String toString() => message;
}

// ------------------------------------------------------- compound file

Uint8List _workbookStream(Uint8List f) {
  final d = ByteData.sublistView(f);
  if (f.length < 512 || d.getUint32(0, Endian.little) != 0xE011CFD0) {
    throw const XlsError('Not an Excel 97-2003 file.');
  }
  final sectorSize = 1 << d.getUint16(0x1E, Endian.little);
  final miniSize = 1 << d.getUint16(0x20, Endian.little);
  final firstDir = d.getUint32(0x30, Endian.little);
  final cutoff = d.getUint32(0x38, Endian.little);
  final firstMiniFat = d.getUint32(0x3C, Endian.little);
  var difatNext = d.getUint32(0x44, Endian.little);

  int offset(int sector) => 512 + sector * sectorSize;
  bool valid(int s) => s < 0xFFFFFFFA && offset(s) + sectorSize <= f.length;

  // The FAT's own sectors: 109 in the header, the rest in DIFAT sectors.
  final fatSectors = <int>[];
  for (var i = 0; i < 109; i++) {
    final s = d.getUint32(0x4C + i * 4, Endian.little);
    if (valid(s)) fatSectors.add(s);
  }
  var guard = 0;
  while (valid(difatNext) && guard++ < 10000) {
    final o = offset(difatNext);
    for (var i = 0; i < sectorSize ~/ 4 - 1; i++) {
      final s = d.getUint32(o + i * 4, Endian.little);
      if (valid(s)) fatSectors.add(s);
    }
    difatNext = d.getUint32(o + sectorSize - 4, Endian.little);
  }
  final fat = <int>[
    for (final s in fatSectors)
      for (var i = 0; i < sectorSize ~/ 4; i++) d.getUint32(offset(s) + i * 4, Endian.little),
  ];

  Uint8List chain(int start, {int? size}) {
    final out = BytesBuilder(copy: false);
    var s = start, n = 0;
    while (valid(s) && n++ < fat.length + 1) {
      out.add(Uint8List.sublistView(f, offset(s), offset(s) + sectorSize));
      s = s < fat.length ? fat[s] : 0xFFFFFFFE;
    }
    final b = out.takeBytes();
    return size == null || size > b.length ? b : Uint8List.sublistView(b, 0, size);
  }

  final dir = chain(firstDir);
  final dd = ByteData.sublistView(dir);
  Uint8List? rootStream;
  for (var o = 0; o + 128 <= dir.length; o += 128) {
    final nameLen = dd.getUint16(o + 0x40, Endian.little);
    final type = dir[o + 0x42];
    if (type == 0 || nameLen < 2) continue;
    final name = String.fromCharCodes([
      for (var i = 0; i < (nameLen - 2) ~/ 2; i++) dd.getUint16(o + i * 2, Endian.little),
    ]);
    final start = dd.getUint32(o + 0x74, Endian.little);
    final size = dd.getUint32(o + 0x78, Endian.little);
    if (type == 5) rootStream = chain(start, size: size);
    if (type == 2 && (name == 'Workbook' || name == 'Book')) {
      if (size >= cutoff) return chain(start, size: size);
      // Small stream: it lives in the mini stream, in 64-byte pieces.
      final miniFatBytes = chain(firstMiniFat);
      final mfd = ByteData.sublistView(miniFatBytes);
      final miniFat = [for (var i = 0; i + 4 <= miniFatBytes.length; i += 4) mfd.getUint32(i, Endian.little)];
      final root = rootStream ?? _rootStream(dir, dd, chain);
      final out = BytesBuilder(copy: false);
      var s = start, n = 0;
      while (s < 0xFFFFFFFA && n++ < miniFat.length + 1 && (s + 1) * miniSize <= root.length) {
        out.add(Uint8List.sublistView(root, s * miniSize, (s + 1) * miniSize));
        s = s < miniFat.length ? miniFat[s] : 0xFFFFFFFE;
      }
      final b = out.takeBytes();
      return Uint8List.sublistView(b, 0, size.clamp(0, b.length));
    }
  }
  throw const XlsError('No workbook found in this Excel file.');
}

Uint8List _rootStream(Uint8List dir, ByteData dd, Uint8List Function(int, {int? size}) chain) {
  for (var o = 0; o + 128 <= dir.length; o += 128) {
    if (dir[o + 0x42] == 5) {
      return chain(dd.getUint32(o + 0x74, Endian.little), size: dd.getUint32(o + 0x78, Endian.little));
    }
  }
  throw const XlsError('Damaged Excel file.');
}

// ---------------------------------------------------------------- BIFF8

class _Rec {
  _Rec(this.type, this.data, this.pos);
  final int type;
  final Uint8List data;
  final int pos;
}

List<_Rec> _records(Uint8List b) {
  final out = <_Rec>[];
  final d = ByteData.sublistView(b);
  var p = 0;
  while (p + 4 <= b.length) {
    final type = d.getUint16(p, Endian.little);
    final len = d.getUint16(p + 2, Endian.little);
    if (p + 4 + len > b.length) break;
    out.add(_Rec(type, Uint8List.sublistView(b, p + 4, p + 4 + len), p));
    p += 4 + len;
  }
  return out;
}

/// Reads BIFF8 unicode strings that may run on across CONTINUE records.
class _Reader {
  _Reader(this.parts);
  final List<Uint8List> parts;
  int part = 0, pos = 0;

  int get _left => parts[part].length - pos;
  void _next() {
    part++;
    pos = 0;
    if (part >= parts.length) throw const XlsError('Damaged text in this Excel file.');
  }

  int u8() {
    if (_left < 1) _next();
    return parts[part][pos++];
  }

  int u16() => u8() | (u8() << 8);
  int u32() => u16() | (u16() << 16);
  void skip(int n) {
    for (var i = 0; i < n; i++) {
      u8();
    }
  }

  String string() {
    final count = u16();
    var flags = u8();
    final rich = flags & 0x08 != 0, ext = flags & 0x04 != 0;
    final runs = rich ? u16() : 0;
    final extLen = ext ? u32() : 0;
    final codes = <int>[];
    while (codes.length < count) {
      if (_left == 0) {
        // The characters continue in the next record, which restates the width.
        _next();
        flags = parts[part][pos++];
      }
      if (flags & 0x01 != 0) {
        codes.add(parts[part][pos] | (parts[part][pos + 1] << 8));
        pos += 2;
      } else {
        codes.add(parts[part][pos++]);
      }
    }
    skip(runs * 4 + extLen);
    return String.fromCharCodes(codes);
  }
}

double _rk(int rk) {
  double v;
  if (rk & 0x02 != 0) {
    v = (rk >> 2).toSigned(30).toDouble();
  } else {
    final bd = ByteData(8)..setUint32(4, rk & 0xFFFFFFFC, Endian.little);
    v = bd.getFloat64(0, Endian.little);
  }
  return rk & 0x01 != 0 ? v / 100 : v;
}

String _num(double v) {
  if (v == v.roundToDouble() && v.abs() < 1e15) return v.toStringAsFixed(0);
  return v.toStringAsFixed(2);
}

List<List<String>> _biffRows(Uint8List book) {
  final recs = _records(book);
  final sst = <String>[];
  var sheetAt = -1;
  for (var i = 0; i < recs.length; i++) {
    final r = recs[i];
    if (r.type == 0x00FC) {
      final parts = [Uint8List.sublistView(r.data, 8)];
      for (var j = i + 1; j < recs.length && recs[j].type == 0x003C; j++) {
        parts.add(recs[j].data);
      }
      final total = ByteData.sublistView(r.data).getUint32(4, Endian.little);
      final reader = _Reader(parts);
      try {
        for (var k = 0; k < total; k++) {
          sst.add(reader.string());
        }
      } on XlsError {
        // Keep what was read.
      } on RangeError {
        // Keep what was read.
      }
    } else if (r.type == 0x0085 && sheetAt < 0) {
      // BOUNDSHEET: the first worksheet (type 0) and where it starts.
      if (r.data.length >= 6 && r.data[5] == 0) {
        sheetAt = ByteData.sublistView(r.data).getUint32(0, Endian.little);
      }
    }
  }
  final cells = <int, Map<int, String>>{};
  void put(int row, int col, String v) => (cells[row] ??= {})[col] = v;
  var inSheet = sheetAt < 0;
  int? pendingRow, pendingCol;
  for (final r in recs) {
    if (!inSheet) {
      if (r.pos == sheetAt) inSheet = true;
      continue;
    }
    final d = ByteData.sublistView(r.data);
    if (r.type == 0x000A && r.pos > sheetAt) break; // EOF of the sheet
    if (r.data.length < 6 && r.type != 0x0207) continue;
    switch (r.type) {
      case 0x00FD: // LABELSST
        final i = d.getUint32(6, Endian.little);
        put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), i < sst.length ? sst[i] : '');
      case 0x0203: // NUMBER
        put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), _num(d.getFloat64(6, Endian.little)));
      case 0x027E: // RK
        put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), _num(_rk(d.getUint32(6, Endian.little))));
      case 0x00BD: // MULRK
        final row = d.getUint16(0, Endian.little);
        var col = d.getUint16(2, Endian.little);
        for (var o = 4; o + 6 <= r.data.length - 2; o += 6) {
          put(row, col++, _num(_rk(d.getUint32(o + 2, Endian.little))));
        }
      case 0x0204: // LABEL
        try {
          put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little),
              _Reader([Uint8List.sublistView(r.data, 6)]).string());
        } on Object {
          // An old 8-bit label.
          final n = d.getUint16(6, Endian.little);
          put(d.getUint16(0, Endian.little), d.getUint16(2, Endian.little),
              latin1.decode(r.data.sublist(8, (8 + n).clamp(0, r.data.length))));
        }
      case 0x0006: // FORMULA: keep the cached result
        final row = d.getUint16(0, Endian.little), col = d.getUint16(2, Endian.little);
        if (r.data.length >= 14 && d.getUint16(12, Endian.little) == 0xFFFF) {
          if (r.data[6] == 0) {
            pendingRow = row;
            pendingCol = col; // the text follows in a STRING record
          }
        } else if (r.data.length >= 14) {
          put(row, col, _num(d.getFloat64(6, Endian.little)));
        }
      case 0x0207: // STRING (a formula's text)
        if (pendingRow != null) {
          try {
            put(pendingRow, pendingCol!, _Reader([r.data]).string());
          } on Object {
            // Skip it.
          }
          pendingRow = null;
        }
    }
  }
  final rows = cells.keys.toList()..sort();
  return [
    for (final row in rows)
      () {
        final m = cells[row]!;
        final width = m.keys.reduce((a, b) => a > b ? a : b) + 1;
        return [for (var c = 0; c < width; c++) m[c] ?? ''];
      }(),
  ];
}
