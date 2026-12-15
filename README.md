# document_preview

[![pub package](https://img.shields.io/pub/v/document_preview.svg)](https://pub.dev/packages/document_preview)
[![CI](https://github.com/loud-at-heart/document_preview/actions/workflows/ci.yml/badge.svg)](https://github.com/loud-at-heart/document_preview/actions/workflows/ci.yml)
[![pub points](https://img.shields.io/pub/points/document_preview)](https://pub.dev/packages/document_preview/score)
[![pub likes](https://img.shields.io/pub/likes/document_preview)](https://pub.dev/packages/document_preview/score)
[![downloads](https://img.shields.io/pub/dm/document_preview)](https://pub.dev/packages/document_preview/score)
[![platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20macOS%20%7C%20web-blue)](https://pub.dev/packages/document_preview)
[![license: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

Offline document preview for Flutter on Android, iOS, macOS and web. Nothing is uploaded; no network is used.

<p>
  <img src="https://raw.githubusercontent.com/loud-at-heart/document_preview/main/screenshots/01_gallery.png" width="250" alt="Samples gallery with first-page thumbnails of PDF, Word and other documents">
  <img src="https://raw.githubusercontent.com/loud-at-heart/document_preview/main/screenshots/08_search.gif" width="250" alt="Typing a search in a Word document: matches highlighted, with a count and next/previous">
  <img src="https://raw.githubusercontent.com/loud-at-heart/document_preview/main/screenshots/05_password.png" width="250" alt="Password prompt for a protected PDF">
</p>

| Format | Preview | Thumbnail |
|---|---|---|
| `.pdf` | OS renderer (Android `PdfRenderer`, iOS/macOS PDFKit; pdf.js on web) → page images in a Flutter list; password-protected PDFs too | ✓ |
| `.docx` `.docm` | bundled [docx-preview](https://github.com/VolodymyrBaydalka/docxjs) in a WebView (an iframe on web); text fallback | ✓ (not web) |
| `.xlsx` `.xlsm` `.xls` | bundled [SheetJS CE](https://sheetjs.com) in a WebView: values, merges, number formats; cell styles for `.xlsx`/`.xlsm` | ✓ (not web) |
| `.csv` `.tsv` | SheetJS, recognised by file extension | ✓ (not web) |
| `.pptx` `.pptm` | bundled [pptx-renderer](https://github.com/aiden0z/pptx-renderer) in a WebView | ✓ (not web) |
| `.rtf` | bundled [rtf.js](https://github.com/tbluemel/rtf.js) in a WebView; text fallback | ✓ (not web) |
| `.doc` `.ppt` | iOS: WKWebView's native Office rendering. Android, macOS, web: text only, read in Dart | iOS, macOS (Quick Look) |

Formats are detected from file content (magic bytes, zip entries, OLE streams), so a
wrong or missing extension is fine, except for CSV/TSV.

Every format is searchable with highlights, a match count and next/previous, except
`.doc`/`.ppt` on iOS (drawn by Apple's viewer). The JS renderers load only when their
format is opened. The bundled [pdf.js](https://mozilla.github.io/pdf.js/) is used only
where the OS can't do it: protected PDFs and PDF search before Android 15, and every
PDF on web.

## Usage

```dart
// Full preview: loading / loaded / unavailable states, "Page x of y" badge.
late final Future<File?> file = downloadOrPick(); // create once, not in build
DocumentPreview(file: file);

// From memory, on any platform; the only way on web (no file paths there). The name's
// extension tells CSV/TSV apart; other formats are detected from the content.
late final Future<Uint8List?> bytes = fetchBytes();
DocumentPreview(bytes: bytes, fileName: 'report.xlsx');

// First-page thumbnail, with your own fallback while loading or on failure.
DocumentThumbnail(load: () async => file, fallback: const Icon(Icons.description));
DocumentThumbnail(loadBytes: () => bytes, fileName: 'report.pdf', fallback: ...);

// Lower level.
final pdf = await DocumentRenderer.renderPdf(file, width: 1080); // JPEG pages
final hits = await DocumentRenderer.searchPdf(file, 'invoice'); // pages + rectangles
final type = detectDocumentType(bytes, fileName: file.path); // DocumentType.xlsx, ...

// File pickers (e.g. file_selector's XTypeGroup): extensions, MIME types, iOS UTIs.
const types = [DocumentType.pdf, DocumentType.docx, DocumentType.doc, DocumentType.rtf];
XTypeGroup(label: 'documents', extensions: types.extensions,
    mimeTypes: types.mimeTypes, uniformTypeIdentifiers: types.uniformTypeIdentifiers);
```

Pinch or double-tap to zoom. Links tapped inside a document open in the system browser or app.

### Search

```dart
final search = DocumentPreviewController(); // dispose it with your State

// Find bar like a browser's: [query] 3/12 | ↑ ↓ ⋮ ✕ (⋮: match case, whole words).
AppBar(automaticallyImplyLeading: false, title: DocumentSearchBar(controller: search, onClose: ...));
DocumentPreview(file: file, controller: search);

// Or drive it yourself:
await search.search('total', caseSensitive: false, wholeWord: true);
search.matchCount; search.currentMatch; search.next(); search.previous(); search.clear();
```

Every match is highlighted and the current one is scrolled into view. The query is
literal text, case-insensitive by default. Long PDFs are searched in batches: the count
grows (shown as "3/12+") until `isSearching` is false. Spreadsheets search every row,
including those not drawn yet.

### Pages and zoom

```dart
final controller = DocumentPreviewController(); // the same one searches
DocumentPreview(
  file: file,
  controller: controller,
  onPageChanged: (page, pageCount) => print('$page / $pageCount'),
);

controller.currentPage; controller.pageCount; // listen to the controller for changes
await controller.jumpToPage(5); // or animate: false
controller.zoomIn(); controller.zoomOut(); controller.resetZoom(); // 1x (fit) to 5x
```

Pages are PDF pages, DOCX pages (as Word last laid them out), slides and sheets; an RTF is
one page. The text-only fallback and legacy DOC/PPT on iOS have no pages (`pageCount` 0).

### Password-protected PDFs

The preview asks for the password, says when it's wrong, and opens the PDF. Pass
`password:` to try one first, `passwordBuilder:` for your own prompt, `passwordIcon:`, or the `password*`
texts to translate the default one. `DocumentRenderer.renderPdf` and `searchPdf` throw
`DocumentPasswordException` (`incorrect: true` for a wrong password).

### Theming and custom states

Colours and text styles follow your app's `ColorScheme` and `TextTheme`, light and dark.
Restyle every preview with a theme extension; unset fields keep their defaults:

```dart
ThemeData(extensions: const [
  DocumentPreviewTheme(
    backgroundColor: Colors.white,
    borderRadius: 0,
    highlightColor: Color(0x6600B0FF),
    currentHighlightColor: Color(0xAA0091EA),
  ),
]);
```

`DocumentPreviewTheme` also covers the spinner, titles and messages, icons and their
circle, the password field and button, the page badge, scrollbar, page corners and shadow, and the thumbnail background. Replace whole
states with `loadingBuilder`, `unavailableBuilder`, `passwordBuilder` and
`pageIndicatorBuilder` (return `SizedBox.shrink()` to hide the badge), and every text with
the `loadingTitle`, `unavailableTitle`, ... parameters.

## Setup

- Flutter 3.44+, Android minSdk 24, iOS 15, macOS 10.15.
- **macOS:** with the App Sandbox on, give the app the
  `com.apple.security.network.client` entitlement (WKWebView needs it to load the
  bundled page; nothing is fetched), and read access to the files you preview.
- **Web:** pass `bytes:`; `file:` and `DocumentRenderer`'s `File` methods are for the
  other platforms. The renderers run in a same-origin iframe, so a strict
  Content-Security-Policy must allow `frame-src 'self'`.
- **Android Gradle Plugin 9:** add `flutter_inappwebview: ^6.2.0-beta.3` to your app's
  dependencies; 6.1.x still uses the removed `proguard-android.txt`.

## Limits

- Spreadsheets: `.xlsx`/`.xlsm` show fills, fonts (bold, italic, underline, size, colour),
  borders, alignment, wrap, number formats, column widths and row heights. Not shown:
  conditional formatting, pattern and gradient fills, font names, charts and images.
  Legacy `.xls` and CSV/TSV show values and number formats only.
- Legacy `.doc`/`.ppt` on Android, macOS and web are text only, marked as such in the preview.
- Web thumbnails: PDFs only; other formats show the fallback (a browser can't
  screenshot the rendered page). Links in documents open in a new tab.
- DOCX/RTF use the fonts on the device. Documents set in Calibri or Cambria may lay out differently.
- Text fallback keeps paragraphs, bold, headings and bullets only.
- Page navigation: on macOS, `zoomIn`/`zoomOut`/`resetZoom` don't zoom DOCX, sheets or
  slides (the macOS web view has no zoom API; PDFs and text zoom). On web, `jumpToPage`
  works for them but `currentPage` and `pageCount` stay 0; PDFs report pages everywhere.

## Reporting issues

Found a document that doesn't preview correctly, or have an idea?
[Open an issue](https://github.com/loud-at-heart/document_preview/issues/new/choose) and pick
a template. For bugs, please include:

- the file, or a copy with the same problem (remove anything confidential: issues are public),
- platform, device and OS version, `document_preview` version and `flutter --version`,
- the `[document_preview]` lines from the debug console, which carry renderer errors.

## License

MIT, see [LICENSE](LICENSE).

The bundled JavaScript (docx-preview, JSZip under its MIT option, rtf.js with WMFJS/EMFJS,
SheetJS CE, pptx-renderer with ECharts/ZRender/d3 and the MPL-2.0 mtx-decompressor)
keeps its own licenses: see [assets/THIRD_PARTY_NOTICES.txt](assets/THIRD_PARTY_NOTICES.txt).
Apps that ship this package should include those notices.
