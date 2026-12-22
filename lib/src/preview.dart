import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import 'pdf_source.dart';
import 'platform_native.dart' if (dart.library.js_interop) 'platform_web.dart';
import 'renderer.dart';
import 'search.dart';
import 'text.dart';
import 'theme.dart';

part 'controller.dart';

// Text of the text-only page, which is white paper in light and dark themes.
const _ink = Color(0xFF17142A);
const _inkSecondary = Color(0xFF59566C);
const _doubleTapZoom = 2.5;
const _maxZoom = 5.0;

/// The macOS WKWebView plugin has no zoomBy/getZoomScale (UnimplementedError), so
/// double tap doesn't zoom there; the zoom buttons zoom in the page instead.
bool get _webViewZooms => defaultTargetPlatform != TargetPlatform.macOS;

/// First-page thumbnail of a document (PDF natively, pdf.js on web; DOCX, RTF, XLSX,
/// XLS, CSV and PPTX via the bundled JS renderers; DOC and PPT via Quick Look on iOS
/// and macOS). Shows [fallback] while loading and whenever no thumbnail can be made
/// (DOC/PPT on Android and web, anything but PDF on web, a protected PDF without its
/// [password], load or render failure). Key it by file so it reloads on change.
///
/// Give exactly one of [load] (a local file) and [loadBytes] (the content: the only
/// way on web).
class DocumentThumbnail extends StatefulWidget {
  const DocumentThumbnail({
    super.key,
    this.load,
    this.loadBytes,
    this.fileName,
    required this.fallback,
    this.size = const Size(66, 90),
    this.spacing = 12,
    this.password,
  }) : assert((load == null) != (loadBytes == null), 'give one of load and loadBytes');

  /// Called once to get the local file.
  final Future<File?> Function()? load;

  /// Called once to get the document's content, instead of [load].
  final Future<Uint8List?> Function()? loadBytes;

  /// Name of the [loadBytes] document, e.g. `report.docx`: its extension tells the
  /// type of files that content alone doesn't (CSV, TSV).
  final String? fileName;

  final Widget fallback;

  /// Logical size of the thumbnail.
  final Size size;

  /// Gap after the thumbnail, so the fallback keeps its own spacing.
  final double spacing;

  /// Opens a password-protected PDF; without it such PDFs show [fallback].
  final String? password;

  @override
  State<DocumentThumbnail> createState() => _DocumentThumbnailState();
}

class _DocumentThumbnailState extends State<DocumentThumbnail> {
  Uint8List? _page;

  @override
  void initState() {
    super.initState();
    _render();
  }

  Future<void> _render() async {
    File? file, temp;
    try {
      if (widget.load case final load?) {
        file = await load();
      } else {
        final bytes = await widget.loadBytes!();
        if (kIsWeb) return await _renderBytes(bytes);
        if (bytes != null) file = temp = await writeTempFile(bytes, widget.fileName);
      }
    } catch (e) {
      return logPreview('Thumbnail: could not load file: $e'); // keeps the fallback
    }
    try {
      if (!mounted || file == null) return;
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final width = (widget.size.width * dpr).round();
      final PdfPages? rendered;
      try {
        rendered = await DocumentRenderer.renderPdf(
          file,
          width: width,
          maxPages: 1,
          password: widget.password,
        );
      } on DocumentPasswordException {
        return; // protected: keeps the fallback
      }
      final page =
          rendered?.pages.first ??
          await DocumentRenderer.snapshotDocument(file) ??
          await DocumentRenderer.quickLookThumbnail(file, size: widget.size * dpr);
      if (mounted && page != null) setState(() => _page = page);
    } finally {
      if (temp != null) unawaited(deleteTempFile(temp));
    }
  }

  /// Web: PDFs through pdf.js.
  // ponytail: other formats keep the fallback on web: browsers can't screenshot the
  // rendered page (DocumentRenderer.snapshotDocument). Upgrade: rasterise the page's
  // DOM in the iframe (SVG foreignObject to canvas).
  Future<void> _renderBytes(Uint8List? bytes) async {
    if (bytes == null || !mounted) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    try {
      final opened = await PdfSource.openBytes(
        bytes,
        width: (widget.size.width * dpr).round(),
        maxPages: 1,
        password: widget.password,
      );
      if (opened == null) return;
      await opened.$1.dispose();
      if (mounted) setState(() => _page = opened.$2.pages.first);
    } on DocumentPasswordException {
      return; // protected: keeps the fallback
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    if (page == null) return widget.fallback;
    return Padding(
      padding: EdgeInsetsDirectional.only(end: widget.spacing),
      child: Container(
        width: widget.size.width,
        height: widget.size.height,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: DocumentPreviewTheme.of(context).thumbnailBackgroundColor,
          borderRadius: BorderRadius.circular(2),
        ),
        // Fit to the width, top first, on white paper: a short document's snapshot is
        // wide and short, and covering the box would blow it up to a few words.
        child: ColoredBox(
          color: Colors.white,
          child: Image.memory(page, fit: BoxFit.fitWidth, alignment: Alignment.topCenter),
        ),
      ),
    );
  }
}

/// 1-based page whose area sits under the middle of the viewport, for the
/// "Page x of y" badge. Clamped, so iOS bounce overscroll (negative or past-the-end
/// offsets) can't yield page 0 or n+1.
///
/// Pages are taken as equal height unless [pageHeights] gives each one's height. At
/// the end of the document it is always the last page.
int currentDocumentPage({
  required double offset,
  required double viewport,
  required double contentExtent,
  required int pageCount,
  required double padding,
  required double gap,
  List<double>? pageHeights,
}) {
  // Scrolled to the end: the last page, even when short pages never reach the middle.
  if (pageCount > 0 && offset >= contentExtent - viewport - 1) return pageCount;
  if (pageHeights != null && pageHeights.length == pageCount && pageCount > 0) {
    final middle = offset + viewport / 2;
    var bottom = padding;
    for (var i = 0; i < pageCount; i++) {
      bottom += pageHeights[i] + gap;
      if (middle < bottom) return i + 1;
    }
    return pageCount;
  }
  // contentExtent = 2*padding + n*pageHeight + (n-1)*gap
  final stride = (contentExtent - 2 * padding + gap) / pageCount; // pageHeight + gap
  if (stride <= 0) return 1;
  final page = ((offset + viewport / 2 - padding) / stride).floor() + 1;
  return page.clamp(1, pageCount);
}

