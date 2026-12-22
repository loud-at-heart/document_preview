## 0.4.1
* Text-only previews (legacy DOC/PPT off iOS, and documents a renderer failed on) lay
  out only the paragraphs on screen, so a document of hundreds of pages opens without
  freezing the UI. Their scrollbar thumb can now be dragged, like the PDF one, and
  search still scrolls to matches far down the document.

## 0.4.0
* Web and macOS. Web: the bundled page runs in an iframe (no WebView), PDFs through
  pdf.js (password prompt and search included), legacy DOC/PPT as text. macOS: the iOS
  PDFKit code (now one `darwin/` source for both), WKWebView, Quick Look thumbnails for
  DOC/PPT, which preview as text.
* `DocumentPreview(bytes:, fileName:)` and `DocumentThumbnail(loadBytes:, fileName:)`:
  documents from memory, on every platform (the only input on web). `file:` and `load:`
  are unchanged, but now optional: give one of the two.

* A preview given a different `file` or `bytes` (another picked file) now shows the new
  document; it kept showing the first one.
* PDFs stay open between page batches on Android and iOS instead of being reopened
  for every batch, and are closed with the preview.
* PDFs mixing page sizes: pages not drawn yet are laid out at their own size, so
  nothing shifts as they load, and the page badge follows pages of any height.
  `currentDocumentPage` takes optional `pageHeights`.
* Spreadsheets: a merged cell crossing a 200-row chunk boundary is drawn whole.
* PDF search on older Android (pdf.js): highlights fit rotated and vertical text.
* Page navigation: `DocumentPreviewController.currentPage`, `pageCount`,
  `jumpToPage(page, animate:)`, `zoomIn()`, `zoomOut()` and `resetZoom()`, with listeners
  told when the page changes; `DocumentPreview.onPageChanged`. Pages are PDF and DOCX
  pages, slides and sheets; an RTF is one page. The example app's full-screen preview
  has a page jump and zoom buttons.
* Spreadsheets (`.xlsx`/`.xlsm`) show cell styles: fills, font colour, bold, italic,
  underline and size, borders, horizontal and vertical alignment, wrapped text, column
  widths and row heights, numbers right-aligned and negatives in red where the format
  says so. Read from the workbook's styles, as SheetJS Community Edition doesn't.

## 0.3.0

* Password-protected PDFs: the preview asks for the password (and says when it's wrong).
  New `DocumentPreview.password`, `passwordBuilder`, `passwordIcon` and prompt texts,
  `DocumentThumbnail.password`, and `DocumentPasswordException` from
  `DocumentRenderer.renderPdf`. Uses the OS renderer on iOS and Android 15+, the bundled
  pdf.js on older Android.
* Search in every format (not legacy DOC/PPT on iOS): `DocumentPreviewController` with
  match case and whole word, highlights, match count, next/previous with wrap-around,
  and a ready-made `DocumentSearchBar`. Long PDFs report matches as batches are searched;
  spreadsheets search every row. `DocumentRenderer.searchPdf` returns each match's page
  and rectangles.
* Theming: `DocumentPreviewTheme`, a `ThemeExtension` whose defaults follow the app's
  colour scheme in light and dark, for the background, spinner, texts, icons, password
  field and button, page badge, scrollbar, pages, highlights and thumbnails.
* `loadingBuilder`, `unavailableBuilder`, `pageIndicatorBuilder` and `unavailableIcon`
  replace the built-in states. `accentColor` is now optional and overrides the theme.
* `DocumentType` lists each format's `extensions`, `mimeTypes` and
  `uniformTypeIdentifiers` for file pickers, also for a list of types
  (`[DocumentType.pdf, DocumentType.docx].mimeTypes`).
* `DocumentThumbnail` fits the first page to its width, top first, on white: short
  documents were cropped to a few enlarged words.
* Example app: a samples gallery with format filters, and previews either full screen
  or in a bottom sheet (file header, search, browsing, a first-time pinch-to-zoom hint).
* The password prompt's submit button is a round arrow beside the field, shown once
  something is typed; the keyboard's Go key submits too. `passwordButtonStyle` now
  styles this `IconButton.filled` (was a `FilledButton`), and `passwordSubmitLabel` is
  its tooltip.
* iOS: legacy `.doc`/`.ppt` render on a white page, readable in dark mode.

## 0.2.0

* Whole documents: every PDF page and every spreadsheet row is shown (was 10 pages /
  1000 rows). PDF pages render in batches as you scroll, keeping at most 40 in memory.
  Sheets draw their first 200 rows straight away, then add rows 200 at a time as you
  scroll; rows far off screen leave the page, so long sheets stay fast.
* Spreadsheet cells show their full text on one line and the sheet scrolls sideways
  (was cut off at 320px). New `DocumentPreview.wrapSheetText` wraps it at 320px instead.
* Columns widen when rows further down have longer text than the first rows, so later
  cells never spill over or get cut off.
* Two quick swipes no longer zoom the page as if double-tapped.
* `DocumentRenderer.renderPdf` takes `firstPage`, no longer caps `maxPages` at 10, and
  returns each page's `aspectRatios`.

## 0.1.0

* Initial release. Offline previews and first-page thumbnails for PDF (native), DOCX/DOCM,
  XLSX/XLSM/XLS, CSV/TSV, PPTX/PPTM and RTF (bundled JS in a WebView); DOC/PPT natively
  on iOS and as text on Android.
* Pinch and double-tap zoom on every preview.
