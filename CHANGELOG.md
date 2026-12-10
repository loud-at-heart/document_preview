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
