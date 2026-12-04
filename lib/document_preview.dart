/// Offline document preview: PDF via the OS renderer; DOCX, XLSX, PPTX, RTF, CSV
/// and legacy Office files via bundled JS or Dart readers.
library;

export 'src/preview.dart' show DocumentPreview, DocumentThumbnail, currentDocumentPage;
export 'src/renderer.dart' show DocumentRenderer;
export 'src/text.dart'
    show
        DocumentParagraph,
        DocumentType,
        detectDocumentType,
        parseDocumentText,
        parseDocx,
        parseRtf;
