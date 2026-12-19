import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/note_attachment_resolver.dart';
import '../data/note_file_store.dart';
import '../data/note_id_generator.dart';
import '../data/note_markdown_autosave_coordinator.dart';
import '../data/note_transfer_service.dart';
import '../data/notes_repository.dart';
import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../markdown/note_markdown_renderer.dart';
import '../markdown/interactive/links/note_markdown_link_resolver.dart';
import '../markdown/editor/note_markdown_document_controller.dart';
import '../models/note_attachment.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../models/note_revision.dart';
import '../models/note_link.dart';
import '../models/note_template.dart';
import '../services/note_log_service.dart';
import '../services/note_markdown_performance_recorder.dart';
import '../services/note_link_navigation.dart';
import '../services/note_link_reference_codec.dart';
import '../widgets/note_markdown_live_editor.dart';
import '../utils/note_text_direction.dart';

typedef NoteMarkdownImagePicker = Future<XFile?> Function();
typedef NoteMarkdownFilePicker = Future<PlatformFile?> Function();
typedef NoteMarkdownImageStore = Future<StoredNoteFile> Function({
  required String sourcePath,
  required String pageId,
  required String folder,
  required String originalName,
  required int maxBytes,
});
typedef NoteMarkdownPlatformFileStore = Future<StoredNoteFile> Function({
  required PlatformFile pickedFile,
  required String pageId,
  required String folder,
  required int maxBytes,
});

class _MarkdownEditorSaveSnapshot {
  const _MarkdownEditorSaveSnapshot({
    required this.contentMd,
    required this.title,
    required this.summary,
    required this.attachments,
  });

  final String contentMd;
  final String title;
  final String summary;
  final List<NoteAttachment> attachments;
}

/// Edits the note body as one Markdown source string. Preview ASTs are
/// ephemeral and read-only; they are never persisted or used as save input.
class NoteMarkdownEditorScreen extends StatefulWidget {
  const NoteMarkdownEditorScreen({
    super.key,
    required this.category,
    this.page,
    this.repository,
    this.fileStore,
    this.pickImage,
    this.pickFile,
    this.storeImage,
    this.storePlatformFile,
    this.initialHeading,
    this.initialAnchorId,
  });

  final NoteCategory category;
  final NotePage? page;
  final NotesRepository? repository;
  final NoteFileStore? fileStore;
  final NoteMarkdownImagePicker? pickImage;
  final NoteMarkdownFilePicker? pickFile;
  final NoteMarkdownImageStore? storeImage;
  final NoteMarkdownPlatformFileStore? storePlatformFile;

  // Optional source-navigation hints. Anchors are explicit Markdown syntax;
  // the editor never creates paragraph or block identities.
  final String? initialHeading;
  final String? initialAnchorId;

  @override
  State<NoteMarkdownEditorScreen> createState() =>
      _NoteMarkdownEditorScreenState();
}

