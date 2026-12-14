import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'ole.dart';

/// One paragraph of a document: its runs as (text, bold) pairs.
typedef DocumentParagraph = ({List<(String, bool)> runs, bool heading, bool bullet});

// ponytail: text-level fidelity only (no images, columns or exact layout).
// Upgrade path: server-side DOC/DOCX/RTF->PDF conversion, rendered like any other PDF.

/// File formats this package previews. Macro-enabled variants (.docm, .xlsm,
/// .pptm) are the same containers as their plain twins, and [csv] covers TSV.
///
/// Each lists what file pickers need: [extensions], [mimeTypes] (Android, which
/// greys out files whose provider reports another variant, hence several per format)
/// and [uniformTypeIdentifiers] (iOS, which ignores extensions). With file_selector:
///
/// ```dart
/// const types = [DocumentType.pdf, DocumentType.docx, DocumentType.doc, DocumentType.rtf];
/// XTypeGroup(
///   label: 'documents',
///   extensions: types.extensions,
///   mimeTypes: types.mimeTypes,
///   uniformTypeIdentifiers: types.uniformTypeIdentifiers,
/// );
/// ```
enum DocumentType {
  pdf(['pdf'], ['application/pdf'], ['com.adobe.pdf']),
  docx(
    ['docx', 'docm'],
    [
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'application/vnd.ms-word.document.macroEnabled.12',
    ],
    [
      'org.openxmlformats.wordprocessingml.document',
      'org.openxmlformats.wordprocessingml.document.macroenabled',
    ],
  ),
  xlsx(
    ['xlsx', 'xlsm'],
    [
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-excel.sheet.macroEnabled.12',
    ],
    [
      'org.openxmlformats.spreadsheetml.sheet',
      'org.openxmlformats.spreadsheetml.sheet.macroenabled',
    ],
  ),
  pptx(
    ['pptx', 'pptm'],
    [
      'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      'application/vnd.ms-powerpoint.presentation.macroEnabled.12',
    ],
    [
      'org.openxmlformats.presentationml.presentation',
      'org.openxmlformats.presentationml.presentation.macroenabled',
    ],
  ),
  rtf(['rtf'], ['application/rtf', 'text/rtf', 'application/x-rtf', 'text/richtext'], [
    'public.rtf',
  ]),
  csv(
    ['csv', 'tsv'],
    ['text/csv', 'text/comma-separated-values', 'application/csv', 'text/tab-separated-values'],
    ['public.comma-separated-values-text', 'public.tab-separated-values-text'],
  ),
  doc(['doc'], ['application/msword'], ['com.microsoft.word.doc']),
  xls(['xls'], ['application/vnd.ms-excel'], ['com.microsoft.excel.xls']),
  ppt(['ppt'], ['application/vnd.ms-powerpoint'], ['com.microsoft.powerpoint.ppt']);

  const DocumentType(this.extensions, this.mimeTypes, this.uniformTypeIdentifiers);

  /// File extensions, without the dot.
  final List<String> extensions;

  /// Every MIME type file providers use for it.
  final List<String> mimeTypes;

  /// Apple Uniform Type Identifiers.
  final List<String> uniformTypeIdentifiers;
}

/// The picker lists of several [DocumentType]s together.
extension DocumentTypeList on Iterable<DocumentType> {
  List<String> get extensions => [for (final t in this) ...t.extensions];
  List<String> get mimeTypes => [for (final t in this) ...t.mimeTypes];
  List<String> get uniformTypeIdentifiers => [for (final t in this) ...t.uniformTypeIdentifiers];
}

/// Format of a document from its bytes: magic bytes, zip entries (DOCX/XLSX/PPTX)
/// and OLE streams (DOC/XLS/PPT). CSV and TSV have no signature, so they are
/// recognised by the [fileName] extension. Null when unsupported.
DocumentType? detectDocumentType(Uint8List bytes, {String? fileName}) {
  if (_startsWith(bytes, '%PDF-')) return DocumentType.pdf;
  if (_startsWith(bytes, r'{\rtf')) return DocumentType.rtf;
  if (_startsWith(bytes, 'PK')) {
    try {
      final names = ZipDecoder().decodeBytes(bytes).files.map((f) => f.name);
      if (names.any((n) => n.startsWith('word/'))) return DocumentType.docx;
      if (names.any((n) => n.startsWith('xl/'))) return DocumentType.xlsx;
      if (names.any((n) => n.startsWith('ppt/'))) return DocumentType.pptx;
    } catch (_) {}
    return null; // some other zip, or a broken one
  }
  if (isCompoundFile(bytes)) {
    final streams = readCompoundFile(bytes);
    return switch (streams == null ? null : compoundFileKind(streams)) {
      'doc' => DocumentType.doc,
      'xls' => DocumentType.xls,
      'ppt' => DocumentType.ppt,
      _ => null,
    };
  }
  final ext = fileName?.split('.').last.toLowerCase();
  return ext == 'csv' || ext == 'tsv' ? DocumentType.csv : null;
}

