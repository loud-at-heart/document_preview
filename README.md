# document_preview

[![pub package](https://img.shields.io/pub/v/document_preview.svg)](https://pub.dev/packages/document_preview)
[![CI](https://github.com/loud-at-heart/document_preview/actions/workflows/ci.yml/badge.svg)](https://github.com/loud-at-heart/document_preview/actions/workflows/ci.yml)
[![pub points](https://img.shields.io/pub/points/document_preview)](https://pub.dev/packages/document_preview/score)
[![pub likes](https://img.shields.io/pub/likes/document_preview)](https://pub.dev/packages/document_preview/score)
[![downloads](https://img.shields.io/pub/dm/document_preview)](https://pub.dev/packages/document_preview/score)
[![platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS-blue)](https://pub.dev/packages/document_preview)
[![license: MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

Offline document preview for Flutter on Android and iOS. Nothing is uploaded; no network is used.

| Format | Preview | Thumbnail |
|---|---|---|
| `.pdf` | OS renderer (Android `PdfRenderer`, iOS PDFKit) → page images in a Flutter list | ✓ |
| `.docx` `.docm` | bundled [docx-preview](https://github.com/VolodymyrBaydalka/docxjs) in a WebView; text fallback | ✓ |
| `.xlsx` `.xlsm` `.xls` | bundled [SheetJS CE](https://sheetjs.com) in a WebView: values and merges, no cell styles | ✓ |
| `.csv` `.tsv` | SheetJS, recognised by file extension | ✓ |
| `.pptx` `.pptm` | bundled [pptx-renderer](https://github.com/aiden0z/pptx-renderer) in a WebView | ✓ |
| `.rtf` | bundled [rtf.js](https://github.com/tbluemel/rtf.js) in a WebView; text fallback | ✓ |
| `.doc` `.ppt` | iOS: WKWebView's native Office rendering. Android: text only, read in Dart | iOS only (Quick Look) |

Formats are detected from file content (magic bytes, zip entries, OLE streams), so a
wrong or missing extension is fine, except for CSV/TSV.

The PDF path bundles no PDF engine. The JS renderers load only when their format is
opened.

## Usage

```dart
// Full preview: loading / loaded / unavailable states, "Page x of y" badge.
late final Future<File?> file = downloadOrPick(); // create once, not in build
DocumentPreview(file: file);

// First-page thumbnail, with your own fallback while loading or on failure.
DocumentThumbnail(load: () async => file, fallback: const Icon(Icons.description));

// Lower level.
final pdf = await DocumentRenderer.renderPdf(file, width: 1080); // JPEG pages
final type = detectDocumentType(bytes, fileName: file.path); // DocumentType.xlsx, ...
```

Pinch or double-tap to zoom. Links tapped inside a document open in the system browser or app.

## Setup

- Flutter 3.44+, Android minSdk 24, iOS 15.
- **Android Gradle Plugin 9:** add `flutter_inappwebview: ^6.2.0-beta.3` to your app's
  dependencies; 6.1.x still uses the removed `proguard-android.txt`.

## Limits

- Spreadsheets show values only: no cell colours, borders, charts or formulas'
  formatting (SheetJS Community Edition doesn't read styles).
- Legacy `.doc`/`.ppt` on Android are text only, marked as such in the preview.
- Password-protected PDFs show "Preview not available".
- DOCX/RTF use the fonts on the device. Documents set in Calibri or Cambria may lay out differently.
- Text fallback keeps paragraphs, bold, headings and bullets only.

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
