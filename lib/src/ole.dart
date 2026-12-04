import 'dart:typed_data';

import 'text.dart';

const _endOfChain = 0xFFFFFFFA; // ids at or above this are markers, not sectors

/// Streams of an OLE compound file (legacy .doc/.xls/.ppt) by name, or null when
/// [bytes] aren't one. Flat: storage nesting is ignored, which is all the
/// top-level streams used here need.
Map<String, Uint8List>? readCompoundFile(Uint8List bytes) {
  if (!isCompoundFile(bytes) || bytes.length < 512) return null;
  try {
    final d = ByteData.sublistView(bytes);
    int u32(ByteData data, int offset) => data.getUint32(offset, Endian.little);
    final sectorSize = 1 << d.getUint16(30, Endian.little);
    final miniSectorSize = 1 << d.getUint16(32, Endian.little);
    final cutoff = u32(d, 56);

    Uint8List sector(int id) {
      final start = (id + 1) * sectorSize;
      if (start + sectorSize > bytes.length) throw const FormatException('sector out of range');
      return Uint8List.sublistView(bytes, start, start + sectorSize);
    }

    List<int> words(Uint8List data) {
      final view = ByteData.sublistView(data);
      return [for (var i = 0; i + 4 <= data.length; i += 4) u32(view, i)];
    }

    // FAT sector ids: 109 in the header, the rest in a chain of DIFAT sectors.
    final fatIds = [for (var i = 0; i < 109; i++) u32(d, 76 + i * 4)];
    for (var id = u32(d, 68), guard = 0; id < _endOfChain && guard < 1 << 16; guard++) {
      final ids = words(sector(id));
      fatIds.addAll(ids.take(ids.length - 1));
      id = ids.last;
    }
    final fat = [for (final id in fatIds.where((id) => id < _endOfChain)) ...words(sector(id))];

    Uint8List chain(List<int> table, int start, Uint8List Function(int) read) {
      final out = BytesBuilder(copy: false);
      for (var id = start, n = 0; id < _endOfChain && id < table.length && n <= table.length; n++) {
        out.add(read(id));
        id = table[id];
      }
      return out.takeBytes();
    }

    final dir = chain(fat, u32(d, 48), sector);
    final miniFat = words(chain(fat, u32(d, 60), sector));
    final dirView = ByteData.sublistView(dir);
    final miniStream = dir.length >= 128 ? chain(fat, u32(dirView, 116), sector) : Uint8List(0);
    Uint8List miniSector(int id) {
      final start = id * miniSectorSize;
      if (start + miniSectorSize > miniStream.length) throw const FormatException('mini sector');
      return Uint8List.sublistView(miniStream, start, start + miniSectorSize);
    }

    final streams = <String, Uint8List>{};
    for (var o = 0; o + 128 <= dir.length; o += 128) {
      if (dir[o + 66] != 2) continue; // 2 = stream
      final nameBytes = dir.getRange(
        o,
        o + (dirView.getUint16(o + 64, Endian.little) - 2).clamp(0, 64),
      );
      final name = String.fromCharCodes(
        Uint16List.view(Uint8List.fromList(nameBytes.toList()).buffer),
      );
      final start = u32(dirView, o + 116);
      final size = u32(dirView, o + 120); // low dword; v3 files may leave junk in the high one
      final data = size < cutoff ? chain(miniFat, start, miniSector) : chain(fat, start, sector);
      streams[name] = Uint8List.sublistView(data, 0, size.clamp(0, data.length));
    }
    return streams;
  } catch (_) {
    return null; // truncated or malformed
  }
}

/// D0 CF 11 E0 A1 B1 1A E1: the OLE compound file signature.
bool isCompoundFile(List<int> bytes) {
  const sig = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
  if (bytes.length < sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (bytes[i] != sig[i]) return false;
  }
  return true;
}

String _utf16(Uint8List data, int offset, int chars) {
  final view = ByteData.sublistView(data, offset, offset + chars * 2);
  return String.fromCharCodes([
    for (var i = 0; i < chars; i++) view.getUint16(i * 2, Endian.little),
  ]);
}