/// A protected PDF asking for its password; given to [DocumentPreview.passwordBuilder].
@immutable
class DocumentPasswordRequest {
  const DocumentPasswordRequest({required this.incorrect, required this.submit});

  /// The last password tried was wrong.
  final bool incorrect;

  /// Opens the PDF with [password]; the preview shows loading, then the document or
  /// the prompt again.
  final void Function(String password) submit;
}

/// Scrollable preview of a document, a local [file] or its [bytes], with loading,
/// loaded, password and "Preview not available" states. Search, page through and
/// zoom it with a
/// [DocumentPreviewController].
///
/// | Format | Rendered by |
/// |---|---|
/// | PDF | OS renderer ([DocumentRenderer]), pages in a Flutter ListView; pdf.js for protected PDFs before Android 15 and on web |
/// | DOCX/DOCM, RTF | docx-preview / rtf.js in a WebView (an iframe on web); text fallback |
/// | XLSX/XLSM, XLS, CSV/TSV | SheetJS in a WebView (values and merges, no styles) |
/// | PPTX/PPTM | pptx-renderer in a WebView |
/// | DOC, PPT | iOS: WKWebView (native Office rendering). Android, macOS, web: text only |
///
/// Colours and text styles come from [DocumentPreviewTheme], which follows the app's
/// theme; the builders replace whole states.
class DocumentPreview extends StatefulWidget {
  const DocumentPreview({
    super.key,
    this.file,
    this.bytes,
    this.fileName,
    this.controller,
    this.password,
    this.onLoadingDone,
    this.accentColor,
    this.loadingTitle = 'Generating preview...',
    this.loadingMessage = 'This usually takes a few seconds.',
    this.unavailableTitle = 'Preview not available',
    this.unavailableMessage = "We can't show a preview of this file.",
    this.unavailableIcon,
    this.textOnlyLabel = 'Text-only preview: formatting and images are not shown.',
    this.passwordTitle = 'Password required',
    this.passwordMessage = 'This PDF is protected. Enter its password to open it.',
    this.passwordHint = 'Password',
    this.passwordIncorrectMessage = 'Incorrect password. Try again.',
    this.passwordSubmitLabel = 'Open',
    this.passwordIcon,
    this.wrapSheetText = false,
    this.loadingBuilder,
    this.unavailableBuilder,
    this.passwordBuilder,
    this.pageIndicatorBuilder,
    this.onPageChanged,
  }) : assert((file == null) != (bytes == null), 'give one of file and bytes');

  /// Resolves to the file to preview; null shows "Preview not available".
  /// Create it once (e.g. in initState), not in build: a different future previews a
  /// new document from scratch. Not on web: use [bytes].
  final Future<File?>? file;

  /// Resolves to the document's content, instead of [file]: how web previews
  /// documents (it has no file paths), and on any platform for documents in memory
  /// (downloads, pickers, assets). Null shows "Preview not available". Create it once;
  /// a different future previews a new document from scratch.
  final Future<Uint8List?>? bytes;

  /// Name of the [bytes] document, e.g. `report.docx`: its extension tells the type
  /// of files that content alone doesn't (CSV, TSV).
  final String? fileName;

  /// Searches the document, follows and jumps between pages, zooms; see
  /// [DocumentSearchBar] for a ready-made search UI.
  final DocumentPreviewController? controller;

  /// Password of a protected PDF, tried first. When it's missing or wrong, the
  /// preview asks for it ([passwordBuilder]).
  final String? password;

  /// Called once the preview has loaded, turned out unavailable, or is asking for a
  /// password.
  final VoidCallback? onLoadingDone;

  /// Colour of the loading spinner; overrides [DocumentPreviewTheme.progressColor].
  final Color? accentColor;

  final String loadingTitle;
  final String loadingMessage;
  final String unavailableTitle;
  final String unavailableMessage;

  /// Icon of the unavailable state; a document icon in a circle by default.
  final Widget? unavailableIcon;

  /// Note above the text-only fallback (legacy DOC/PPT on Android, failed renders).
  final String textOnlyLabel;

  /// Texts of the password prompt; [passwordSubmitLabel] is the arrow button's
  /// tooltip and screen-reader label.
  final String passwordTitle;
  final String passwordMessage;
  final String passwordHint;
  final String passwordIncorrectMessage;
  final String passwordSubmitLabel;

  /// Icon of the password prompt; a lock in a circle by default.
  final Widget? passwordIcon;

  /// Spreadsheets (XLSX, XLS, CSV): false shows each cell's full text on one line,
  /// with the sheet scrolling sideways; true wraps long text at 320px. Read once,
  /// when the sheet is first drawn.
  final bool wrapSheetText;

  /// Replaces the loading state (spinner, [loadingTitle], [loadingMessage]).
  final WidgetBuilder? loadingBuilder;

  /// Replaces the "Preview not available" state.
  final WidgetBuilder? unavailableBuilder;

  /// Replaces the password prompt of protected PDFs; call
  /// [DocumentPasswordRequest.submit] with what the user enters.
  final Widget Function(BuildContext context, DocumentPasswordRequest request)? passwordBuilder;

  /// Replaces the "Page x of y" badge of PDFs; [currentPage] is 1-based. Return
  /// `SizedBox.shrink()` to hide it.
  final Widget Function(BuildContext context, int currentPage, int pageCount)? pageIndicatorBuilder;

  /// Called with the 1-based page under the middle of the preview and the page count
  /// once the document opens, then whenever either changes: PDF and DOCX pages,
  /// slides, sheets (an RTF is one page). Not called for the text-only fallback or
  /// legacy DOC/PPT on iOS, which have no pages.
  final void Function(int page, int pageCount)? onPageChanged;

  @override
  State<DocumentPreview> createState() => _DocumentPreviewHost();
}

/// Starts a fresh preview when the app passes a different [DocumentPreview.file] or
/// [DocumentPreview.bytes] (e.g. another picked file): nothing of the old document
/// is kept, and its load can't land in the new one.
class _DocumentPreviewHost extends State<DocumentPreview> {
  @override
  Widget build(BuildContext context) =>
      _KeyedPreview(widget, key: ObjectKey(widget.file ?? widget.bytes));
}