class _NoteMarkdownEditorScreenState extends State<NoteMarkdownEditorScreen>
    with WidgetsBindingObserver {
  final _engine = const NoteMarkdownEngine();
  final _picker = ImagePicker();

  late final NotesRepository _repository;
  late final NoteMarkdownLinkResolver _linkResolver;
  late final NoteFileStore _fileStore;
  late final NoteAttachmentResolver _attachmentResolver;
  final Map<String, Future<NoteAttachmentResolution>>
  _attachmentResolutionFutures = {};
  late final NoteMarkdownDocumentController _document;
  late final TextEditingController _title;
  late final TextEditingController _summary;
  final _titleUndo = UndoHistoryController();
  final _performanceRecorder = NoteMarkdownPerformanceRecorder();
  final GlobalKey _performanceRenderRootKey = GlobalKey(
    debugLabel: 'note-markdown-performance-root',
  );
  final _bodyFocus = FocusNode();
  final Map<String, NoteAttachment> _pendingAttachments = {};
  late final NoteMarkdownAutosaveCoordinator<_MarkdownEditorSaveSnapshot>
  _autosave;
  String? _pageId;
  int _contentVersion = 1;
  String _savedBody = '';
  String _savedTitle = '';
  String _savedSummary = '';
  bool _ready = false;
  bool _loading = true;
  bool _saving = false;
  bool _picking = false;
  bool _closing = false;
  bool _didSave = false;
  String? _loadError;
  String? _saveError;

  TextEditingValue get _bodyValue {
    final state = _document.state;
    return TextEditingValue(
      text: state.source,
      selection: state.selection,
      composing: state.composingRange,
    );
  }

  bool get _dirty =>
      _document.state.source != _savedBody ||
      _title.text.trim() != _savedTitle ||
      _summary.text.trim() != _savedSummary ||
      _pendingAttachments.isNotEmpty;

  bool get _rtl =>
      (Directionality.maybeOf(context) ?? TextDirection.ltr) ==
      TextDirection.rtl;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? NotesRepository();
    _linkResolver = NoteMarkdownLinkResolver(repository: _repository);
    _fileStore = widget.fileStore ?? NoteFileStore();
    _attachmentResolver = NoteAttachmentResolver(
      repository: _repository,
      fileStore: _fileStore,
    );
    _document = NoteMarkdownDocumentController(source: '');
    _title = TextEditingController();
    _summary = TextEditingController();
    _autosave = NoteMarkdownAutosaveCoordinator<_MarkdownEditorSaveSnapshot>(
      captureSnapshot: _captureSaveSnapshot,
      persistSnapshot: _persistSnapshot,
      shouldRetry: (error) => error is! NoteContentConflictException,
      onError: (error, stackTrace) {
        if (mounted) setState(() => _saveError = error.toString());
      },
    );
    _title.addListener(_metadataChanged);
    _summary.addListener(_metadataChanged);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    try {
      await _repository.initialize();
      NotePage? page = widget.page;
      if (page != null) {
        page = await _repository.getPageById(page.id);
        if (page == null) throw StateError('الملاحظة المطلوبة لم تعد متاحة.');
      }
      _pageId = page?.id;
      _contentVersion = page?.contentVersion ?? 1;
      _savedBody = page?.contentMd ?? '';
      _savedTitle = page?.title ?? '';
      _savedSummary = page?.summary ?? '';
      final initialSelection = TextSelection.collapsed(
        offset: _savedBody.length,
      );
      _document.reset(
        _savedBody,
        selection: initialSelection,
        markAsSaved: true,
      );
      final requestedAnchor = widget.initialAnchorId?.trim() ?? '';
      if (requestedAnchor.isNotEmpty) {
        final parsed = _engine.parse(_savedBody);
        for (final reference in parsed.references) {
          if (reference.type == NoteMarkdownReferenceType.anchor &&
              reference.uri.isEmpty &&
              reference.targetId == requestedAnchor) {
            final offset = reference.range.end
                .clamp(0, _savedBody.length)
                .toInt();
            _document.updateSelection(TextSelection.collapsed(offset: offset));
            break;
          }
        }
      }
      _title.text = _savedTitle;
      _summary.text = _savedSummary;
      if (!mounted) return;
      setState(() {
        _ready = true;
        _loading = false;
      });
      if (requestedAnchor.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _bodyFocus.requestFocus();
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error.toString();
      });
    }
  }

  _MarkdownEditorSaveSnapshot _captureSaveSnapshot() =>
      _MarkdownEditorSaveSnapshot(
        contentMd: _document.state.source,
        title: _title.text.trim(),
        summary: _summary.text.trim(),
        attachments: List<NoteAttachment>.unmodifiable(
          _pendingAttachments.values,
        ),
      );

  void _applyBodyValue(
    TextEditingValue value, {
    NoteEditOrigin origin = NoteEditOrigin.programmatic,
  }) {
    final previous = _document.state;
    final updateTimer = _performanceRecorder.isRecording
        ? (Stopwatch()..start())
        : null;
    final next = _document.applyTextEditingValue(value, origin: origin);
    updateTimer?.stop();
    if (updateTimer != null && previous.source != next.source) {
      _performanceRecorder.recordDocumentUpdate(
        durationMicros: updateTimer.elapsedMicroseconds,
        origin: origin.name,
        lightweightEditorMetrics: <String, Object?>{
          'source_utf16_units': next.source.length,
          'document_revision': next.revision,
        },
        stageTimings: _document.lastEditDiagnostics,
      );
    }
    if (!_ready || !mounted) return;

    if (previous.source != next.source) {
      if (_saveError != null) setState(() => _saveError = null);
      _scheduleSave();
    }
  }

  Map<String, Object?> _documentPerformanceMetrics() {
    final state = _document.state;
    final counts = <String, int>{};

    void visit(NoteMarkdownNode node) {
      counts.update(node.type.name, (count) => count + 1, ifAbsent: () => 1);
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final block in state.document.blocks) {
      visit(block);
    }

    int count(String type) => counts[type] ?? 0;

    return <String, Object?>{
      'source_utf16_units': state.source.length,
      'top_level_blocks': state.document.blocks.length,
      'ast_node_count': counts.values.fold<int>(0, (sum, value) => sum + value),
      'table_nodes': count('table'),
      'callout_nodes': count('callout'),
      'math_block_nodes': count('mathBlock'),
      'inline_math_nodes': count('inlineMath'),
      'mermaid_nodes': count('mermaidBlock'),
      'code_block_nodes': count('codeBlock'),
      'reference_count': state.document.references.length,
      'parse_diagnostic_count': state.document.diagnostics.length,
      'document_revision': state.revision,
    };
  }

  Map<String, Object?> _renderTreePerformanceMetrics() {
    final root = _performanceRenderRootKey.currentContext?.findRenderObject();
    if (root == null) {
      return const <String, Object?>{'render_tree_available': false};
    }

    var renderObjectCount = 0;
    var renderEditableCount = 0;
    var renderParagraphCount = 0;
    var renderFlexCount = 0;

    void visit(RenderObject child) {
      renderObjectCount++;
      if (child is RenderEditable) renderEditableCount++;
      if (child is RenderParagraph) renderParagraphCount++;
      if (child is RenderFlex) renderFlexCount++;
      child.visitChildren(visit);
    }

    visit(root);
    return <String, Object?>{
      'render_tree_available': true,
      'render_object_count': renderObjectCount,
      'render_editable_count': renderEditableCount,
      'render_paragraph_count': renderParagraphCount,
      'render_flex_count': renderFlexCount,
    };
  }

  Map<String, Object?> _currentPerformanceSnapshot() => <String, Object?>{
    ..._documentPerformanceMetrics(),
    ..._renderTreePerformanceMetrics(),
  };

  void _startPerformanceCapture() {
    if (_performanceRecorder.isRecording || !_ready || _loading) return;
    final media = MediaQuery.of(context);
    final buildMode = kProfileMode
        ? 'profile'
        : kReleaseMode
        ? 'release'
        : 'debug';

    _performanceRecorder.start(
      environment: <String, Object?>{
        'platform': Platform.operatingSystem,
        'os_version': Platform.operatingSystemVersion,
        'build_mode': buildMode,
        'logical_width': media.size.width.round(),
        'logical_height': media.size.height.round(),
        'device_pixel_ratio': media.devicePixelRatio,
        'locale': Localizations.localeOf(context).toLanguageTag(),
      },
      initialEditorMetrics: _currentPerformanceSnapshot(),
    );
    setState(() {});
    _message(
      _rtl
          ? 'بدأ تسجيل الأداء. مرّر المستند وجرّب الكتابة، ثم اضغط زر الإيقاف لتصدير التقرير.'
          : 'Performance capture started. Scroll and edit, then stop to export the report.',
    );
  }

  Future<void> _stopAndSharePerformanceCapture() async {
    if (!_performanceRecorder.isRecording) return;
    final export = _performanceRecorder.stopAndExport(
      finalEditorMetrics: _currentPerformanceSnapshot(),
    );
    if (mounted) setState(() {});
    try {
      final file = await export;
      if (!mounted) return;
      await Share.shareXFiles(
        [XFile(file.path)],
        text: _rtl
            ? 'تقرير قياس أداء محرر Markdown'
            : 'Markdown editor performance report',
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'markdown_performance_capture',
        event: 'performance_report_export_failed',
        error: error,
        stackTrace: stackTrace,
        level: 'error',
      );
      if (mounted) {
        _message(
          _rtl
              ? 'تعذر تصدير تقرير الأداء.'
              : 'Could not export the performance report.',
        );
      }
    } finally {
      if (mounted) setState(() {});
    }
  }

  Future<void> _togglePerformanceCapture() async {
    if (_performanceRecorder.isRecording) {
      await _stopAndSharePerformanceCapture();
    } else {
      _startPerformanceCapture();
    }
  }

  void _metadataChanged() {
    if (!_ready || !mounted) return;
    setState(() => _saveError = null);
    _scheduleSave();
  }

  void _scheduleSave() {
    if (!_dirty) return;
    _autosave.markDirty();
  }

  Future<void> _persistSnapshot(_MarkdownEditorSaveSnapshot snapshot) async {
    final body = snapshot.contentMd;
    final title = snapshot.title;
    final summaryText = snapshot.summary;
    final summary = summaryText.isEmpty ? null : summaryText;
    if (_pageId == null &&
        body.trim().isEmpty &&
        title.isEmpty &&
        summaryText.isEmpty &&
        snapshot.attachments.isEmpty) {
      return;
    }

    if (mounted) {
      setState(() {
        _saving = true;
        _saveError = null;
      });
    }
    try {
      if (_pageId == null) {
        final page = await _repository.createPage(
          categoryId: widget.category.id,
          title: title,
          summary: summary,
          contentMd: body,
        );
        _pageId = page.id;
        _contentVersion = page.contentVersion;
        _savedBody = page.contentMd;
        _savedTitle = page.title;
        _savedSummary = page.summary ?? '';
        _didSave = true;
      }

      final pageId = _pageId!;
      if (title != _savedTitle || summaryText != _savedSummary) {
        final metadata = await _repository.updatePageMetadata(
          pageId: pageId,
          title: title,
          summary: summary,
        );
        _savedTitle = metadata.title;
        _savedSummary = metadata.summary ?? '';
        _didSave = true;
      }

      // Clean only orphan candidates captured by this save generation.
      // Also inspect the live controller: a newer edit may have reinserted the
      // attachment while this older snapshot was being persisted.
      final liveBody = _document.state.source;
      for (final item in snapshot.attachments) {
        final marker = 'observant-attachment://' + item.id;
        if (!body.contains(marker) &&
            !liveBody.contains(marker) &&
            identical(_pendingAttachments[item.id], item)) {
          await _fileStore.deleteManagedFile(item.localPath);
          _pendingAttachments.remove(item.id);
          _attachmentResolutionFutures.remove(marker);
        }
      }
      final attachments = snapshot.attachments
          .where((item) => body.contains('observant-attachment://' + item.id))
          .toList(growable: false);

      if (body != _savedBody || attachments.isNotEmpty) {
        final saved = await _repository.saveMarkdownContent(
          pageId: pageId,
          contentMd: body,
          expectedContentVersion: _contentVersion,
          attachments: attachments,
        );
        _contentVersion = saved.contentVersion;
        _savedBody = saved.contentMd;
        for (final item in attachments) {
          if (identical(_pendingAttachments[item.id], item)) {
            _pendingAttachments.remove(item.id);
          }
        }
        _didSave = true;
      }
      if (_document.state.source == _savedBody) {
        _document.markSaved();
      }
    } catch (error) {
      if (mounted) setState(() => _saveError = error.toString());
      rethrow;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _flush() async {
    try {
      await _autosave.flush();
      return !_dirty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    final saved = await _flush();
    _closing = false;
    if (!mounted) return;

    if (saved) {
      Navigator.of(context).pop(_didSave);
    } else {
      _message(
        _rtl
            ? 'تعذر حفظ أحدث التعديلات. بقيت الملاحظة مفتوحة حتى لا تفقد النص.'
            : 'The latest changes could not be saved. The note remains open.',
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(
        _autosave.flush().catchError((Object error) {
          if (mounted) setState(() => _saveError = error.toString());
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _performanceRecorder.cancel();
    _autosave.dispose();
    _document.dispose();
    _title
      ..removeListener(_metadataChanged)
      ..dispose();
    _summary
      ..removeListener(_metadataChanged)
      ..dispose();
    _titleUndo.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  void _undoMarkdown() {
    if (!_document.undo()) return;
    _syncBodyFromDocument();
  }

  void _redoMarkdown() {
    if (!_document.redo()) return;
    _syncBodyFromDocument();
  }

  void _syncBodyFromDocument() {
    if (!mounted) return;
    if (_saveError != null) setState(() => _saveError = null);
    _scheduleSave();
  }

  void _wrapSelection(String prefix, String suffix, {String placeholder = ''}) {
    final value = _bodyValue;
    final text = value.text;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: text.length);
    final start = selection.start.clamp(0, text.length).toInt();
    final end = selection.end.clamp(start, text.length).toInt();
    final selected = text.substring(start, end);
    final inner = selected.isEmpty ? placeholder : selected;
    final insertion = prefix + inner + suffix;
    final next = text.replaceRange(start, end, insertion);
    _applyBodyValue(
      TextEditingValue(
        text: next,
        selection: selected.isEmpty
            ? TextSelection(
                baseOffset: start + prefix.length,
                extentOffset: start + prefix.length + placeholder.length,
              )
            : TextSelection.collapsed(offset: start + insertion.length),
      ),
      origin: NoteEditOrigin.formatting,
    );
    _bodyFocus.requestFocus();
  }

  void _prefixLine(String prefix) {
    final text = _document.state.source;
    final selection = _document.state.selection.isValid
        ? _document.state.selection
        : TextSelection.collapsed(offset: text.length);
    final cursor = selection.extentOffset.clamp(0, text.length).toInt();
    final lineStart = cursor == 0 ? 0 : text.lastIndexOf('\n', cursor - 1) + 1;
    _applyBodyValue(
      TextEditingValue(
        text: text.replaceRange(lineStart, lineStart, prefix),
        selection: TextSelection.collapsed(offset: cursor + prefix.length),
      ),
      origin: NoteEditOrigin.formatting,
    );
    _bodyFocus.requestFocus();
  }

  void _insertAtCursor(String value) {
    final text = _document.state.source;
    final selection = _document.state.selection.isValid
        ? _document.state.selection
        : TextSelection.collapsed(offset: text.length);
    final start = selection.start.clamp(0, text.length).toInt();
    final end = selection.end.clamp(start, text.length).toInt();
    _applyBodyValue(
      TextEditingValue(
        text: text.replaceRange(start, end, value),
        selection: TextSelection.collapsed(offset: start + value.length),
      ),
      origin: NoteEditOrigin.interactive,
    );
    _bodyFocus.requestFocus();
  }

  void _insertLink() {
    final text = _document.state.source;
    final selection = _document.state.selection.isValid
        ? _document.state.selection
        : TextSelection.collapsed(offset: text.length);
    final start = selection.start.clamp(0, text.length).toInt();
    final end = selection.end.clamp(start, text.length).toInt();
    final label = text.substring(start, end).isEmpty
        ? 'Link text'
        : text.substring(start, end);
    const destination = 'https://example.com';
    final prefix = '[' + label + '](';
    final whole = prefix + destination + ')';
    _applyBodyValue(
      TextEditingValue(
        text: text.replaceRange(start, end, whole),
        selection: TextSelection(
          baseOffset: start + prefix.length,
          extentOffset: start + prefix.length + destination.length,
        ),
      ),
      origin: NoteEditOrigin.formatting,
    );
    _bodyFocus.requestFocus();
  }

  void _insertBlock(String markdown) {
    final text = _document.state.source;
    final offset = _document.state.selection.isValid
        ? _document.state.selection.start.clamp(0, text.length).toInt()
        : text.length;
    final spacing = offset > 0 && text[offset - 1] != '\n' ? '\n\n' : '';
    _insertAtCursor(spacing + markdown + '\n\n');
  }

  Future<void> _findReplace() async {
    final result = await showDialog<({String find, String replace})>(
      context: context,
      builder: (_) => _MarkdownFindReplaceDialog(isArabic: _rtl),
    );
    if (result == null || result.find.isEmpty) return;

    final updated = _document.state.source.replaceAll(
      result.find,
      result.replace,
    );
    _applyBodyValue(
      TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: updated.length),
      ),
      origin: NoteEditOrigin.interactive,
    );
  }

  List<Widget> _toolbar() => [
    _tool(Icons.undo_rounded, 'Undo', _undoMarkdown),
    _tool(Icons.redo_rounded, 'Redo', _redoMarkdown),
    _tool(
      Icons.format_bold_rounded,
      'Bold',
      () => _wrapSelection('**', '**', placeholder: 'bold text'),
    ),
    _tool(
      Icons.format_italic_rounded,
      'Italic',
      () => _wrapSelection('*', '*', placeholder: 'italic text'),
    ),
    _tool(
      Icons.format_strikethrough_rounded,
      'Strikethrough',
      () => _wrapSelection('~~', '~~', placeholder: 'strikethrough'),
    ),
    _tool(Icons.title_rounded, 'Heading', () => _prefixLine('## ')),
    _tool(
      Icons.format_list_bulleted_rounded,
      'Bullet list',
      () => _prefixLine('- '),
    ),
    _tool(
      Icons.format_list_numbered_rounded,
      'Numbered list',
      () => _prefixLine('1. '),
    ),
    _tool(Icons.check_box_outlined, 'Checklist', () => _prefixLine('- [ ] ')),
    _tool(Icons.format_quote_rounded, 'Quote', () => _prefixLine('> ')),
    _tool(
      Icons.code_rounded,
      'Code block',
      () => _wrapSelection('~~~\n', '\n~~~', placeholder: 'code'),
    ),
    _tool(Icons.link_rounded, 'Link', _insertLink),
    _tool(
      Icons.table_chart_outlined,
      'Table',
      () =>
          _insertBlock('| Column | Column |\n| --- | --- |\n| Value | Value |'),
    ),
    _tool(
      Icons.info_outline_rounded,
      'Callout',
      () => _insertBlock('> [!NOTE]\n> Important information.'),
    ),
    _tool(
      Icons.functions_rounded,
      'Math',
      () => _wrapSelection('\$\$\n', '\n\$\$', placeholder: 'x^2 + y^2'),
    ),
    _tool(
      Icons.account_tree_outlined,
      'Mermaid',
      () => _insertBlock('~~~mermaid\nflowchart TD\n  A --> B\n~~~'),
    ),
    _tool(Icons.image_outlined, 'Insert image', _pickImage),
    _tool(Icons.attach_file_rounded, 'Attach file', _pickFile),
  ];

  Widget _tool(IconData icon, String name, VoidCallback action) => IconButton(
    visualDensity: VisualDensity.compact,
    tooltip: name,
    onPressed: _saving || _picking ? null : action,
    icon: Icon(icon, size: 20),
  );

  String _escapeLabel(String value) => value
      .replaceAll(r'\', r'\\')
      .replaceAll('[', r'\[')
      .replaceAll(']', r'\]')
      .replaceAll('(', r'\(')
      .replaceAll(')', r'\)');

  Future<String> _ensurePageForMedia() async {
    if (_pageId != null) return _pageId!;
    final summaryText = _summary.text.trim();
    final page = await _repository.createPage(
      categoryId: widget.category.id,
      title: _title.text.trim(),
      summary: summaryText.isEmpty ? null : summaryText,
      contentMd: _document.state.source,
    );
    _pageId = page.id;
    _contentVersion = page.contentVersion;
    _savedBody = page.contentMd;
    if (_document.state.source == page.contentMd) {
      _document.markSaved();
    }
    _savedTitle = page.title;
    _savedSummary = page.summary ?? '';
    _didSave = true;
    if (mounted) setState(() {});
    return page.id;
  }

  Future<void> _pickImage() async {
    if (_picking || _saving) return;
    setState(() => _picking = true);
    String? storedPath;
    try {
      final picked = widget.pickImage != null
          ? await widget.pickImage!()
          : await _picker.pickImage(
              source: ImageSource.gallery,
              maxWidth: 2400,
              maxHeight: 2400,
              imageQuality: 88,
            );
      if (picked == null || !mounted) return;
      final pageId = await _ensurePageForMedia();
      final stored = widget.storeImage != null
          ? await widget.storeImage!(
              sourcePath: picked.path,
              pageId: pageId,
              folder: 'images',
              originalName: picked.name,
              maxBytes: NoteFileStore.maxImageBytes,
            )
          : await _fileStore.storePath(
              sourcePath: picked.path,
              pageId: pageId,
              folder: 'images',
              originalName: picked.name,
              maxBytes: NoteFileStore.maxImageBytes,
            );
      storedPath = stored.path;
      final now = DateTime.now();
      final attachment = NoteAttachment(
        id: NoteIdGenerator.create('attachment'),
        pageId: pageId,
        fileName: picked.name,
        mimeType: stored.mimeType,
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: stored.checksum,
        createdAt: now,
        updatedAt: now,
      );
      _pendingAttachments[attachment.id] = attachment;
      _insertAtCursor(
        '![' +
            _escapeLabel(picked.name) +
            '](observant-attachment://' +
            attachment.id +
            ')',
      );
      _scheduleSave();
    } catch (error) {
      if (storedPath != null) {
        try {
          await _fileStore.deleteManagedFile(storedPath);
        } catch (_) {}
      }
      if (mounted) _message(error.toString());
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickFile() async {
    if (_picking || _saving) return;
    setState(() => _picking = true);
    String? storedPath;
    try {
      PlatformFile? picked;
      if (widget.pickFile != null) {
        picked = await widget.pickFile!();
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.any,
          allowMultiple: false,
          withReadStream: true,
        );
        if (result != null && result.files.isNotEmpty) {
          picked = result.files.single;
        }
      }
      if (picked == null || !mounted) return;
      final pageId = await _ensurePageForMedia();
      final inferredMime = NoteFileStore.mimeTypeForName(picked.name) ?? '';
      final isImage = inferredMime.toLowerCase().startsWith('image/');
      final fileMaxBytes = isImage
          ? NoteFileStore.maxImageBytes
          : NoteFileStore.maxAttachmentBytes;
      final stored = widget.storePlatformFile != null
          ? await widget.storePlatformFile!(
              pickedFile: picked,
              pageId: pageId,
              folder: isImage ? 'images' : 'attachments',
              maxBytes: fileMaxBytes,
            )
          : await _fileStore.storePlatformFile(
              pickedFile: picked,
              pageId: pageId,
              folder: isImage ? 'images' : 'attachments',
              maxBytes: fileMaxBytes,
            );
      storedPath = stored.path;
      final now = DateTime.now();
      final attachment = NoteAttachment(
        id: NoteIdGenerator.create('attachment'),
        pageId: pageId,
        fileName: picked.name,
        mimeType: stored.mimeType ?? inferredMime,
        localPath: stored.path,
        sizeBytes: stored.sizeBytes,
        checksum: stored.checksum,
        createdAt: now,
        updatedAt: now,
      );
      _pendingAttachments[attachment.id] = attachment;
      final marker =
          (isImage ? '![' : '[') +
          _escapeLabel(picked.name) +
          '](observant-attachment://' +
          attachment.id +
          ')';
      _insertAtCursor(marker);
      _scheduleSave();
    } catch (error) {
      if (storedPath != null) {
        try {
          await _fileStore.deleteManagedFile(storedPath);
        } catch (_) {}
      }
      if (mounted) _message(error.toString());
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _openResolvedAttachment(
    NoteAttachmentResolution resolution,
  ) async {
    if (!resolution.isResolved) return;
    try {
      final opened = await launchUrl(
        Uri.file(resolution.filePath!),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) {
        await Share.shareXFiles([
          XFile(resolution.filePath!),
        ], text: resolution.attachment!.fileName);
      }
    } catch (_) {
      try {
        await Share.shareXFiles([
          XFile(resolution.filePath!),
        ], text: resolution.attachment!.fileName);
      } catch (error) {
        if (mounted) _message(error.toString());
      }
    }
  }

  Widget _attachmentStatus(
    BuildContext context,
    NoteMarkdownReference reference, {
    required String message,
    required IconData icon,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: colors.onSurfaceVariant),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              reference.label.isEmpty
                  ? message
                  : '${reference.label} · $message',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _attachmentPlaceholder(
    BuildContext context,
    NoteMarkdownReference reference,
  ) {
    final pageId = _pageId;
    if (pageId == null) {
      return _attachmentStatus(
        context,
        reference,
        message: _rtl ? 'المرفق غير متاح' : 'Attachment unavailable',
        icon: Icons.broken_image_outlined,
      );
    }
    final future = _attachmentResolutionFutures.putIfAbsent(
      reference.uri,
      () => _attachmentResolver.resolve(pageId: pageId, uri: reference.uri),
    );

    return FutureBuilder<NoteAttachmentResolution>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _attachmentStatus(
            context,
            reference,
            message: _rtl ? 'جارٍ التحقق من المرفق' : 'Checking attachment',
            icon: Icons.hourglass_empty_rounded,
          );
        }
        final resolution = snapshot.data;
        if (resolution == null || !resolution.isResolved) {
          final message = switch (resolution?.status) {
            NoteAttachmentResolutionStatus.missingMetadata =>
              _rtl ? 'بيانات المرفق غير موجودة' : 'Missing attachment record',
            NoteAttachmentResolutionStatus.ownerMismatch =>
              _rtl
                  ? 'المرفق لا يتبع هذه الملاحظة'
                  : 'Attachment belongs to another note',
            NoteAttachmentResolutionStatus.deleted =>
              _rtl ? 'المرفق محذوف' : 'Attachment was deleted',
            NoteAttachmentResolutionStatus.unsafePath =>
              _rtl ? 'مسار المرفق غير آمن' : 'Unsafe attachment path',
            NoteAttachmentResolutionStatus.missingFile =>
              _rtl ? 'الملف غير موجود' : 'File is missing',
            _ => _rtl ? 'مرجع مرفق غير صالح' : 'Invalid attachment reference',
          };
          return _attachmentStatus(
            context,
            reference,
            message: message,
            icon: Icons.broken_image_outlined,
          );
        }

        final attachment = resolution.attachment!;
        final mimeType =
            NoteFileStore.resolveMimeType(
              mimeType: attachment.mimeType,
              fileName: attachment.fileName,
            ) ??
            '';
        final isRasterImage =
            mimeType.startsWith('image/') && mimeType != 'image/svg+xml';
        if (isRasterImage) {
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320, maxHeight: 280),
            child: Stack(
              alignment: Alignment.topRight,
              children: [
                GestureDetector(
                  onTap: () => _openResolvedAttachment(resolution),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.file(
                      File(resolution.filePath!),
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => _attachmentStatus(
                        context,
                        reference,
                        message: _rtl
                            ? 'تعذر عرض الصورة'
                            : 'Could not display image',
                        icon: Icons.broken_image_outlined,
                      ),
                    ),
                  ),
                ),
                Material(
                  color: Theme.of(context).colorScheme.surface
                      .withValues(alpha: .92),
                  shape: const CircleBorder(),
                  child: _attachmentActions(reference),
                ),
              ],
            ),
          );
        }

        return Material(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => _openResolvedAttachment(resolution),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 320),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.insert_drive_file_outlined,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          attachment.fileName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          [
                            mimeType.isEmpty ? 'File' : mimeType,
                            if (attachment.sizeBytes != null)
                              NoteFileStore.formatBytes(attachment.sizeBytes!),
                            _rtl ? 'اضغط للفتح' : 'Tap to open',
                          ].join(' · '),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  _attachmentActions(reference),
                  const Icon(Icons.open_in_new_rounded, size: 18),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _openMarkdownReference(NoteMarkdownReference reference) async {
    if (reference.type == NoteMarkdownReferenceType.attachment ||
        reference.type == NoteMarkdownReferenceType.tag) {
      return;
    }
    final document = _document.state.document;
    final target = await _linkResolver.resolve(
      reference,
      currentDocument: document,
      currentNoteId: _pageId,
    );
    if (!mounted) return;

    if (target.kind == NoteMarkdownLinkTargetKind.heading ||
        target.kind == NoteMarkdownLinkTargetKind.blockAnchor) {
      int? sourceOffset;
      if (target.kind == NoteMarkdownLinkTargetKind.blockAnchor) {
        for (final item in document.references) {
          if (item.type == NoteMarkdownReferenceType.anchor &&
              item.uri.isEmpty &&
              item.targetId == target.anchorId) {
            sourceOffset = item.range.end;
            break;
          }
        }
      } else {
        final occurrences = <String, int>{};
        void findHeading(List<NoteMarkdownNode> nodes) {
          for (final node in nodes) {
            if (node.type == NoteMarkdownNodeType.heading) {
              final base = NoteMarkdownLinkResolver.headingSlug(
                _markdownPlainText(node),
              );
              final occurrence = occurrences.update(
                base,
                (value) => value + 1,
                ifAbsent: () => 0,
              );
              final slug = occurrence == 0 ? base : '$base-$occurrence';
              if (sourceOffset == null && slug == target.anchorId) {
                sourceOffset = node.range.start;
                return;
              }
            }
            findHeading(node.children);
          }
        }

        findHeading(document.blocks);
      }
      if (sourceOffset != null) {
        _document.updateSelection(
          TextSelection.collapsed(
            offset: sourceOffset!.clamp(0, document.source.length).toInt(),
          ),
        );
        _bodyFocus.requestFocus();
        return;
      }
    }

    final targetType = switch (target.kind) {
      NoteMarkdownLinkTargetKind.external => 'external_link',
      NoteMarkdownLinkTargetKind.note ||
      NoteMarkdownLinkTargetKind.wikiNote => 'obsidian_page',
      NoteMarkdownLinkTargetKind.quranAyah => NoteLinkReferenceCodec.quranAyah,
      NoteMarkdownLinkTargetKind.dhikr => NoteLinkReferenceCodec.dhikr,
      NoteMarkdownLinkTargetKind.scheduleTask =>
        NoteLinkReferenceCodec.scheduleTask,
      NoteMarkdownLinkTargetKind.reserved => 'project',
      NoteMarkdownLinkTargetKind.attachment => 'attachment',
      _ => 'invalid',
    };
    final status = switch (target.status) {
      NoteMarkdownLinkResolutionStatus.resolved => null,
      NoteMarkdownLinkResolutionStatus.ambiguous => 'ambiguous',
      NoteMarkdownLinkResolutionStatus.inert => 'inert',
      NoteMarkdownLinkResolutionStatus.unresolved ||
      NoteMarkdownLinkResolutionStatus.invalid => 'broken',
    };
    final metadata = <String, dynamic>{
      if (status != null) 'status': status,
      if (target.uri != null) 'uri': target.uri.toString(),
      if (target.title != null) 'label': target.title,
      if (target.anchorId != null) 'anchor_id': target.anchorId,
    };
    final link = NoteLink(
      id: 'markdown:${_pageId ?? 'unsaved'}:${reference.range.start}',
      pageId: _pageId ?? '',
      targetType: targetType,
      targetId: target.pageId ?? target.targetId ?? reference.targetId,
      metadata: metadata,
      createdAt: DateTime.now(),
    );
    await NoteLinkNavigation.open(context, link, isArabic: _rtl);
  }

  String _markdownPlainText(NoteMarkdownNode node) {
    if (node.type == NoteMarkdownNodeType.text ||
        node.type == NoteMarkdownNodeType.inlineCode) {
      return node.text;
    }
    return node.children.map(_markdownPlainText).join();
  }

  Widget _bodyView() {
    return ListenableBuilder(
      listenable: _document,
      builder: (context, _) => NoteMarkdownLiveEditor(
        source: _document.state.source,
        document: _document.state.document,
        decorations: _document.state.decorations,
        selection: _document.state.selection,
        composingRange: _document.state.composingRange,
        focusNode: _bodyFocus,
        onUndo: _undoMarkdown,
        onRedo: _redoMarkdown,
        inputFormatters: const [MarkdownAutoIndentFormatter()],
        onChanged: (value) =>
            _applyBodyValue(value, origin: NoteEditOrigin.typing),
        attachmentBuilder: _attachmentPlaceholder,
        documentController: _document,
        onDocumentChanged: _syncBodyFromDocument,
        onOpenReference: _openMarkdownReference,
        openLinkSemanticsLabel: _rtl
            ? 'فتح رابط Markdown'
            : 'Open Markdown link',
      ),
    );
  }

  NoteTransferService get _transferService =>
      NoteTransferService(repository: _repository, fileStore: _fileStore);

  Future<void> _handleEditorMenuAction(String action) async {
    switch (action) {
      case 'find':
        await _findReplace();
        return;
      case 'history':
        await _showRevisions();
        return;
      case 'new-from-template':
        await _createFromTemplate();
        return;
      default:
        await _handleTransferAction(action);
    }
  }

  Future<void> _handleTransferAction(String action) async {
    if (action == 'save-template') {
      await _saveAsTemplate();
      return;
    }
    if (action == 'export-md' || action == 'export-bundle') {
      await _exportCurrentNote(bundle: action == 'export-bundle');
    } else {
      await _importNote(bundle: action == 'import-bundle');
    }
  }

  Future<void> _createFromTemplate() async {
    if (!await _flush() || !mounted) return;

    try {
      final templates = await _repository.getTemplates();
      if (!mounted) return;
      final selected = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.of(sheetContext).size.height * .72,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 12),
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 12),
                  child: Text(
                    _rtl ? 'إنشاء ملاحظة من قالب' : 'New note from template',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                ),
                if (templates.isEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(
                      20,
                      4,
                      20,
                      12,
                    ),
                    child: Text(
                      _rtl
                          ? 'لا توجد قوالب محفوظة بعد. يمكنك اختيار قالب جاهز.'
                          : 'No saved templates yet. Choose a built-in template.',
                    ),
                  ),
                for (final template in templates)
                  ListTile(
                    leading: const Icon(Icons.bookmark_outline_rounded),
                    title: Text(template.name),
                    subtitle: Text(
                      (template.description ?? template.title).trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () =>
                        Navigator.pop(sheetContext, 'saved:${template.id}'),
                  ),
                const Divider(),
                Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(20, 8, 20, 4),
                  child: Text(
                    _rtl ? 'قوالب جاهزة' : 'Built-in templates',
                    style: Theme.of(sheetContext).textTheme.titleSmall,
                  ),
                ),
                for (final preset in NoteTemplatePreset.all)
                  ListTile(
                    leading: const Icon(Icons.auto_awesome_outlined),
                    title: Text(preset.name(_rtl)),
                    subtitle: Text(
                      preset.summary(_rtl) ?? preset.title(_rtl),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () =>
                        Navigator.pop(sheetContext, 'preset:${preset.id}'),
                  ),
              ],
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;

      late final NotePage page;
      if (selected.startsWith('saved:')) {
        page = await _repository.createPageFromTemplate(
          categoryId: widget.category.id,
          templateId: selected.substring('saved:'.length),
        );
      } else if (selected.startsWith('preset:')) {
        final id = selected.substring('preset:'.length);
        final preset = NoteTemplatePreset.all.firstWhere(
          (item) => item.id == id,
        );
        page = await _repository.createPage(
          categoryId: widget.category.id,
          title: preset.title(_rtl),
          summary: preset.summary(_rtl),
          contentMd: preset.buildMarkdown(_rtl),
        );
      } else {
        return;
      }

      if (!mounted) return;
      await Navigator.of(context).pushReplacement<bool, bool>(
        MaterialPageRoute<bool>(
          builder: (_) => NoteMarkdownEditorScreen(
            category: widget.category,
            page: page,
            repository: _repository,
            fileStore: _fileStore,
          ),
        ),
        result: true,
      );
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.templates',
        event: 'create_page_from_template_failed',
        level: 'warning',
        message: 'A new note could not be created from a template.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _saveAsTemplate() async {
    if (!await _flush() || !mounted) {
      _message(
        _rtl
            ? 'احفظ التعديلات الحالية قبل إنشاء القالب.'
            : 'Save the current changes before creating a template.',
      );
      return;
    }
    if (_pageId == null) {
      _message(
        _rtl
            ? 'أضف محتوى أو عنوانًا للملاحظة أولًا.'
            : 'Add a title or note content first.',
      );
      return;
    }

    final nameController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_rtl ? 'حفظ كقالب' : 'Save as template'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: _rtl ? 'اسم القالب' : 'Template name',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_rtl ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_rtl ? 'حفظ القالب' : 'Save template'),
          ),
        ],
      ),
    );
    final name = nameController.text.trim();
    nameController.dispose();
    if (confirmed != true || !mounted) return;
    if (name.isEmpty) {
      _message(_rtl ? 'اسم القالب مطلوب.' : 'A template name is required.');
      return;
    }

    try {
      await _repository.createTemplate(
        name: name,
        title: _title.text.trim(),
        summary: _summary.text.trim().isEmpty ? null : _summary.text.trim(),
        contentMd: _document.state.source,
      );
      if (mounted) {
        _message(_rtl ? 'تم حفظ القالب.' : 'Template saved.');
      }
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.templates',
        event: 'save_template_failed',
        level: 'warning',
        message: 'The current note could not be saved as a template.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _exportCurrentNote({required bool bundle}) async {
    if (!await _flush() || !mounted) return;
    final pageId = _pageId;
    if (pageId == null) {
      _message(
        _rtl
            ? 'احفظ الملاحظة أولًا قبل التصدير.'
            : 'Save the note before exporting.',
      );
      return;
    }
    try {
      final page = await _repository.getPageById(pageId);
      if (page == null) throw StateError('الملاحظة غير موجودة.');
      final file = bundle
          ? await _transferService.exportBundle(
              page: page,
              attachments: await _repository.getAttachments(pageId),
            )
          : await _transferService.exportMarkdown(page);
      if (!mounted) return;
      await Share.shareXFiles(
        [XFile(file.path)],
        text: bundle
            ? (_rtl ? 'حزمة ملاحظة Observant' : 'Observant note bundle')
            : (_rtl ? 'محتوى Markdown للملاحظة' : 'Note Markdown source'),
      );
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _importNote({required bool bundle}) async {
    if (!await _flush() || !mounted) return;
    try {
      final picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: bundle ? ['obsbundle'] : ['md', 'markdown', 'txt'],
        allowMultiple: false,
        withData: true,
      );
      if (picked == null || picked.files.isEmpty || !mounted) return;
      final selected = picked.files.single;
      final bytes =
          selected.bytes ??
          (selected.path == null
              ? null
              : await File(selected.path!).readAsBytes());
      if (bytes == null) {
        throw StateError(
          _rtl
              ? 'تعذرت قراءة الملف المحدد.'
              : 'The selected file could not be read.',
        );
      }

      late final NoteImportResult imported;
      if (bundle) {
        imported = await _transferService.importBundle(
          bytes: bytes,
          categoryId: widget.category.id,
        );
      } else {
        final titleController = TextEditingController(
          text: selected.name.replaceFirst(RegExp(r'\.[^.]+$'), ''),
        );
        final summaryController = TextEditingController();
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              _rtl ? 'استيراد ملاحظة Markdown' : 'Import Markdown note',
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleController,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: _rtl ? 'عنوان الملاحظة' : 'Note title',
                  ),
                ),
                TextField(
                  controller: summaryController,
                  decoration: InputDecoration(
                    labelText: _rtl ? 'الملخص (اختياري)' : 'Summary (optional)',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_rtl ? 'إلغاء' : 'Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(_rtl ? 'استيراد' : 'Import'),
              ),
            ],
          ),
        );
        final title = titleController.text.trim();
        final summary = summaryController.text.trim();
        titleController.dispose();
        summaryController.dispose();
        if (confirmed != true || !mounted) return;
        imported = await _transferService.importMarkdown(
          bytes: bytes,
          categoryId: widget.category.id,
          title: title.isEmpty ? 'Imported note' : title,
          summary: summary.isEmpty ? null : summary,
        );
      }
      if (!mounted) return;
      if (imported.warnings.isNotEmpty) _message(imported.warnings.join('\n'));
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => NoteMarkdownEditorScreen(
            category: widget.category,
            page: imported.page,
            repository: _repository,
            fileStore: _fileStore,
          ),
        ),
      );
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  Future<void> _copyAttachmentUri(String uri) async {
    await Clipboard.setData(ClipboardData(text: uri));
    if (mounted)
      _message(_rtl ? 'تم نسخ رابط المرفق.' : 'Attachment link copied.');
  }

  void _removeAttachmentReference(NoteMarkdownReference reference) {
    final start = reference.range.start
        .clamp(0, _document.state.source.length)
        .toInt();
    final end = reference.range.end
        .clamp(start, _document.state.source.length)
        .toInt();
    if (end <= start) return;
    final updated = _document.state.source.replaceRange(start, end, '');
    _applyBodyValue(
      TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: start),
      ),
      origin: NoteEditOrigin.interactive,
    );
    _message(
      _rtl ? 'أزيل مرجع المرفق؛ ستحتفظ به المراجعات التي ما زالت تستخدمه.' : 'Attachment reference removed; retained revisions keep their files.',
    );
  }

  Widget _attachmentActions(NoteMarkdownReference reference) {
    return PopupMenuButton<String>(
      tooltip: _rtl ? 'خيارات المرفق' : 'Attachment actions',
      icon: const Icon(Icons.more_vert, size: 19),
      onSelected: (action) {
        if (action == 'copy') {
          _copyAttachmentUri(reference.uri);
        } else if (action == 'remove') {
          _removeAttachmentReference(reference);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'copy',
          child: Text(_rtl ? 'نسخ رابط المرفق' : 'Copy attachment link'),
        ),
        PopupMenuItem(
          value: 'remove',
          child: Text(_rtl ? 'إزالة من الملاحظة' : 'Remove from note'),
        ),
      ],
    );
  }

  Future<void> _showRevisions() async {
    final pageId = _pageId;
    if (pageId == null) return;
    if (!await _flush() || !mounted) {
      _message(
        _rtl
            ? 'احفظ التعديلات الحالية قبل فتح سجل المراجعات.'
            : 'Save the current edits before opening revision history.',
      );
      return;
    }
    final revisions = await _repository.getPageRevisions(pageId, limit: 20);
    if (!mounted) return;
    if (revisions.isEmpty) {
      _message(
        _rtl ? 'لا توجد مراجعات محفوظة بعد.' : 'No saved revisions yet.',
      );
      return;
    }

    final selected = await showModalBottomSheet<NoteRevision>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * .65,
          child: Column(
            children: [
              const SizedBox(height: 12),
              Text(
                _rtl ? 'سجل المراجعات' : 'Revision history',
                style: Theme.of(sheetContext).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.separated(
                  itemCount: revisions.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final revision = revisions[index];
                    final date = MaterialLocalizations.of(context)
                        .formatMediumDate(revision.createdAt);
                    final time = MaterialLocalizations.of(context)
                        .formatTimeOfDay(
                          TimeOfDay.fromDateTime(revision.createdAt),
                        );
                    final preview = revision.contentMd
                        .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
                        .replaceAll(RegExp(r'[*_~>#]'), '')
                        .replaceAll(RegExp(r'\s+'), ' ')
                        .trim();
                    return ListTile(
                      leading: CircleAvatar(
                        child: Text(revision.revisionNumber.toString()),
                      ),
                      title: Text(
                        _rtl
                            ? 'مراجعة Markdown رقم ' +
                                  revision.revisionNumber.toString()
                            : 'Markdown revision ' +
                                  revision.revisionNumber.toString(),
                      ),
                      subtitle: Text(
                        date +
                            ' · ' +
                            time +
                            (preview.isEmpty ? '' : '\n' + preview),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.restore_rounded),
                      onTap: () => Navigator.pop(sheetContext, revision),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_rtl ? 'استعادة المراجعة؟' : 'Restore this revision?'),
        content: SizedBox(
          width: 560,
          height: MediaQuery.of(dialogContext).size.height * .55,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _rtl
                    ? 'سيُحفظ المحتوى الحالي كمراجعة قبل الاستعادة. لن تتغير Metadata.'
                    : 'The current body is snapshotted before restore. Metadata remains unchanged.',
              ),
              const SizedBox(height: 12),
              Expanded(
                child: SingleChildScrollView(
                  child: NoteMarkdownView(
                    document: _engine.parse(selected.contentMd),
                    attachmentBuilder: _attachmentPlaceholder,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(_rtl ? 'إلغاء' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_rtl ? 'استعادة' : 'Restore'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || !await _flush()) return;

    try {
      await _repository.restorePageRevision(
        pageId: pageId,
        revisionId: selected.id,
      );
      final restored = await _repository.getPageById(pageId);
      if (!mounted || restored == null) return;
      _contentVersion = restored.contentVersion;
      _savedBody = restored.contentMd;
      final restoredSelection = TextSelection.collapsed(
        offset: restored.contentMd.length,
      );
      _document.reset(
        restored.contentMd,
        selection: restoredSelection,
        markAsSaved: true,
      );
      setState(() {
        _didSave = true;
        _saveError = null;
      });
      _message(_rtl ? 'تمت استعادة المراجعة.' : 'Revision restored.');
    } catch (error) {
      if (mounted) _message(error.toString());
    }
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) {
    final keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope<bool>(
      canPop: !_dirty && !_saving && _saveError == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_close());
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          centerTitle: false,
          leadingWidth: 48,
          leading: IconButton(
            tooltip: _rtl ? 'خروج' : 'Exit',
            onPressed: _close,
            icon: const Icon(Symbols.sensor_door),
          ),
          title: TextField(
            key: const ValueKey<String>('note-markdown-title-field'),
            controller: _title,
            undoController: _titleUndo,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.sentences,
            maxLines: 1,
            textDirection: resolveNoteTextDirection(
              _title.text,
              fallback: Directionality.maybeOf(context) ?? TextDirection.ltr,
            ),
            style: Theme.of(context).textTheme.titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              hintText: _rtl ? 'عنوان الملاحظة' : 'Note title',
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
          ),
          actions: [
            IconButton(
              tooltip: _performanceRecorder.isRecording
                  ? (_rtl
                        ? 'إيقاف وتصدير قياس الأداء'
                        : 'Stop and export performance capture')
                  : (_rtl ? 'بدء قياس الأداء' : 'Start performance capture'),
              onPressed: !_ready || _loading ? null : _togglePerformanceCapture,
              color: _performanceRecorder.isRecording
                  ? Theme.of(context).colorScheme.error
                  : null,
              icon: Icon(
                _performanceRecorder.isRecording
                    ? Icons.stop_circle_outlined
                    : Icons.fiber_manual_record,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: _rtl ? 'خيارات الملاحظة' : 'Note options',
              onSelected: _handleEditorMenuAction,
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'new-from-template',
                  child: Text(
                    _rtl ? 'ملاحظة جديدة من قالب' : 'New note from template',
                  ),
                ),
                PopupMenuItem(
                  value: 'save-template',
                  child: Text(_rtl ? 'حفظ كقالب' : 'Save as template'),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'find',
                  child: Text(_rtl ? 'بحث واستبدال' : 'Find and replace'),
                ),
                if (_pageId != null)
                  PopupMenuItem(
                    value: 'history',
                    child: Text(_rtl ? 'سجل المراجعات' : 'Revision history'),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'export-md',
                  child: Text(_rtl ? 'تصدير Markdown' : 'Export Markdown'),
                ),
                PopupMenuItem(
                  value: 'export-bundle',
                  child: Text(
                    _rtl ? 'تصدير حزمة Observant' : 'Export Observant bundle',
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'import-md',
                  child: Text(_rtl ? 'استيراد Markdown' : 'Import Markdown'),
                ),
                PopupMenuItem(
                  value: 'import-bundle',
                  child: Text(
                    _rtl ? 'استيراد حزمة Observant' : 'Import Observant bundle',
                  ),
                ),
              ],
              icon: const Icon(Symbols.side_navigation),
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 34),
                      const SizedBox(height: 10),
                      Text(_loadError!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () {
                          setState(() {
                            _loading = true;
                            _loadError = null;
                          });
                          _load();
                        },
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              )
            : KeyedSubtree(
                key: _performanceRenderRootKey,
                child: Column(
                  key: const ValueKey<String>('note-markdown-editor-body'),
                  children: [
                    Expanded(child: _bodyView()),
                    if (!_saving && !_dirty && _saveError == null)
                      const SizedBox.shrink(
                        key: ValueKey<String>('note-markdown-autosave-idle'),
                      ),
                    if (keyboardVisible)
                      SafeArea(
                        top: false,
                        child: SizedBox(
                          key: const ValueKey<String>(
                            'note-markdown-formatting-toolbar',
                          ),
                          height: 48,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(children: _toolbar()),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

/// Stateful dialog owns its temporary controllers until the route's reverse
/// transition removes the dialog, avoiding disposal while TextFields are still
/// mounted during the dismissal animation.
class _MarkdownFindReplaceDialog extends StatefulWidget {
  const _MarkdownFindReplaceDialog({required this.isArabic});

  final bool isArabic;

  @override
  State<_MarkdownFindReplaceDialog> createState() =>
      _MarkdownFindReplaceDialogState();
}

class _MarkdownFindReplaceDialogState
    extends State<_MarkdownFindReplaceDialog> {
  late final TextEditingController _findController = TextEditingController();
  late final TextEditingController _replaceController = TextEditingController();

  @override
  void dispose() {
    _findController.dispose();
    _replaceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = widget.isArabic;
    return AlertDialog(
      title: Text(isArabic ? 'بحث واستبدال' : 'Find and replace'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _findController,
            autofocus: true,
            decoration: InputDecoration(labelText: isArabic ? 'بحث' : 'Find'),
          ),
          TextField(
            controller: _replaceController,
            decoration: InputDecoration(
              labelText: isArabic ? 'استبدال بـ' : 'Replace with',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(isArabic ? 'إلغاء' : 'Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, (
            find: _findController.text,
            replace: _replaceController.text,
          )),
          child: Text(isArabic ? 'استبدال الكل' : 'Replace all'),
        ),
      ],
    );
  }
}

/// Continues Markdown list/quote markers and indentation after a newline.
/// Pressing Enter on an empty list item exits the list instead of repeating
/// an endless sequence of empty markers.
class MarkdownAutoIndentFormatter extends TextInputFormatter {
  const MarkdownAutoIndentFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.composing.isValid && !newValue.composing.isCollapsed) {
      return newValue;
    }

    final cursor = newValue.selection.extentOffset;
    if (cursor < 1 ||
        newValue.text.length != oldValue.text.length + 1 ||
        newValue.text.codeUnitAt(cursor - 1) != 10) {
      return newValue;
    }

    final lineStart = cursor <= 1
        ? 0
        : newValue.text.lastIndexOf('\n', cursor - 2) + 1;
    final previousLine = newValue.text.substring(lineStart, cursor - 1);

    // Fenced code blocks do not inherit Markdown list markers. Preserve only
    // literal indentation so code stays aligned while typing.
    final fenceCount = RegExp(
      r'^\s*(\x60{3}|~~~)',
      multiLine: true,
    ).allMatches(newValue.text.substring(0, cursor)).length;
    final insideFence = fenceCount.isOdd;
    final indent = RegExp(r'^\s*').firstMatch(previousLine)?.group(0) ?? '';
    if (insideFence) return _insertPrefix(newValue, cursor, indent);

    final taskOrBullet = RegExp(r'^(\s*)([-*+])\s+(?:\[[ xX]\]\s+)?')
        .firstMatch(previousLine);
    if (taskOrBullet != null) {
      if (previousLine.substring(taskOrBullet.end).trim().isEmpty) {
        final exited = newValue.text.replaceRange(lineStart, cursor - 1, '');
        return TextEditingValue(
          text: exited,
          selection: TextSelection.collapsed(offset: lineStart),
          composing: TextRange.empty,
        );
      }
      final marker = taskOrBullet.group(2)!;
      final isTask = RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s+').hasMatch(previousLine);
      final prefix =
          (taskOrBullet.group(1) ?? '') + marker + ' ' + (isTask ? '[ ] ' : '');
      return _insertPrefix(newValue, cursor, prefix);
    }

    final ordered = RegExp(r'^(\s*)(\d+)\.\s+').firstMatch(previousLine);
    if (ordered != null) {
      if (previousLine.substring(ordered.end).trim().isEmpty) {
        final exited = newValue.text.replaceRange(lineStart, cursor - 1, '');
        return TextEditingValue(
          text: exited,
          selection: TextSelection.collapsed(offset: lineStart),
          composing: TextRange.empty,
        );
      }
      final nextNumber = (int.tryParse(ordered.group(2)!) ?? 0) + 1;
      return _insertPrefix(
        newValue,
        cursor,
        (ordered.group(1) ?? '') + nextNumber.toString() + '. ',
      );
    }

    final quote = RegExp(r'^(\s*)(>\s+)').firstMatch(previousLine);
    if (quote != null) {
      return _insertPrefix(
        newValue,
        cursor,
        (quote.group(1) ?? '') + (quote.group(2) ?? '> '),
      );
    }
    return _insertPrefix(newValue, cursor, indent);
  }

  TextEditingValue _insertPrefix(
    TextEditingValue value,
    int cursor,
    String prefix,
  ) {
    if (prefix.isEmpty) return value;
    final updated = value.text.replaceRange(cursor, cursor, prefix);
    return TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: cursor + prefix.length),
      composing: TextRange.empty,
    );
  }
}