String _cp1252(Uint8List data, int offset, int length) =>
    data.sublist(offset, offset + length).map(cp1252Char).join();

DocumentParagraph _plain(String text, {bool heading = false}) =>
    (runs: [(text, heading)], heading: heading, bullet: false);

/// Main-body text of a Word 97-2003 .doc, from its piece table. Text only: no
/// formatting, tables flatten to tab-separated lines. Null when unreadable or
/// encrypted.
// ponytail: text-level only; iOS shows the real layout via WKWebView instead.
List<DocumentParagraph>? parseDoc(Map<String, Uint8List> streams) {
  final word = streams['WordDocument'];
  if (word == null || word.length < 0x22) return null;
  try {
    final w = ByteData.sublistView(word);
    int wu16(int o) => w.getUint16(o, Endian.little);
    int wu32(int o) => w.getUint32(o, Endian.little);
    if (wu16(0) != 0xA5EC) return null;
    final flags = wu16(0x0A);
    if (flags & 0x0100 != 0) return null; // fEncrypted
    final table = streams[flags & 0x0200 != 0 ? '1Table' : '0Table'];
    if (table == null) return null;
    final t = ByteData.sublistView(table);

    // FIB: FibBase (32) | csw + FibRgW | cslw + FibRgLw | cbRgFcLcb + FibRgFcLcb.
    var o = 32;
    o += 2 + wu16(o) * 2;
    final rgLw = o + 2;
    o += 2 + wu16(o) * 4;
    final ccpText = wu32(rgLw + 3 * 4);
    if (wu16(o) < 34) return null;
    final fcClx = wu32(o + 2 + 33 * 8);
    final lcbClx = wu32(o + 2 + 33 * 8 + 4);

    // Clx: skip Prc entries (0x01), then the piece table (0x02).
    var p = fcClx;
    final end = fcClx + lcbClx;
    while (p < end && table[p] == 0x01) {
      p += 3 + t.getUint16(p + 1, Endian.little);
    }
    if (p >= end || table[p] != 0x02) return null;
    final lcb = t.getUint32(p + 1, Endian.little);
    p += 5;
    final pieces = (lcb - 4) ~/ 12;

    final text = StringBuffer();
    for (var i = 0; i < pieces; i++) {
      final cpStart = t.getUint32(p + i * 4, Endian.little);
      if (cpStart >= ccpText) break;
      final cpEnd = t.getUint32(p + (i + 1) * 4, Endian.little).clamp(cpStart, ccpText);
      final fc = t.getUint32(p + (pieces + 1) * 4 + i * 8 + 2, Endian.little);
      final length = cpEnd - cpStart;
      text.write(
        fc & 0x40000000 != 0
            ? _cp1252(word, (fc & 0x3FFFFFFF) ~/ 2, length)
            : _utf16(word, fc, length),
      );
    }
    return _wordParagraphs(text.toString());
  } catch (_) {
    return null;
  }
}

/// Splits Word's special characters into paragraphs: field codes dropped (results
/// kept), cell marks to tabs, object anchors removed.
List<DocumentParagraph>? _wordParagraphs(String raw) {
  final out = StringBuffer();
  final fields = <bool>[]; // true while inside a field's code part
  for (final c in raw.runes) {
    switch (c) {
      case 0x13:
        fields.add(true);
      case 0x14:
        if (fields.isNotEmpty) fields[fields.length - 1] = false;
      case 0x15:
        if (fields.isNotEmpty) fields.removeLast();
      default:
        if (fields.contains(true)) continue;
        out.write(switch (c) {
          0x07 => '\t', // cell / row end
          0x0B => '\n', // line break
          0x0C || 0x0D => '\r', // page / section break, paragraph end
          0x1E => '-', // non-breaking hyphen
          0x01 || 0x08 || 0x1F => '', // picture, drawing anchor, soft hyphen
          _ => String.fromCharCode(c),
        });
    }
  }
  final paragraphs = [
    for (final line in out.toString().split('\r'))
      if (line.replaceAll('\t', ' ').trim().isNotEmpty)
        _plain(line.replaceAll(RegExp(r'\t+$'), '')),
  ];
  return paragraphs.isEmpty ? null : paragraphs;
}