/// Text of a DOCX, RTF, DOC or PPT document: the fallback when no renderer can
/// draw it. Null for any other format or an unreadable file. Pure, so it can run
/// in `compute`.
List<DocumentParagraph>? parseDocumentText(Uint8List bytes) {
  if (_startsWith(bytes, 'PK')) return parseDocx(bytes); // DOCX is a zip
  if (_startsWith(bytes, r'{\rtf')) return parseRtf(bytes);
  final streams = isCompoundFile(bytes) ? readCompoundFile(bytes) : null;
  if (streams == null) return null;
  return switch (compoundFileKind(streams)) {
    'doc' => parseDoc(streams),
    'ppt' => parsePpt(streams),
    _ => null,
  };
}

bool _startsWith(Uint8List bytes, String prefix) =>
    bytes.length >= prefix.length && String.fromCharCodes(bytes.take(prefix.length)) == prefix;

/// Minimal DOCX reader: keeps text, bold, headings and bullets; tables flatten into
/// paragraphs. Null when [bytes] aren't a readable DOCX.
List<DocumentParagraph>? parseDocx(Uint8List bytes) {
  try {
    final entry = ZipDecoder().decodeBytes(bytes).findFile('word/document.xml');
    if (entry == null) return null;
    final body = XmlDocument.parse(
      utf8.decode(entry.content, allowMalformed: true),
    ).findAllElements('w:body');
    if (body.isEmpty) return null;

    final paragraphs = <DocumentParagraph>[];
    for (final p in body.first.findAllElements('w:p')) {
      final runs = <(String, bool)>[];
      // Runs sit directly in the paragraph or inside links / tracked insertions.
      final runElements = p.childElements.expand(
        (e) => const {'w:hyperlink', 'w:ins', 'w:smartTag'}.contains(e.name.qualified)
            ? e.findElements('w:r')
            : [e],
      );
      for (final r in runElements.where((e) => e.name.qualified == 'w:r')) {
        final bold = _isOn(r.getElement('w:rPr')?.getElement('w:b'));
        final text = StringBuffer();
        for (final node in r.childElements) {
          switch (node.name.qualified) {
            case 'w:t':
              text.write(node.innerText);
            case 'w:tab':
              text.write('\t');
            case 'w:br' || 'w:cr':
              text.write('\n');
          }
        }
        if (text.isNotEmpty) runs.add((text.toString(), bold));
      }
      if (runs.every((run) => run.$1.trim().isEmpty)) continue;

      final props = p.getElement('w:pPr');
      final style = props?.getElement('w:pStyle')?.getAttribute('w:val')?.toLowerCase() ?? '';
      paragraphs.add((
        runs: runs,
        heading: style.startsWith('heading') || style == 'title',
        bullet: props?.getElement('w:numPr') != null || style.contains('list'),
      ));
    }
    return paragraphs.isEmpty ? null : paragraphs;
  } catch (_) {
    return null; // not a zip, or malformed XML
  }
}

/// `<w:b/>` and `<w:b w:val="true|1"/>` mean bold; `w:val="false|0"` turns it off.
bool _isOn(XmlElement? toggle) {
  if (toggle == null) return false;
  final value = toggle.getAttribute('w:val');
  return value == null || value == 'true' || value == '1';
}

