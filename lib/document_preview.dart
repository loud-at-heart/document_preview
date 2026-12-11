/// Offline document preview: PDF via the OS renderer; DOCX, XLSX, PPTX, RTF, CSV
/// and legacy Office files via bundled JS or Dart readers.
library;

export 'src/preview.dart'
    show
        DocumentPasswordRequest,
        DocumentPreview,
        DocumentPreviewController,
        DocumentThumbnail,
        currentDocumentPage;
export 'src/search_bar.dart' show DocumentSearchBar;
export 'src/pdf_source.dart'
    show DocumentPasswordException, PdfTextMatch, PdfPages, PdfSearchResult;
export 'src/renderer.dart' show DocumentRenderer;
export 'src/search.dart' show findTextMatches;
export 'src/theme.dart' show DocumentPreviewTheme;
export 'src/text.dart'
    show
        DocumentParagraph,
        DocumentType,
        DocumentTypeList,
        detectDocumentType,
        parseDocumentText,
        parseDocx,
        parseRtf;
