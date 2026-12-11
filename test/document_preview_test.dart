import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:document_preview/document_preview.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _docx(String bodyXml) {
  final xml = utf8.encode(
    '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
    '<w:body>$bodyXml</w:body></w:document>',
  );
  final archive = Archive()..addFile(ArchiveFile('word/document.xml', xml.length, xml));
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _asset(String name) => File('example/assets/$name').readAsBytesSync();

List<String> _lines(List<DocumentParagraph>? paragraphs) => [
  for (final p in paragraphs!) p.runs.map((r) => r.$1).join(),
];

void main() {
  test('detectDocumentType recognises every sample by content', () {
    const expected = {
      'sample.pdf': DocumentType.pdf,
      'sample.docx': DocumentType.docx,
      'sample.docm': DocumentType.docx,
      'sample.xlsx': DocumentType.xlsx,
      'sample.xlsm': DocumentType.xlsx,
      'sample.pptx': DocumentType.pptx,
      'sample.pptm': DocumentType.pptx,
      'sample.rtf': DocumentType.rtf,
      'sample.csv': DocumentType.csv,
      'sample.tsv': DocumentType.csv,
      'sample.doc': DocumentType.doc,
      'sample.xls': DocumentType.xls,
      'sample.ppt': DocumentType.ppt,
    };
    for (final MapEntry(key: name, value: type) in expected.entries) {
      expect(detectDocumentType(_asset(name), fileName: name), type, reason: name);
    }
    // No signature and no known extension.
    expect(detectDocumentType(ascii.encode('a,b\n1,2')), isNull);
    expect(detectDocumentType(ascii.encode('<html>'), fileName: 'x.pdf'), isNull);
  });

  test('parseDocumentText reads legacy .doc body text', () {
    final lines = _lines(parseDocumentText(_asset('sample.doc')));
    expect(lines, contains('Jane Doe'));
    expect(lines, contains('- Shipped native PDF rendering on Android and iOS.'));
  });

  test('parseDocumentText reads the live slides of a .ppt, not stale fast-save copies', () {
    expect(_lines(parseDocumentText(_asset('sample.ppt'))), [
      'Slide 1',
      'This is a test title',
      'This is a test subtitle',
      'This is on page 1',
      'Slide 2',
      'This is the title on page 2',
      'This is page two',
      'It has several blocks of text',
      'None of them have formatting',
    ]);
  });

  test('parseDocumentText reads .ppt text boxes', () {
    final bytes = File('test/fixtures/with_textbox.ppt').readAsBytesSync();
    expect(_lines(parseDocumentText(bytes)), contains('Hello, World!!!'));
  });

  test('parseDocumentText reads DOCX headings, bold runs and bullets', () {
    final paragraphs = parseDocumentText(
      _docx(
        '<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Experience</w:t></w:r></w:p>'
        '<w:p><w:pPr><w:numPr/></w:pPr><w:r><w:rPr><w:b/></w:rPr><w:t>Lead</w:t></w:r>'
        '<w:r><w:t> engineer</w:t></w:r></w:p>',
      ),
    )!;
    expect(paragraphs, hasLength(2));
    expect(paragraphs[0].heading, isTrue);
    expect(paragraphs[1].bullet, isTrue);
    expect(paragraphs[1].runs, [('Lead', true), (' engineer', false)]);
  });

  test('parseDocumentText reads RTF and skips the font table', () {
    final paragraphs = parseDocumentText(
      ascii.encode(r"{\rtf1{\fonttbl{\f0 Arial;}}\b Name\b0  here\par caf\'e9\par}"),
    )!;
    expect(paragraphs.map((p) => p.runs.map((r) => r.$1).join()), ['Name here', 'café']);
    expect(paragraphs[0].runs.first, ('Name', true));
  });

  test('parseDocumentText rejects other formats', () {
    expect(parseDocumentText(ascii.encode('%PDF-1.7')), isNull);
  });

  test('currentDocumentPage tracks the page under the viewport middle', () {
    // 3 pages of 500px, 12px gaps, 12px padding: extent = 24 + 1500 + 24.
    int page(double offset) => currentDocumentPage(
      offset: offset,
      viewport: 400,
      contentExtent: 1548,
      pageCount: 3,
      padding: 12,
      gap: 12,
    );
    expect(page(0), 1);
    expect(page(400), 2);
    expect(page(1148), 3);
    expect(page(-100), 1); // iOS bounce
    expect(page(5000), 3);
  });

  test('DocumentType picker lists: every format, no duplicates, combinable', () {
    for (final t in DocumentType.values) {
      expect(t.extensions, isNotEmpty, reason: '$t');
      expect(t.mimeTypes, isNotEmpty, reason: '$t');
      expect(t.uniformTypeIdentifiers, isNotEmpty, reason: '$t');
    }
    for (final list in [
      DocumentType.values.extensions,
      DocumentType.values.mimeTypes,
      DocumentType.values.uniformTypeIdentifiers,
    ]) {
      expect(list.toSet(), hasLength(list.length));
    }
    const types = [DocumentType.pdf, DocumentType.rtf];
    expect(types.extensions, ['pdf', 'rtf']);
    expect(types.mimeTypes, contains('text/rtf'));
    expect(types.uniformTypeIdentifiers, ['com.adobe.pdf', 'public.rtf']);
  });
}