/// [DocumentPreview] with the real state, keyed by the document.
class _KeyedPreview extends DocumentPreview {
  _KeyedPreview(DocumentPreview preview, {super.key})
    : super(
        file: preview.file,
        bytes: preview.bytes,
        fileName: preview.fileName,
        controller: preview.controller,
        password: preview.password,
        onLoadingDone: preview.onLoadingDone,
        accentColor: preview.accentColor,
        loadingTitle: preview.loadingTitle,
        loadingMessage: preview.loadingMessage,
        unavailableTitle: preview.unavailableTitle,
        unavailableMessage: preview.unavailableMessage,
        unavailableIcon: preview.unavailableIcon,
        textOnlyLabel: preview.textOnlyLabel,
        passwordTitle: preview.passwordTitle,
        passwordMessage: preview.passwordMessage,
        passwordHint: preview.passwordHint,
        passwordIncorrectMessage: preview.passwordIncorrectMessage,
        passwordSubmitLabel: preview.passwordSubmitLabel,
        passwordIcon: preview.passwordIcon,
        wrapSheetText: preview.wrapSheetText,
        loadingBuilder: preview.loadingBuilder,
        unavailableBuilder: preview.unavailableBuilder,
        passwordBuilder: preview.passwordBuilder,
        pageIndicatorBuilder: preview.pageIndicatorBuilder,
        onPageChanged: preview.onPageChanged,
      );

  @override
  State<DocumentPreview> createState() => _DocumentPreviewState();
}

enum _PreviewStatus { loading, password, loaded, unavailable }

class _DocumentPreviewState extends State<DocumentPreview> implements _PreviewTarget {
  static const _pagePadding = EdgeInsets.symmetric(horizontal: 40, vertical: 12);
  static const _pageGap = 12.0;
  // PDF pages render on demand in batches; at most _cachedPages JPEGs stay in memory,
  // the ones nearest the visible page.
  static const _batchPages = 4;
  static const _cachedPages = 40;
  // Pages searched per call, so long PDFs report matches as they're found.
  static const _searchBatch = 25;

  final _scrollController = ScrollController();
  final _zoom = TransformationController(); // PDF pages and the text page
  _PreviewStatus _status = _PreviewStatus.loading;
  bool _reportedDone = false;
  ({File file, Uint8List bytes})? _webViewFile; // DOC/PPT for iOS WKWebView
  List<DocumentParagraph> _paragraphs = const [];
  List<GlobalKey> _paragraphKeys = const [];
  ({Uint8List bytes, String render})? _webDocument; // for the bundled JS renderers
  InAppWebViewController? _webController;
  bool _webRenderStarted = false;
  WebPage? _webPage; // the bundled page on web, in place of _webController
  File? _tempFile; // [DocumentPreview.bytes] on disk, for the OS renderers

  // PDF
  late String? _password = widget.password;
  bool _passwordIncorrect = false;
  PdfSource? _pdfSource;
  int _pdfWidth = 0;
  final _pages = <int, Uint8List>{}; // page index -> JPEG
  final _aspectRatios = <int, double>{}; // page index -> height / width
  final _wantedPages = <int>{};
  final _failedPages = <int>{};
  bool _fetchingPages = false;
  int _pageCount = 0;
  int _currentPage = 1;

  // Bundled page (DOCX/RTF pages, sheets, slides), reported by its script.
  int _webCurrentPage = 0;
  int _webPageCount = 0;