/// Minimal RTF reader: keeps text, bold, bullets and outline-level headings; skips
/// font/colour/style tables, images and other hidden destinations. Null when
/// [bytes] aren't RTF or hold no text.
List<DocumentParagraph>? parseRtf(Uint8List bytes) {
  // RTF is 7-bit ASCII; anything beyond comes as \'hh or \uN escapes.
  final src = latin1.decode(bytes, allowInvalid: true);
  if (!src.startsWith(r'{\rtf')) return null;

  final paragraphs = <DocumentParagraph>[];
  var runs = <(String, bool)>[];
  var heading = false;
  var bullet = false;

  // Per-group state, restored when the group closes.
  var bold = false;
  var skip = false; // inside a destination whose text isn't shown
  var unicodeSkip = 1; // \ucN: fallback chars that follow each \uN
  final stack = <(bool, bool, int)>[];
  var pendingFallback = 0; // fallback chars still to drop after a \uN

  void emit(String text) {
    if (skip) return;
    if (pendingFallback > 0) {
      pendingFallback--;
      return;
    }
    if (runs.isNotEmpty && runs.last.$2 == bold) {
      runs[runs.length - 1] = (runs.last.$1 + text, bold);
    } else {
      runs.add((text, bold));
    }
  }

  void endParagraph() {
    if (runs.any((run) => run.$1.trim().isNotEmpty)) {
      paragraphs.add((runs: runs, heading: heading, bullet: bullet));
    }
    runs = <(String, bool)>[];
  }

  var i = 0;
  while (i < src.length) {
    final c = src[i];
    if (c == '{') {
      stack.add((bold, skip, unicodeSkip));
      i++;
    } else if (c == '}') {
      if (stack.isNotEmpty) (bold, skip, unicodeSkip) = stack.removeLast();
      i++;
    } else if (c == '\r' || c == '\n') {
      i++; // raw line breaks are formatting only
    } else if (c != r'\') {
      emit(c);
      i++;
    } else {
      i++;
      if (i >= src.length) break;
      final next = src[i];
      if (next == "'") {
        final code = int.tryParse(src.substring(i + 1, (i + 3).clamp(0, src.length)), radix: 16);
        if (code != null) emit(cp1252Char(code));
        i += 3;
      } else if (!_isLetter(next)) {
        // Control symbol.
        switch (next) {
          case r'\' || '{' || '}':
            emit(next);
          case '~':
            emit(' ');
          case '_':
            emit('-');
          case '*':
            skip = true; // optional destination this reader doesn't know
          case '\n' || '\r':
            endParagraph();
        }
        i++;
      } else {
        // Control word: letters, optional signed number, optional space delimiter.
        final start = i;
        while (i < src.length && _isLetter(src[i])) {
          i++;
        }
        final word = src.substring(start, i);
        final numStart = i;
        if (i < src.length && src[i] == '-') i++;
        while (i < src.length && _isDigit(src[i])) {
          i++;
        }
        final param = int.tryParse(src.substring(numStart, i));
        if (i < src.length && src[i] == ' ') i++;

        switch (word) {
          case 'par' || 'sect' || 'page' || 'row':
            endParagraph();
          case 'line':
            emit('\n');
          case 'tab' || 'cell':
            emit('\t');
          case 'pard':
            heading = false;
            bullet = false;
          case 'ls' || 'ilvl' || 'pnlvlblt':
            bullet = true;
          case 'outlinelevel':
            heading = true;
          case 'b':
            bold = param != 0;
          case 'plain':
            bold = false;
          case 'uc':
            unicodeSkip = param ?? 1;
          case 'u':
            if (param != null) {
              emit(String.fromCharCode(param < 0 ? param + 65536 : param));
              pendingFallback = unicodeSkip;
            }
          case 'bullet':
            emit('•');
          case 'emdash':
            emit('—');
          case 'endash':
            emit('–');
          case 'lquote':
            emit('‘');
          case 'rquote':
            emit('’');
          case 'ldblquote':
            emit('“');
          case 'rdblquote':
            emit('”');
          case 'listtext' || 'pntext':
            bullet = true;
            skip = true; // the marker glyph itself; the UI draws its own bullet
          case 'fonttbl' ||
              'colortbl' ||
              'stylesheet' ||
              'info' ||
              'pict' ||
              'object' ||
              'header' ||
              'headerl' ||
              'headerr' ||
              'headerf' ||
              'footer' ||
              'footerl' ||
              'footerr' ||
              'footerf' ||
              'listtable' ||
              'listoverridetable' ||
              'rsidtbl' ||
              'generator' ||
              'xmlnstbl' ||
              'themedata' ||
              'colorschememapping' ||
              'datastore' ||
              'latentstyles' ||
              'fldinst' ||
              'filetbl' ||
              'revtbl':
            skip = true;
        }
      }
    }
  }
  endParagraph();
  return paragraphs.isEmpty ? null : paragraphs;
}

bool _isLetter(String c) => (c.codeUnitAt(0) | 0x20) >= 0x61 && (c.codeUnitAt(0) | 0x20) <= 0x7A;

bool _isDigit(String c) => c.codeUnitAt(0) >= 0x30 && c.codeUnitAt(0) <= 0x39;

/// \'hh bytes are Windows-1252 in practice; it differs from Latin-1 only in 0x80-0x9F.
String cp1252Char(int code) => switch (code) {
  0x80 => '€',
  0x85 => '…',
  0x91 => '‘',
  0x92 => '’',
  0x93 => '“',
  0x94 => '”',
  0x95 => '•',
  0x96 => '–',
  0x97 => '—',
  0x99 => '™',
  _ => String.fromCharCode(code),
};