/// Slide text of a PowerPoint 97-2003 .ppt, one "Slide n" heading per slide.
/// Null when unreadable or text-free.
// ponytail: text only; iOS shows the real slides via WKWebView instead.
List<DocumentParagraph>? parsePpt(Map<String, Uint8List> streams) {
  final data = streams['PowerPoint Document'];
  final user = streams['Current User'];
  if (data == null || user == null || user.length < 20) return null;
  try {
    final view = ByteData.sublistView(data);
    int u16(int o) => view.getUint16(o, Endian.little);
    int u32(int o) => view.getUint32(o, Endian.little);

    // Fast saves append edits, so the stream holds stale copies. The live document
    // is found via Current User -> UserEditAtom chain -> persist directory.
    final persist = <int, int>{}; // persist id -> record offset
    final edits = <int>[];
    var edit = ByteData.sublistView(user).getUint32(16, Endian.little); // offsetToCurrentEdit
    while (edit != 0 && !edits.contains(edit) && edit + 28 <= data.length) {
      edits.add(edit);
      edit = u32(edit + 8 + 8); // offsetLastEdit; 0 ends the chain
    }
    if (edits.isEmpty) return null;
    for (final edit in edits.reversed) {
      // Oldest first, so newer entries win.
      final dir = u32(edit + 8 + 12);
      final end = dir + 8 + u32(dir + 4);
      for (var p = dir + 8; p + 4 <= end;) {
        final header = u32(p);
        final first = header & 0xFFFFF;
        final count = header >> 20;
        for (var i = 0; i < count; i++) {
          persist[first + i] = u32(p + 4 + i * 4);
        }
        p += 4 + count * 4;
      }
    }
    final document = persist[u32(edits.first + 8 + 16)]; // docPersistIdRef
    if (document == null) return null;

    final slides = <List<String>>[];
    void collect(int start, int end, List<String> into, {bool inList = false}) {
      for (var p = start; p + 8 <= end;) {
        final verInst = u16(p);
        final type = u16(p + 2);
        final body = p + 8;
        final next = body + u32(p + 4);
        if (next > end) return;
        if (verInst & 0xF == 0xF) {
          // SlideListWithText instance 0 holds slide text (1 = masters, 2 = notes).
          if (type == 0x0FF0) {
            if (verInst >> 4 == 0) collect(body, next, into, inList: true);
          } else {
            collect(body, next, into, inList: inList);
          }
        } else if (inList && type == 0x03F3) {
          // SlidePersistAtom: the next slide. Its own container holds text boxes.
          slides.add([]);
          final slide = persist[u32(body)];
          if (slide != null && slide + 8 <= data.length) {
            collect(slide + 8, slide + 8 + u32(slide + 4), slides.last);
          }
        } else if (type == 0x0FA0 || type == 0x0FA8) {
          final length = next - body;
          (inList && slides.isNotEmpty ? slides.last : into).add(
            type == 0x0FA0 ? _utf16(data, body, length ~/ 2) : _cp1252(data, body, length),
          );
        }
        p = next;
      }
    }

    collect(document + 8, document + 8 + u32(document + 4), []);
    final paragraphs = <DocumentParagraph>[];
    for (final (i, texts) in slides.indexed) {
      final lines = [
        for (final text in texts.toSet())
          for (final line in text.split(RegExp('[\r\v]')))
            if (line.trim().isNotEmpty) line.trim(),
      ];
      if (lines.isEmpty) continue;
      paragraphs
        ..add(_plain('Slide ${i + 1}', heading: true))
        ..addAll(lines.map(_plain));
    }
    return paragraphs.isEmpty ? null : paragraphs;
  } catch (_) {
    return null;
  }
}

/// Which legacy Office format the streams belong to: 'doc', 'xls', 'ppt' or null.
String? compoundFileKind(Map<String, Uint8List> streams) {
  if (streams.containsKey('WordDocument')) return 'doc';
  if (streams.containsKey('Workbook') || streams.containsKey('Book')) return 'xls';
  if (streams.containsKey('PowerPoint Document')) return 'ppt';
  return null;
}