  // Search highlights drawn by Flutter (PDF and text page); the WebView keeps its own.
  int _searchGeneration = 0;
  List<PdfTextMatch> _pdfMatches = const [];
  final _pdfMatchesByPage = <int, List<int>>{}; // page -> indices into _pdfMatches
  List<(int, int, int)> _textMatches = const []; // (paragraph, start, end)
  int _currentMatch = -1;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateCurrentPage);
    widget.controller?._attach(this);
    _load();
  }

  @override
  void didUpdateWidget(DocumentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _pdfSource?.dispose();
    if (_tempFile case final file?) deleteTempFile(file);
    _scrollController.dispose();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      await _loadPreview();
    } catch (e) {
      // e.g. the file vanished; never leave the preview spinning.
      logPreview('Preview failed: $e');
      _setStatus(_PreviewStatus.unavailable);
    }
  }

  /// The file to preview or, on web (no files), its bytes. Bytes elsewhere go to a
  /// temp file, for the OS renderers.
  Future<(File?, Uint8List?)> _document() async {
    if (widget.file case final file?) return (await file, null);
    final bytes = await widget.bytes;
    if (bytes == null || kIsWeb) return (null, bytes);
    return (_tempFile ??= await writeTempFile(bytes, widget.fileName), null);
  }

  Future<void> _loadPreview() async {
    final (file, bytes) = await _document();
    if (!mounted) return;
    if (file == null && bytes == null) return _setStatus(_PreviewStatus.unavailable);

    final width = MediaQuery.sizeOf(context).width * MediaQuery.devicePixelRatioOf(context);
    final (PdfSource, PdfPages)? opened;
    try {
      opened = file != null
          ? await PdfSource.open(
              file,
              password: _password,
              width: width.round(),
              maxPages: _batchPages,
            )
          : await PdfSource.openBytes(
              bytes!,
              password: _password,
              width: width.round(),
              maxPages: _batchPages,
            );
    } on DocumentPasswordException catch (e) {
      _passwordIncorrect = e.incorrect;
      return _setStatus(_PreviewStatus.password);
    }
    if (!mounted) {
      await opened?.$1.dispose();
      return;
    }
    if (opened == null) {
      // Everything but PDF: the bundled JS renderers in a WebView (an iframe on web),
      // same look everywhere. Legacy DOC/PPT have no JS renderer: iOS's WKWebView
      // opens them natively, other platforms show their text. WebViews stay loading
      // until they report.
      final data = bytes ?? await file!.readAsBytes();
      if (!mounted) return;
      final type = await compute(_detect, (data, file?.path ?? widget.fileName ?? ''));
      if (!mounted) return;
      final render = webRenderer(type);
      if (render != null) return setState(() => _webDocument = (bytes: data, render: render));
      if (type == DocumentType.doc || type == DocumentType.ppt) {
        if (file != null && Platform.isIOS) {
          return setState(() => _webViewFile = (file: file, bytes: data));
        }
        return _showText(data);
      }
      return _setStatus(_PreviewStatus.unavailable);
    }
    final (source, pages) = opened;
    _pdfSource = source;
    _pdfWidth = width.round();
    _pageCount = pages.pageCount;
    _storePages(0, pages);
    _setStatus(_PreviewStatus.loaded);
    _pageChanged();
    if (_pageCount > pages.pages.length) unawaited(_loadPageSizes(source));
  }

  /// Every page's shape, so pages not drawn yet are laid out at their own size and
  /// nothing shifts when they arrive (documents mixing page sizes).
  Future<void> _loadPageSizes(PdfSource source) async {
    final ratios = await source.pageSizes();
    if (!mounted || ratios == null || source != _pdfSource) return;
    setState(() {
      for (var i = 0; i < ratios.length; i++) {
        _aspectRatios.putIfAbsent(i, () => ratios[i]);
      }
    });
  }

  void _submitPassword(String password) {
    if (_status != _PreviewStatus.password) return;
    setState(() {
      _password = password;
      _status = _PreviewStatus.loading;
    });
    _load();
  }

  void _storePages(int first, PdfPages r) {
    for (var i = 0; i < r.pages.length; i++) {
      _pages[first + i] = r.pages[i];
      if (i < r.aspectRatios.length) _aspectRatios[first + i] = r.aspectRatios[i];
    }
    final current = _currentPage - 1;
    while (_pages.length > _cachedPages) {
      final farthest = _pages.keys.reduce(
        (a, b) => (a - current).abs() >= (b - current).abs() ? a : b,
      );
      _pages.remove(farthest);
    }
  }

  /// Renders the wanted pages nearest the visible one, one batch at a time, so a fast
  /// fling doesn't queue renders for pages already scrolled past.
  Future<void> _fetchPages() async {
    if (_fetchingPages) return;
    _fetchingPages = true;
    try {
      while (mounted) {
        final current = _currentPage - 1;
        _wantedPages.removeWhere(
          (i) => _pages.containsKey(i) || (i - current).abs() > _cachedPages ~/ 2,
        );
        if (_wantedPages.isEmpty) return;
        final next = _wantedPages.reduce(
          (a, b) => (a - current).abs() <= (b - current).abs() ? a : b,
        );
        // Widen to a run of uncached pages around `next`, in either scroll direction.
        var first = next, end = next + 1;
        bool free(int i) => i >= 0 && i < _pageCount && !_pages.containsKey(i);
        while (end - first < _batchPages && free(end)) {
          end++;
        }
        while (end - first < _batchPages && free(first - 1)) {
          first--;
        }
        final rendered = await _pdfSource!.render(first, end - first, _pdfWidth);
        if (!mounted) return;
        if (rendered == null) {
          _failedPages.addAll([for (var i = first; i < end; i++) i]);
          _wantedPages.removeAll(_failedPages);
          continue;
        }
        setState(() => _storePages(first, rendered));
      }
    } finally {
      _fetchingPages = false;
    }
  }

  /// Text-only view: legacy DOC/PPT on Android, and documents a renderer failed on.
  Future<void> _showText(Uint8List bytes) async {
    final paragraphs = await compute(parseDocumentText, bytes);
    if (!mounted) return;
    if (paragraphs == null) return _setStatus(_PreviewStatus.unavailable);
    _paragraphs = paragraphs;
    _paragraphKeys = [for (final _ in paragraphs) GlobalKey()];
    _setStatus(_PreviewStatus.loaded);
  }

  void _setStatus(_PreviewStatus status) {
    // Loaded and unavailable are final: a WebView can fire onLoadStop after
    // onReceivedError.
    if (!mounted || _status == status) return;
    if (_status == _PreviewStatus.loaded || _status == _PreviewStatus.unavailable) return;
    setState(() => _status = status);
    if (!_reportedDone && status != _PreviewStatus.loading) {
      _reportedDone = true;
      widget.onLoadingDone?.call();
    }
    if (status == _PreviewStatus.loaded) widget.controller?._documentChanged();
  }

  void _updateCurrentPage() {
    final position = _scrollController.position;
    if (_pageCount == 0 || !position.hasContentDimensions) return;
    final page = currentDocumentPage(
      offset: position.pixels,
      viewport: position.viewportDimension,
      contentExtent: position.maxScrollExtent + position.viewportDimension,
      pageCount: _pageCount,
      padding: _pagePadding.vertical / 2,
      gap: _pageGap,
      pageHeights: _pageHeights(),
    );
    if (page == _currentPage) return;
    setState(() => _currentPage = page);
    _pageChanged();
  }

  void _pageChanged() {
    widget.controller?._notify();
    widget.onPageChanged?.call(currentPage, pageCount);
  }

  // ---- Pages and zoom (_PreviewTarget) ----

  @override
  int get currentPage => pageCount == 0 ? 0 : (_pdfSource != null ? _currentPage : _webCurrentPage);

  @override
  int get pageCount => _status != _PreviewStatus.loaded
      ? 0
      : _pdfSource != null
      ? _pageCount
      : _isWebDocument
      ? _webPageCount
      : 0;

  @override
  Future<void> jumpToPage(int page, {required bool animate}) async {
    if (_isWebDocument) {
      await _callPage('await goToPage(page, smooth);', {'page': page, 'smooth': animate});
      return;
    }
    if (!_scrollController.hasClients) return;
    // The page's top just under the top edge; a page shorter than the preview centred,
    // so the page under the middle is this one.
    final top = _pageTop(page - 1);
    final height = _pageHeights()[page - 1];
    final viewport = _scrollController.position.viewportDimension;
    await _scrollTo(
      math.min(top - _pagePadding.top, top + height / 2 - viewport / 2),
      animate: animate,
    );
  }

  @override
  Future<void> zoom(double? factor) async {
    // CSS zoom in the page (see zoomBy there): a WebView zoomed from code on iOS
    // loses track of what's on screen, and macOS and web can't zoom it at all.
    if (_isWebDocument) {
      await _callPage('zoomBy(factor);', {'factor': factor});
      return;
    }
    if (!mounted || (_pdfSource == null && _paragraphs.isEmpty)) return;
    // Keep the point at the middle where it is, and the pages filling the view.
    final size = context.size ?? Size.zero;
    final scale = _zoom.value.getMaxScaleOnAxis();
    final to = factor == null ? 1.0 : (scale * factor).clamp(1.0, _maxZoom);
    final shift = _zoom.value.getTranslation();
    double fit(double t, double extent) =>
        (extent / 2 - (extent / 2 - t) * to / scale).clamp(extent * (1 - to), 0.0);
    _zoom.value = Matrix4.identity()
      ..translateByDouble(fit(shift.x, size.width), fit(shift.y, size.height), 0, 1)
      ..scaleByDouble(to, to, 1, 1);
  }

  // ---- Search (_PreviewTarget) ----

  bool get _isWebDocument =>
      _webDocument != null && (_webController != null || _webPage != null) && _paragraphs.isEmpty;

  @override
  bool get searchable =>
      _status == _PreviewStatus.loaded &&
      (_pdfSource != null || _paragraphs.isNotEmpty || _isWebDocument);

  @override
  Future<void> findAll(
    String query, {
    required bool caseSensitive,
    required bool wholeWord,
    required void Function(int count, {required bool done}) onCount,
  }) async {
    final generation = _searchGeneration;
    if (_paragraphs.isNotEmpty) {
      final matches = [
        for (final (i, p) in _paragraphs.indexed)
          for (final (start, end) in findTextMatches(
            p.runs.map((r) => r.$1).join(),
            query,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
          ))
            (i, start, end),
      ];
      setState(() => _textMatches = matches);
      return onCount(matches.length, done: true);
    }
    final source = _pdfSource;
    if (source != null) {
      final matches = <PdfTextMatch>[];
      setState(() {
        _pdfMatches = matches;
        _pdfMatchesByPage.clear();
      });
      for (var first = 0; first < _pageCount; first += _searchBatch) {
        final result = await source.search(
          query,
          caseSensitive: caseSensitive,
          wholeWord: wholeWord,
          first: first,
          count: _searchBatch,
        );
        if (!mounted || generation != _searchGeneration) return;
        if (result == null) break;
        setState(() {
          for (final match in result.matches) {
            _pdfMatchesByPage.putIfAbsent(match.page, () => []).add(matches.length);
            matches.add(match);
          }
        });
        if (first + _searchBatch < _pageCount) onCount(matches.length, done: false);
      }
      return onCount(matches.length, done: true);
    }
    if (_isWebDocument) {
      final result = await _callPage(
        'return await searchDocument(query, caseSensitive, wholeWord);',
        {'query': query, 'caseSensitive': caseSensitive, 'wholeWord': wholeWord},
      );
      if (!mounted || generation != _searchGeneration) return;
      if (result?.error != null) logPreview('Search failed: ${result?.error}');
      return onCount((result?.value as num?)?.toInt() ?? 0, done: true);
    }
    onCount(0, done: true);
  }

  Future<void> _pageCalls = Future.value();

  /// Runs [body] in the bundled page after every earlier call has finished. Android's
  /// WebView doesn't keep the order of separate calls: a clear sent before a search
  /// could land after it and wipe its highlights.
  Future<CallAsyncJavaScriptResult?> _callPage(
    String body, [
    Map<String, dynamic> args = const {},
  ]) {
    final call = _pageCalls.then(
      (_) =>
          (_webPage?.call(body, args).then((value) => CallAsyncJavaScriptResult(value: value)) ??
                  _webController!.callAsyncJavaScript(functionBody: body, arguments: args))
              .catchError((Object e) => CallAsyncJavaScriptResult(error: '$e')),
    );
    _pageCalls = call;
    return call;
  }

  @override
  Future<void> showMatch(int index) async {
    if (_isWebDocument) {
      await _callPage('return await showMatch(index);', {'index': index});
      return;
    }
    setState(() => _currentMatch = index);
    if (_paragraphs.isNotEmpty && index < _textMatches.length) {
      final paragraph = _textMatches[index].$1;
      // The list is lazy, so a far paragraph isn't built: jump near it first. The
      // list's extent is an estimate that sharpens as it builds, hence a few tries.
      for (var i = 0; i < 4 && _paragraphKeys[paragraph].currentContext == null; i++) {
        if (!_scrollController.hasClients) return;
        final position = _scrollController.position;
        _scrollController.jumpTo(position.maxScrollExtent * paragraph / _paragraphs.length);
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
      }
      final target = _paragraphKeys[paragraph].currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(
          target,
          alignment: 0.4,
          duration: const Duration(milliseconds: 250),
        );
      }
    } else if (index < _pdfMatches.length) {
      _scrollToPdfMatch(_pdfMatches[index]);
    }
  }

  @override
  void clearMatches() {
    _searchGeneration++;
    if (_isWebDocument) _callPage('clearSearch();');
    if (!mounted) return;
    setState(() {
      _pdfMatches = const [];
      _pdfMatchesByPage.clear();
      _textMatches = const [];
      _currentMatch = -1;
    });
  }

  double _aspectRatioOf(int page) => _aspectRatios[page] ?? _aspectRatios[0] ?? 1.414;

  /// Each page's laid-out height, as the list draws them.
  List<double> _pageHeights() {
    final pageWidth = (context.size?.width ?? 0) - _pagePadding.horizontal;
    return [for (var i = 0; i < _pageCount; i++) pageWidth * _aspectRatioOf(i)];
  }

  /// Offset of page [index]'s top in the list, every page at its laid-out height.
  double _pageTop(int index) =>
      _pagePadding.top + _pageHeights().take(index).fold(0.0, (sum, h) => sum + h + _pageGap);

  /// Centres the match's first line.
  void _scrollToPdfMatch(PdfTextMatch match) {
    if (!_scrollController.hasClients) return;
    final lineTop = match.rects.isEmpty ? 0.0 : match.rects.first.top;
    final target = _pageTop(match.page) + _pageHeights()[match.page] * lineTop;
    _scrollTo(target - _scrollController.position.viewportDimension / 2);
  }

  Future<void> _scrollTo(double offset, {bool animate = true}) async {
    final position = _scrollController.position;
    offset = offset.clamp(0.0, double.infinity);
    if (!animate || (offset - position.pixels).abs() > 3 * position.viewportDimension) {
      _scrollController.jumpTo(offset); // far: animating would render every page between
    } else {
      await _scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  // ---- Build ----

  @override
  Widget build(BuildContext context) {
    final theme = DocumentPreviewTheme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(theme.borderRadius!),
      child: ColoredBox(
        color: theme.backgroundColor!,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_webViewFile != null &&
                _paragraphs.isEmpty &&
                _status != _PreviewStatus.unavailable)
              _buildWebView(),
            if (_webDocument != null &&
                _paragraphs.isEmpty &&
                _status != _PreviewStatus.unavailable)
              _buildDocumentWebView(),
            if (_status == _PreviewStatus.loaded && _paragraphs.isNotEmpty) _buildTextPage(theme),
            if (_status == _PreviewStatus.loaded && _pageCount > 0) ...[
              _buildPages(theme),
              Positioned(
                top: 10,
                right: 12,
                child:
                    widget.pageIndicatorBuilder?.call(context, _currentPage, _pageCount) ??
                    _PageIndicator('Page $_currentPage of $_pageCount', theme),
              ),
            ],
            if (_status == _PreviewStatus.loading)
              widget.loadingBuilder?.call(context) ??
                  _PreviewMessage(
                    theme: theme,
                    icon: CircularProgressIndicator(
                      color: widget.accentColor ?? theme.progressColor,
                      backgroundColor:
                          widget.accentColor?.withValues(alpha: 0.12) ?? theme.progressTrackColor,
                      strokeWidth: 3,
                    ),
                    title: widget.loadingTitle,
                    subtitle: widget.loadingMessage,
                  ),
            if (_status == _PreviewStatus.password) _buildPasswordPrompt(theme),
            if (_status == _PreviewStatus.unavailable)
              widget.unavailableBuilder?.call(context) ??
                  _PreviewMessage(
                    theme: theme,
                    icon: widget.unavailableIcon ?? _MessageIcon(Icons.description_outlined, theme),
                    title: widget.unavailableTitle,
                    subtitle: widget.unavailableMessage,
                  ),
          ],
        ),
      ),
    );
  }

  Widget _buildPasswordPrompt(DocumentPreviewTheme theme) {
    final request = DocumentPasswordRequest(incorrect: _passwordIncorrect, submit: _submitPassword);
    return widget.passwordBuilder?.call(context, request) ??
        _PreviewMessage(
          theme: theme,
          icon: widget.passwordIcon ?? _MessageIcon(Icons.lock_outline, theme),
          title: widget.passwordTitle,
          subtitle: widget.passwordMessage,
          child: _PasswordForm(
            request: request,
            hint: widget.passwordHint,
            incorrectMessage: widget.passwordIncorrectMessage,
            submitLabel: widget.passwordSubmitLabel,
            theme: theme,
          ),
        );
  }

  Widget _buildWebView() {
    final (:file, :bytes) = _webViewFile!;
    // WKWebView draws DOC/PPT as black text with no page behind it: on white
    // paper, as every other format, or it is unreadable in dark mode.
    return ColoredBox(color: Colors.white, child: _buildNativeFileWebView(file, bytes));
  }

  Widget _buildNativeFileWebView(File file, Uint8List bytes) {
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(file.uri)),
      initialSettings: InAppWebViewSettings(
        allowingReadAccessTo: WebUri.uri(file.parent.uri),
        transparentBackground: true,
        useShouldOverrideUrlLoading: true,
      ),
      shouldOverrideUrlLoading: _openLinksExternally,
      // Claim drags so an enclosing bottom sheet doesn't swallow the scroll.
      gestureRecognizers: const {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
      onLoadStop: (_, _) => _setStatus(_PreviewStatus.loaded),
      onReceivedError: (_, request, _) {
        if (request.isForMainFrame ?? true) _showText(bytes);
      },
    );
  }

  /// Links tapped in the document open in the system browser/app; the WebView only
  /// ever loads the local preview itself (file:, in-page #anchors, data:/blob: images).
  Future<NavigationActionPolicy> _openLinksExternally(
    InAppWebViewController _,
    NavigationAction action,
  ) async {
    final url = action.request.url;
    if (url == null || const {'file', 'about', 'data', 'blob'}.contains(url.scheme)) {
      return NavigationActionPolicy.ALLOW;
    }
    final launched = await launchUrl(
      url,
      mode: LaunchMode.externalApplication,
    ).catchError((_) => false);
    if (!launched) logPreview('No app to open $url');
    return NavigationActionPolicy.CANCEL;
  }

  /// Rendered offline by the bundled scripts (assets/document_preview.html).
  /// DOCX/RTF fall back to the text reader if they fail.
  Widget _buildDocumentWebView() {
    if (kIsWeb) {
      return WebPage.view((page) {
        _webPage = page;
        // Links open in a new tab; the iframe only ever shows the document.
        page.call(
          "document.addEventListener('click', (e) => {"
          "  const a = e.target.closest && e.target.closest('a[href]');"
          "  if (a && !a.getAttribute('href').startsWith('#')) { a.target = '_blank'; a.rel = 'noopener'; }"
          '}, true);',
        );
        _renderWebDocument();
      });
    }
    return InAppWebView(
      initialFile: documentPreviewHtml,
      initialSettings: InAppWebViewSettings(
        transparentBackground: true,
        useShouldOverrideUrlLoading: true,
      ),
      shouldOverrideUrlLoading: _openLinksExternally,
      // Claim drags so an enclosing bottom sheet doesn't swallow the scroll.
      gestureRecognizers: const {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)},
      // Surfaces unmapped icon codes and render errors from the page.
      onConsoleMessage: (_, message) => logPreview('JS: ${message.message}'),
      onWebViewCreated: (controller) {
        _webController = controller;
        controller.addJavaScriptHandler(
          handlerName: 'doubleTap',
          callback: (args) => _webDoubleTap(controller, args),
        );
        controller.addJavaScriptHandler(
          handlerName: 'page',
          callback: (args) {
            if (!mounted) return;
            _webCurrentPage = (args[0] as num).toInt();
            _webPageCount = (args[1] as num).toInt();
            _pageChanged();
          },
        );
      },
      onLoadStop: (_, _) => _renderWebDocument(),
    );
  }

  /// Draws the document in the loaded page.
  Future<void> _renderWebDocument() async {
    final document = _webDocument;
    if (_webRenderStarted || document == null || !mounted) return; // load can fire twice
    _webRenderStarted = true;
    final result = await _callPage(
      "document.body.classList.toggle('wrap-cells', wrap);"
      'for (const [k, v] of Object.entries(colors)) '
      "document.documentElement.style.setProperty('--dp-' + k, v);"
      'return await ${document.render}(b64, width);',
      {
        'b64': base64Encode(document.bytes),
        'width': context.size?.width ?? 0,
        'wrap': widget.wrapSheetText,
        'colors': _cssColors(DocumentPreviewTheme.of(context)),
      },
    );
    if (result?.value == true) {
      _setStatus(_PreviewStatus.loaded);
      _callPage('reportPage();'); // reports the first page, then every change
      return;
    }
    logPreview('${document.render} failed: ${result?.error}');
    await _showText(document.bytes);
  }

  /// Mobile WebKit/Chromium drop native double-tap zoom on width=device-width pages,
  /// so the page reports the tap (document CSS px) and the WebView zooms natively:
  /// zoomed in -> back to fit, at fit -> [_doubleTapZoom]x centred on the tap.
  // ponytail: Android scroll maths (px = css * zoom * dpr) unverified on a device.
  Future<void> _webDoubleTap(InAppWebViewController controller, List<dynamic> args) async {
    if (!_webViewZooms) return;
    final scale = await controller.getZoomScale() ?? 1;
    if (scale > 1.05) return controller.zoomBy(zoomFactor: 1 / scale);
    await controller.zoomBy(zoomFactor: _doubleTapZoom);
    if (!mounted) return;
    final size = context.size ?? Size.zero;
    final s = scale * _doubleTapZoom;
    final unit = Platform.isAndroid ? MediaQuery.devicePixelRatioOf(context) : 1.0;
    if (Platform.isAndroid) await Future<void>.delayed(const Duration(milliseconds: 300));
    await controller.scrollTo(
      x: (((args[0] as num) * s - size.width / 2) * unit).round().clamp(0, 1 << 30),
      y: (((args[1] as num) * s - size.height / 2) * unit).round().clamp(0, 1 << 30),
    );
  }

  /// DOCX/RTF text on a single white page card, styled like the rendered PDF pages.
  /// Built lazily: a 500-page DOC is millions of characters, and laying it all out
  /// at once froze the UI for seconds.
  Widget _buildTextPage(DocumentPreviewTheme theme) {
    const base = TextStyle(color: _ink, fontSize: 12, height: 1.4);
    final matchesByParagraph = <int, List<(int, int, int)>>{}; // paragraph -> (index, start, end)
    for (final (index, (paragraph, start, end)) in _textMatches.indexed) {
      matchesByParagraph.putIfAbsent(paragraph, () => []).add((index, start, end));
    }
    Widget paragraph(int i) {
      final p = _paragraphs[i];
      return Padding(
        key: _paragraphKeys[i],
        padding: EdgeInsets.only(top: p.heading ? 10 : 2, bottom: 2),
        child: Text.rich(
          TextSpan(
            style: p.heading ? base.copyWith(fontSize: 14, fontWeight: FontWeight.bold) : base,
            children: [
              if (p.bullet) const TextSpan(text: '•  '),
              ...highlightedRuns(
                p.runs,
                matchesByParagraph[i] ?? const [],
                current: _currentMatch,
                highlight: theme.highlightColor!,
                currentHighlight: theme.currentHighlightColor!,
              ),
            ],
          ),
        ),
      );
    }

    return _scrollbar(
      theme,
      _Zoomable(
        _zoom,
        CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverPadding(
              padding: _pagePadding.copyWith(left: 16, right: 16),
              sliver: DecoratedSliver(
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(theme.pageBorderRadius!),
                  boxShadow: theme.pageShadow,
                ),
                sliver: SliverPadding(
                  padding: const EdgeInsets.all(20),
                  sliver: SliverList.builder(
                    itemCount: _paragraphs.length + 1,
                    itemBuilder: (_, i) => i > 0
                        ? paragraph(i - 1)
                        : Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              widget.textOnlyLabel,
                              style: base.copyWith(
                                color: _inkSecondary,
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPages(DocumentPreviewTheme theme) => _scrollbar(
    theme,
    _Zoomable(
      _zoom,
      ListView.separated(
        controller: _scrollController,
        padding: _pagePadding,
        itemCount: _pageCount,
        separatorBuilder: (_, _) => const SizedBox(height: _pageGap),
        itemBuilder: (_, index) => _buildPage(index, theme),
      ),
    ),
  );

  /// Draggable thumb for the PDF pages and the text page (only one is ever shown, so
  /// they share [_scrollController]).
  Widget _scrollbar(DocumentPreviewTheme theme, Widget child) {
    return RawScrollbar(
      controller: _scrollController,
      thumbVisibility: true,
      trackVisibility: true,
      thickness: 3,
      radius: const Radius.circular(2),
      thumbColor: theme.scrollbarThumbColor,
      trackColor: theme.scrollbarTrackColor,
      trackBorderColor: Colors.transparent,
      padding: const EdgeInsets.fromLTRB(0, 10, 4, 10),
      child: child,
    );
  }

  /// A rendered page, or a blank page of the same shape while it renders, with its
  /// search matches drawn over it.
  Widget _buildPage(int index, DocumentPreviewTheme theme) {
    final page = _pages[index];
    if (page == null && !_failedPages.contains(index)) {
      _wantedPages.add(index);
      _fetchPages(); // runs until its first await; setState only happens after
    }
    final matches = _pdfMatchesByPage[index];
    // Pages not yet drawn: the shape from pageSizes, or the first page's until it arrives.
    return AspectRatio(
      aspectRatio: 1 / _aspectRatioOf(index),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(theme.pageBorderRadius!),
          boxShadow: theme.pageShadow,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (page != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(theme.pageBorderRadius!),
                child: Image.memory(page, fit: BoxFit.fill, gaplessPlayback: true),
              ),
            if (matches != null)
              CustomPaint(
                painter: PdfMatchPainter(
                  matches: [for (final i in matches) _pdfMatches[i]],
                  current: matches.contains(_currentMatch) ? _pdfMatches[_currentMatch] : null,
                  highlight: theme.highlightColor!,
                  currentHighlight: theme.currentHighlightColor!,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Paints search matches over a PDF page; rects are fractions of the page.
@visibleForTesting
class PdfMatchPainter extends CustomPainter {
  PdfMatchPainter({
    required this.matches,
    required this.current,
    required this.highlight,
    required this.currentHighlight,
  });

  final List<PdfTextMatch> matches;
  final PdfTextMatch? current;
  final Color highlight;
  final Color currentHighlight;

  @override
  void paint(Canvas canvas, Size size) {
    for (final match in matches) {
      final paint = Paint()..color = identical(match, current) ? currentHighlight : highlight;
      for (final r in match.rects) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(
              r.left * size.width - 1,
              r.top * size.height - 1,
              r.right * size.width + 1,
              r.bottom * size.height + 1,
            ),
            const Radius.circular(2),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(PdfMatchPainter old) =>
      !listEquals(old.matches, matches) ||
      old.current != current ||
      old.highlight != highlight ||
      old.currentHighlight != currentHighlight;
}

/// [runs] of a paragraph as spans, with the parts inside [matches] ((index, start,
/// end) in the paragraph's text) highlighted; the match numbered [current] stands out.
@visibleForTesting
List<TextSpan> highlightedRuns(
  List<(String, bool)> runs,
  List<(int, int, int)> matches, {
  required int current,
  required Color highlight,
  required Color currentHighlight,
}) {
  const bold = TextStyle(fontWeight: FontWeight.bold);
  if (matches.isEmpty) {
    return [for (final (text, b) in runs) TextSpan(text: text, style: b ? bold : null)];
  }
  final spans = <TextSpan>[];
  var offset = 0;
  for (final (text, isBold) in runs) {
    final runEnd = offset + text.length;
    // Cut points inside this run: match starts and ends.
    final cuts = <int>{
      offset,
      runEnd,
      for (final (_, s, e) in matches) ...[s, e],
    }.where((c) => c >= offset && c <= runEnd).toList()..sort();
    for (var k = 0; k + 1 < cuts.length; k++) {
      final (from, to) = (cuts[k], cuts[k + 1]);
      if (from == to) continue;
      final hit = matches.where((m) => m.$2 <= from && to <= m.$3).firstOrNull;
      final background = hit == null
          ? null
          : hit.$1 == current
          ? currentHighlight
          : highlight;
      spans.add(
        TextSpan(
          text: text.substring(from - offset, to - offset),
          style: (isBold ? bold : const TextStyle()).copyWith(backgroundColor: background),
        ),
      );
    }
    offset = runEnd;
  }
  return spans;
}

class _PasswordForm extends StatefulWidget {
  const _PasswordForm({
    required this.request,
    required this.hint,
    required this.incorrectMessage,
    required this.submitLabel,
    required this.theme,
  });

  final DocumentPasswordRequest request;
  final DocumentPreviewTheme theme;
  final String hint;
  final String incorrectMessage;
  final String submitLabel;

  @override
  State<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends State<_PasswordForm> {
  final _text = TextEditingController();
  bool _obscured = true;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.isNotEmpty) widget.request.submit(_text.text);
  }

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: _text,
      obscureText: _obscured,
      autocorrect: false,
      enableSuggestions: false,
      // The keyboard's action key submits, same as the arrow.
      textInputAction: TextInputAction.go,
      onSubmitted: (_) => _submit(),
      decoration: (widget.theme.passwordFieldDecoration ?? const InputDecoration()).copyWith(
        labelText: widget.hint,
        errorText: widget.request.incorrect ? widget.incorrectMessage : null,
        suffixIcon: IconButton(
          icon: Icon(_obscured ? Icons.visibility_outlined : Icons.visibility_off_outlined),
          onPressed: () => setState(() => _obscured = !_obscured),
        ),
      ),
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 360),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: field),
          // Submit, beside the field: slides in once something is typed.
          ListenableBuilder(
            listenable: _text,
            builder: (context, _) => AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(scale: animation, child: child),
                ),
                child: _text.text.isEmpty
                    ? const SizedBox.shrink()
                    : Padding(
                        // Centred on the 56 dp field.
                        padding: const EdgeInsetsDirectional.only(start: 8, top: 4),
                        child: IconButton.filled(
                          tooltip: widget.submitLabel,
                          iconSize: 24,
                          constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                          icon: const Icon(Icons.arrow_forward),
                          style: widget.theme.passwordButtonStyle,
                          onPressed: _submit,
                        ),
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PageIndicator extends StatelessWidget {
  const _PageIndicator(this.text, this.theme);

  final String text;
  final DocumentPreviewTheme theme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: theme.pageIndicatorColor,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Text(text.toUpperCase(), style: theme.pageIndicatorTextStyle),
    );
  }
}

/// Icon in a circle, for the unavailable and password states.
class _MessageIcon extends StatelessWidget {
  const _MessageIcon(this.icon, this.theme);

  final IconData icon;
  final DocumentPreviewTheme theme;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: theme.iconBackgroundColor, shape: BoxShape.circle),
      child: Icon(icon, size: 32, color: theme.iconColor),
    );
  }
}

class _PreviewMessage extends StatelessWidget {
  const _PreviewMessage({
    required this.theme,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.child,
  });

  final DocumentPreviewTheme theme;
  final Widget icon;
  final String title;
  final String subtitle;

  /// Below the subtitle, e.g. the password field.
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            icon,
            const SizedBox(height: 8),
            Text(title, textAlign: TextAlign.center, style: theme.titleStyle),
            const SizedBox(height: 8),
            Text(subtitle, textAlign: TextAlign.center, style: theme.messageStyle),
            if (child != null) ...[const SizedBox(height: 16), child!],
          ],
        ),
      ),
    );
  }
}

/// Theme colours for the bundled page's CSS variables (--dp-background, ...).
Map<String, String> _cssColors(DocumentPreviewTheme theme) => {
  'background': cssColor(theme.backgroundColor!),
  'highlight': cssColor(theme.highlightColor!),
  'current': cssColor(theme.currentHighlightColor!),
};

/// `rgba(r, g, b, a)` for CSS.
@visibleForTesting
String cssColor(Color c) =>
    'rgba(${(c.r * 255).round()}, ${(c.g * 255).round()}, ${(c.b * 255).round()}, '
    '${c.a.toStringAsFixed(3)})';

// Top level: a closure in the State would capture `this` (and widget.file, a
// Future), which can't cross the isolate boundary.
DocumentType? _detect((Uint8List, String) args) => detectDocumentType(args.$1, fileName: args.$2);

// Pinch and double-tap zoom for the Flutter-drawn previews (PDF pages, text page);
// the list keeps vertical scrolling, the viewer pans sideways once zoomed.
class _Zoomable extends StatefulWidget {
  const _Zoomable(this.transform, this.child);

  /// Owned by the preview, which also zooms for [DocumentPreviewController.zoomIn].
  final TransformationController transform;
  final Widget child;

  @override
  State<_Zoomable> createState() => _ZoomableState();
}

class _ZoomableState extends State<_Zoomable> {
  var _tap = Offset.zero;

  /// Zoomed in: back to fit. At fit: [_doubleTapZoom]x around the tapped point.
  void _toggle() {
    final transform = widget.transform;
    transform.value = transform.value.getMaxScaleOnAxis() > 1.01
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(
              -_tap.dx * (_doubleTapZoom - 1),
              -_tap.dy * (_doubleTapZoom - 1),
              0,
              1,
            )
            ..scaleByDouble(_doubleTapZoom, _doubleTapZoom, 1, 1));
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onDoubleTapDown: (d) => _tap = d.localPosition,
    onDoubleTap: _toggle,
    child: InteractiveViewer(
      transformationController: widget.transform,
      maxScale: _maxZoom,
      child: widget.child,
    ),
  );
}
