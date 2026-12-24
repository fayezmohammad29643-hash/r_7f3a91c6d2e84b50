import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/note_attachment_resolver.dart';
import '../data/note_file_store.dart';
import '../data/note_id_generator.dart';
import '../data/note_markdown_autosave_coordinator.dart';
import '../data/note_transfer_service.dart';
import '../data/notes_repository.dart';
import '../editor/host/note_editor_feature_flag.dart';
import '../editor/host/note_editor_host.dart';
import '../editor/host/note_editor_presentation.dart';
import '../editor/host/webview_note_editor_host.dart';
import '../markdown/note_markdown_ast.dart';
import '../markdown/note_markdown_engine.dart';
import '../markdown/note_markdown_renderer.dart';
import '../models/note_attachment.dart';
import '../models/note_category.dart';
import '../models/note_page.dart';
import '../models/note_revision.dart';
import '../services/note_log_service.dart';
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
    this.editorHost,
    this.editorHostFactory,
    this.initialHeading,
    this.initialBlockId,
    this.initialAnchorId,
    this.onEditorReady,
  }) : assert(
         editorHost == null || editorHostFactory == null,
         'Provide either editorHost or editorHostFactory, not both.',
       );

  final NoteCategory category;
  final NotePage? page;
  final NotesRepository? repository;
  final NoteFileStore? fileStore;
  final NoteMarkdownImagePicker? pickImage;
  final NoteMarkdownFilePicker? pickFile;
  final NoteMarkdownImageStore? storeImage;
  final NoteMarkdownPlatformFileStore? storePlatformFile;

  /// Optional host seam used by the staged CodeMirror migration.
  /// Normal routes keep this null and continue using the TextField fallback.
  final NoteEditorHost? editorHost;

  /// Test seam for verifying automatic host selection without a real WebView.
  /// Production routes should leave this unset and use the build-time flag.
  final NoteEditorHost Function()? editorHostFactory;

  /// Optional benchmark hook called after the editor's ready state is laid out.
  /// Normal application routes leave this null and are unaffected.
  final ValueChanged<TextEditingController>? onEditorReady;

  // Legacy navigation hints remain accepted during the staged migration.
  // They are not translated into persistent Block IDs.
  final String? initialHeading;
  final String? initialBlockId;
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
  late final NoteFileStore _fileStore;
  late final NoteAttachmentResolver _attachmentResolver;
  final Map<String, Future<NoteAttachmentResolution>>
  _attachmentResolutionFutures = {};
  late final TextEditingController _body;
  late final TextEditingController _title;
  late final TextEditingController _summary;
  late final String _hostDocumentId =
      widget.page?.id ?? NoteIdGenerator.create('note_draft');
  late final String _hostSessionId = NoteIdGenerator.create('editor_session');
  StreamSubscription<NoteEditorHostEvent>? _hostSubscription;
  late NoteEditorHost? _editorHost;
  Future<void> _hostUpdateQueue = Future<void>.value();
  Future<void> _flushQueue = Future<void>.value();
  Future<void> _presentationUpdateQueue = Future<void>.value();
  int _presentationGeneration = 0;
  NoteEditorPresentation? _lastPresentation;
  int _hostRevision = 0;
  bool _hostHasFocus = false;
  bool _transferMenuHadEditorFocus = false;
  bool _attachmentMenuHadEditorFocus = false;
  bool _hostEventMutation = false;
  bool _hostEverReady = false;
  bool _fallbackTransition = false;
  final _bodyUndo = UndoHistoryController();
  final _titleUndo = UndoHistoryController();
  final _bodyFocus = FocusNode();
  final _bodyScroll = ScrollController();
  final Map<String, NoteAttachment> _pendingAttachments = {};
  late final NoteMarkdownAutosaveCoordinator<_MarkdownEditorSaveSnapshot>
  _autosave;
  bool _suppressEditorChanges = false;
  bool _applyingMarkdownHistory = false;
  bool _restoringRevision = false;
  TextEditingValue _lastBodyValue = TextEditingValue.empty;
  // Bounded transient history belongs only to the TextField fallback.
  // Active CodeMirror sessions keep history in their single EditorState.
  final List<TextEditingValue> _markdownUndoStack = <TextEditingValue>[];
  final List<TextEditingValue> _markdownRedoStack = <TextEditingValue>[];
  static const int _maximumMarkdownHistory = 100;
  String? _pageId;
  int _contentVersion = 1;
  String? _diagnosticSessionId;
  String _savedBody = '';
  String _savedTitle = '';
  String _savedSummary = '';
  bool _ready = false;
  bool _documentDataLoaded = false;
  bool _loading = true;
  bool _preview = false;
  bool _saving = false;
  bool _picking = false;
  bool _closing = false;
  bool _didSave = false;
  bool _needsForegroundHealthCheck = false;
  bool _lifecycleFlushRequested = false;
  String? _loadError;
  String? _saveError;

  bool get _dirty =>
      _body.text != _savedBody ||
      _title.text.trim() != _savedTitle ||
      _summary.text.trim() != _savedSummary ||
      _pendingAttachments.isNotEmpty;

  bool get _rtl =>
      (Directionality.maybeOf(context) ?? TextDirection.ltr) ==
      TextDirection.rtl;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _queueHostPresentation(NoteEditorPresentation.fromContext(context));
  }

  void _queueHostPresentation(NoteEditorPresentation presentation) {
    final host = _editorHost;
    if (host == null ||
        !presentation.isValid ||
        _lastPresentation == presentation) {
      return;
    }
    _lastPresentation = presentation;
    final generation = ++_presentationGeneration;

    _presentationUpdateQueue = _presentationUpdateQueue.then((_) async {
      if (!mounted ||
          !identical(_editorHost, host) ||
          generation != _presentationGeneration) {
        return;
      }
      try {
        await host.updatePresentation(presentation);
      } catch (error, stackTrace) {
        // Appearance/viewport updates must not reset or disable the active
        // document. Keep the last accepted presentation and record a bounded
        // diagnostic without logging note content or bridge payloads.
        NoteLogService.instance.recordCaught(
          scope: 'notes.screens.note_markdown_editor_screen.presentation',
          event: 'editor_presentation_update_failed',
          level: 'warning',
          message: 'The editor presentation could not be updated.',
          error: error,
          stackTrace: stackTrace,
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _diagnosticSessionId = NoteLogService.instance.startSession(
      scope: 'notes.markdown_editor',
      noteReference: widget.page?.id,
    );
    _repository = widget.repository ?? NotesRepository();
    _fileStore = widget.fileStore ?? NoteFileStore();
    _attachmentResolver = NoteAttachmentResolver(
      repository: _repository,
      fileStore: _fileStore,
    );
    _body = TextEditingController();
    _title = TextEditingController();
    _summary = TextEditingController();
    _autosave = NoteMarkdownAutosaveCoordinator<_MarkdownEditorSaveSnapshot>(
      captureSnapshot: _captureSaveSnapshot,
      persistSnapshot: _persistSnapshot,
      shouldRetry: (error) => error is! NoteContentConflictException,
      onError: (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.markdown_editor.autosave',
          event: 'markdown_autosave_failed',
          level: 'error',
          error: error,
          stackTrace: stackTrace,
          sessionId: _diagnosticSessionId,
        );
        if (mounted) setState(() => _saveError = error.toString());
      },
      onStateChanged: (isDirty, isSaving) {
        NoteLogService.instance.log(
          level: 'debug',
          scope: 'notes.markdown_editor.autosave',
          event: 'markdown_autosave_state_changed',
          sessionId: _diagnosticSessionId,
          metadata: {'has_pending_changes': isDirty, 'saving': isSaving},
        );
      },
      onRetryScheduled: (attempt, delay) {
        NoteLogService.instance.log(
          level: 'warning',
          scope: 'notes.markdown_editor.autosave',
          event: 'markdown_autosave_retry_scheduled',
          sessionId: _diagnosticSessionId,
          metadata: {
            'retry_attempt': attempt,
            'retry_delay_ms': delay.inMilliseconds,
          },
        );
      },
    );
    _body.addListener(_bodyChanged);
    _editorHost =
        widget.editorHost ??
        widget.editorHostFactory?.call() ??
        (NoteEditorFeatureFlag.isCodeMirrorEnabled
            ? WebViewNoteEditorHost()
            : null);
    final editorHost = _editorHost;
    if (editorHost != null) {
      _hostSubscription = editorHost.events.listen((event) {
        // Once the screen switches implementations, late messages from the
        // retired Host must never mutate the TextField mirror or trigger saves.
        if (identical(_editorHost, editorHost)) _handleHostEvent(event);
      });
    }
    _title.addListener(_metadataChanged);
    _summary.addListener(_metadataChanged);
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load() async {
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.markdown_editor',
      operation: 'editor_load',
      sessionId: _diagnosticSessionId,
      metadata: {
        'is_ready': _ready,
        'editor_mode': _editorHost == null ? 'textfield' : 'codemirror',
      },
    );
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
      _body.value = TextEditingValue(
        text: _savedBody,
        selection: TextSelection.collapsed(offset: _savedBody.length),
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
            _body.value = _body.value.copyWith(
              selection: TextSelection.collapsed(offset: offset),
            );
            break;
          }
        }
      }
      _lastBodyValue = _body.value;
      _documentDataLoaded = true;
      _markdownUndoStack.clear();
      _markdownRedoStack.clear();
      _title.text = _savedTitle;
      _summary.text = _savedSummary;
      if (!mounted) return;
      final editorHost = _editorHost;
      if (editorHost != null) {
        await editorHost.initialize();
        if (!mounted) return;
        await editorHost.openDocument(
          documentId: _hostDocumentId,
          sessionId: _hostSessionId,
          markdown: _savedBody,
        );
        // editorReady arrives through the host event stream. WebView load
        // completion alone must not unblock editing or autosave.
      } else {
        setState(() {
          _ready = true;
          _loading = false;
        });
        _notifyEditorReady();
        if (requestedAnchor.isNotEmpty) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _bodyFocus.requestFocus();
          });
        }
      }
      span.succeed(
        metadata: {
          'is_ready': _ready,
          'has_page': _pageId != null,
          'text_length': _body.text.length,
        },
      );
    } catch (error, stackTrace) {
      span.fail(
        error,
        stackTrace,
        metadata: {'is_ready': _ready, 'has_page': _pageId != null},
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error.toString();
      });
    }
  }

  Future<void> _retryLoad() async {
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.markdown_editor',
      operation: 'editor_retry_load',
      sessionId: _diagnosticSessionId,
    );
    final editorHost = _editorHost;
    if (editorHost == null || !_documentDataLoaded) {
      await _load();
      span.succeed(metadata: {'delegated_to_initial_load': true});
      return;
    }

    try {
      await editorHost.initialize();
      if (!mounted) return;
      await editorHost.openDocument(
        documentId: _hostDocumentId,
        sessionId: _hostSessionId,
        markdown: _body.text,
      );
      span.succeed(metadata: {'is_ready': editorHost.isReady});
    } catch (error, stackTrace) {
      span.fail(error, stackTrace, metadata: {'is_ready': editorHost.isReady});
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = error.toString();
      });
    }
  }

  void _notifyEditorReady() {
    final callback = widget.onEditorReady;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(_body);
    });
  }

  void _handleHostEvent(NoteEditorHostEvent event) {
    if (!mounted || _fallbackTransition) return;

    // The first Android PlatformView must be mounted before the driver can
    // finish loading the local asset, so its initial event has no document ID.
    if (event.type == NoteEditorHostEventType.surfaceChanged) {
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'notes.markdown_editor.host',
        event: 'editor_surface_changed',
        sessionId: _diagnosticSessionId,
      );
      setState(() {});
      return;
    }
    if (event.documentId != _hostDocumentId ||
        event.sessionId != _hostSessionId) {
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'notes.markdown_editor.host',
        event: 'stale_editor_host_event_ignored',
        sessionId: _diagnosticSessionId,
        metadata: {'revision': event.revision ?? -1},
      );
      return;
    }
    final eventLevel = switch (event.type) {
      NoteEditorHostEventType.error ||
      NoteEditorHostEventType.terminated => 'error',
      NoteEditorHostEventType.recovering => 'warning',
      NoteEditorHostEventType.ready ||
      NoteEditorHostEventType.documentChanged ||
      NoteEditorHostEventType.snapshot => 'info',
      _ => 'debug',
    };
    NoteLogService.instance.log(
      level: eventLevel,
      scope: 'notes.markdown_editor.host',
      event: 'editor_host_${event.type.name}',
      sessionId: _diagnosticSessionId,
      metadata: {
        if (event.revision != null) 'revision': event.revision!,
        'is_ready': _editorHost?.isReady ?? false,
      },
    );

    switch (event.type) {
      case NoteEditorHostEventType.surfaceChanged:
        // Handled above before checking document/session identity.
        break;
      case NoteEditorHostEventType.ready:
        _hostEverReady = true;
        _hostHasFocus = false;
        _hostRevision = event.revision ?? 0;
        setState(() {
          _ready = true;
          _loading = false;
          _loadError = null;
        });
        _notifyEditorReady();
        break;
      case NoteEditorHostEventType.documentChanged:
        final revision = event.revision;
        if (revision == null || revision <= _hostRevision) return;
        if (revision != _hostRevision + 1 || event.changes == null) {
          unawaited(_refreshHostSnapshot());
          return;
        }
        try {
          var updated = _body.text;
          final changes = [...event.changes!]
            ..sort((a, b) => b.from.compareTo(a.from));
          for (final change in changes) {
            if (change.from < 0 ||
                change.to < change.from ||
                change.to > updated.length) {
              throw const FormatException('host_change_out_of_bounds');
            }
            updated = updated.replaceRange(
              change.from,
              change.to,
              change.insert,
            );
          }
          _hostRevision = revision;
          _setHostMirror(updated);
          if (!_restoringRevision) _scheduleSave();
        } catch (error, stackTrace) {
          NoteLogService.instance.recordCaught(
            scope: 'notes.markdown_editor.host',
            event: 'host_change_mirror_apply_failed',
            level: 'error',
            error: error,
            stackTrace: stackTrace,
            sessionId: _diagnosticSessionId,
            metadata: {
              'revision': revision,
              'change_count': event.changes!.length,
            },
          );
          unawaited(_refreshHostSnapshot());
        }
        break;
      case NoteEditorHostEventType.selectionChanged:
        if (event.revision == null || event.revision != _hostRevision) return;
        final anchor = event.payload?['anchor'];
        final head = event.payload?['head'];
        final hasFocus = event.payload?['hasFocus'];
        if (anchor is! int ||
            head is! int ||
            hasFocus is! bool ||
            anchor < 0 ||
            head < 0 ||
            anchor > _body.text.length ||
            head > _body.text.length) {
          return;
        }
        _hostHasFocus = hasFocus;
        _hostEventMutation = true;
        _body.value = _body.value.copyWith(
          selection: TextSelection(baseOffset: anchor, extentOffset: head),
        );
        _hostEventMutation = false;
        _lastBodyValue = _body.value;
        break;
      case NoteEditorHostEventType.snapshot:
        final snapshotDocument = event.payload?['document'];
        final snapshotRevision = event.revision;
        if (snapshotDocument is String &&
            snapshotRevision != null &&
            snapshotRevision >= _hostRevision) {
          _hostRevision = snapshotRevision;
          _setHostMirror(snapshotDocument);
          if (!_restoringRevision) _scheduleSave();
        }
        break;
      case NoteEditorHostEventType.recovering:
        _hostHasFocus = false;
        _hostRevision = event.revision ?? _hostRevision;
        setState(() {
          _ready = false;
          _loading = true;
          _loadError = null;
          _saveError = null;
        });
        break;
      case NoteEditorHostEventType.error:
        if (_editorHost?.isReady != true) {
          setState(() {
            _ready = false;
            _loading = false;
            _loadError = event.errorCode ?? 'editor_host_initialization_failed';
          });
        } else {
          setState(() => _saveError = event.errorCode ?? 'editor_host_error');
        }
        break;
      case NoteEditorHostEventType.terminated:
        _hostHasFocus = false;
        if (!_closing && !_fallbackTransition) {
          setState(() {
            _ready = false;
            _loading = false;
            _loadError ??= 'editor_host_terminated';
            _saveError ??= 'editor_host_terminated';
          });
        }
        break;
    }
  }

  void _setHostMirror(String markdown) {
    final currentSelection = _body.selection;
    final base = currentSelection.isValid
        ? currentSelection.baseOffset.clamp(0, markdown.length).toInt()
        : markdown.length;
    final extent = currentSelection.isValid
        ? currentSelection.extentOffset.clamp(0, markdown.length).toInt()
        : markdown.length;
    _hostEventMutation = true;
    _body.value = TextEditingValue(
      text: markdown,
      selection: TextSelection(baseOffset: base, extentOffset: extent),
    );
    _hostEventMutation = false;
    _lastBodyValue = _body.value;
  }

  Future<bool> _refreshHostSnapshot() async {
    final host = _editorHost;
    if (host == null || !host.isReady) return false;
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.markdown_editor.snapshot',
      operation: 'host_snapshot',
      sessionId: _diagnosticSessionId,
      metadata: {'revision': _hostRevision},
    );
    try {
      final snapshot = await host.requestSnapshot();
      if (!mounted ||
          snapshot.documentId != _hostDocumentId ||
          snapshot.sessionId != _hostSessionId ||
          snapshot.revision < _hostRevision) {
        span.fail(
          StateError('snapshot_identity_or_revision_mismatch'),
          StackTrace.current,
          metadata: {
            'received_revision': snapshot.revision,
            'expected_revision': _hostRevision,
          },
        );
        return false;
      }
      _hostRevision = snapshot.revision;
      _setHostMirror(snapshot.document);
      if (!_restoringRevision) _scheduleSave();
      span.succeed(
        metadata: {
          'revision': snapshot.revision,
          'text_length': snapshot.document.length,
        },
      );
      return true;
    } catch (error, stackTrace) {
      span.fail(error, stackTrace, metadata: {'revision': _hostRevision});
      if (mounted) setState(() => _saveError = error.toString());
      return false;
    }
  }

  void _queueHostReplacement(TextEditingValue value) {
    final host = _editorHost;
    if (host == null || !host.isReady) return;
    final markdown = value.text;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: markdown.length);
    _hostUpdateQueue = _hostUpdateQueue
        .then((_) async {
          if (!mounted || !host.isReady) return;
          // Read the latest acknowledged Host revision inside the serialized
          // queue. The Host enforces this as a compare-and-swap condition so
          // a delayed toolbar action cannot replace newer CodeMirror input.
          await host.replaceDocument(
            expectedDocumentId: _hostDocumentId,
            expectedSessionId: _hostSessionId,
            expectedRevision: _hostRevision,
            markdown: markdown,
            selectionAnchor: selection.baseOffset,
            selectionHead: selection.extentOffset,
          );
        })
        .catchError((Object error, StackTrace stackTrace) async {
          NoteLogService.instance.recordCaught(
            scope: 'notes.markdown_editor.commands',
            event: 'host_document_replacement_failed',
            level: 'error',
            error: error,
            stackTrace: stackTrace,
            sessionId: _diagnosticSessionId,
            metadata: {
              'revision': _hostRevision,
              'text_length': markdown.length,
              'editor_mode': 'codemirror',
            },
          );
          if (error is StateError &&
              error.message == 'stale_editor_revision' &&
              host.isReady) {
            // A newer WebView transaction won the compare-and-swap race.
            // Refresh the accepted mirror; never retry the stale command.
            await _refreshHostSnapshot();
          }
          if (mounted) setState(() => _saveError = error.toString());
        });
  }

  _MarkdownEditorSaveSnapshot _captureSaveSnapshot() =>
      _MarkdownEditorSaveSnapshot(
        contentMd: _body.text,
        title: _title.text.trim(),
        summary: _summary.text.trim(),
        attachments: List<NoteAttachment>.unmodifiable(
          _pendingAttachments.values,
        ),
      );

  void _bodyChanged() {
    final currentValue = _body.value;
    if (_hostEventMutation) {
      // Mirror updates are acknowledgements from CodeMirror or temporary
      // rollback while a Host replacement is in flight. They must never start
      // an autosave against a source the Host has not accepted.
      _lastBodyValue = currentValue;
      return;
    }
    final previousValue = _lastBodyValue;
    final textChanged = currentValue.text != previousValue.text;
    if (_editorHost == null &&
        !_hostEventMutation &&
        !_applyingMarkdownHistory &&
        textChanged) {
      _markdownUndoStack.add(previousValue);
      if (_markdownUndoStack.length > _maximumMarkdownHistory) {
        _markdownUndoStack.removeAt(0);
      }
      _markdownRedoStack.clear();
    }

    if (!_ready || !mounted || _suppressEditorChanges || _restoringRevision) {
      _lastBodyValue = currentValue;
      return;
    }

    final selectionChanged = currentValue.selection != previousValue.selection;
    if (textChanged || selectionChanged) {
      NoteLogService.instance.log(
        level: 'debug',
        scope: 'notes.markdown_editor.input',
        event: textChanged
            ? 'markdown_source_changed'
            : 'markdown_selection_changed',
        sessionId: _diagnosticSessionId,
        metadata: {
          'text_length': currentValue.text.length,
          'selection_base': currentValue.selection.baseOffset,
          'selection_extent': currentValue.selection.extentOffset,
          'is_composing':
              currentValue.composing.isValid &&
              !currentValue.composing.isCollapsed,
          'editor_mode': _editorHost == null ? 'textfield' : 'codemirror',
        },
      );
    }

    if (textChanged && _editorHost != null && _editorHost!.isReady) {
      // External controller edits are commands against CodeMirror, not edits
      // to a competing Dart buffer. Restore the last acknowledged mirror
      // until the Host transaction returns through documentChanged.
      _queueHostReplacement(currentValue);
      _hostEventMutation = true;
      _body.value = previousValue;
      _hostEventMutation = false;
      _lastBodyValue = previousValue;
      setState(() => _saveError = null);
      return;
    }

    _lastBodyValue = currentValue;
    setState(() => _saveError = null);
    _scheduleSave();
  }

  void _metadataChanged() {
    if (!_ready || !mounted || _suppressEditorChanges) return;
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'notes.markdown_editor.metadata',
      event: 'note_metadata_changed',
      sessionId: _diagnosticSessionId,
      metadata: {
        'title_char_count': _title.text.trim().length,
        'summary_char_count': _summary.text.trim().length,
      },
    );
    setState(() => _saveError = null);
    _scheduleSave();
  }

  /// Only the TextField fallback owns Flutter-originated body persistence.
  /// In Host mode, the accepted CodeMirror transaction schedules the save after
  /// its document-change acknowledgement; saving the previous mirror here can
  /// incorrectly prune a just-inserted attachment while a Host replacement is
  /// still in flight.
  void _scheduleFlutterBodySave() {
    if (_editorHost != null) return;
    _scheduleSave();
  }

  void _scheduleSave() {
    if (!_dirty) return;
    NoteLogService.instance.log(
      level: 'debug',
      scope: 'notes.markdown_editor.autosave',
      event: 'markdown_save_scheduled',
      sessionId: _diagnosticSessionId,
      metadata: {
        'has_pending_changes': true,
        'text_length': _body.text.length,
        'attachment_count': _pendingAttachments.length,
        'editor_mode': _editorHost == null ? 'textfield' : 'codemirror',
      },
    );
    _autosave.markDirty();
  }

  Future<void> _persistSnapshot(_MarkdownEditorSaveSnapshot snapshot) async {
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.markdown_editor.save',
      operation: 'markdown_snapshot_persist',
      sessionId: _diagnosticSessionId,
      metadata: {
        'text_length': snapshot.contentMd.length,
        'title_char_count': snapshot.title.length,
        'summary_char_count': snapshot.summary.length,
        'attachment_count': snapshot.attachments.length,
      },
    );
    final body = snapshot.contentMd;
    final title = snapshot.title;
    final summaryText = snapshot.summary;
    final summary = summaryText.isEmpty ? null : summaryText;
    if (_pageId == null &&
        body.trim().isEmpty &&
        title.isEmpty &&
        summaryText.isEmpty &&
        snapshot.attachments.isEmpty) {
      span.succeed(metadata: {'outcome': 'empty_draft'});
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
      final liveBody = _body.text;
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
      span.succeed(
        metadata: {
          'has_page': _pageId != null,
          'content_version': _contentVersion,
        },
      );
    } catch (error, stackTrace) {
      span.fail(
        error,
        stackTrace,
        metadata: {
          'has_page': _pageId != null,
          'content_version': _contentVersion,
        },
      );
      if (mounted) setState(() => _saveError = error.toString());
      rethrow;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<bool> _flush({bool blurBeforeSnapshot = false}) {
    // Lifecycle transitions and an explicit route close can arrive together.
    // Serialize their snapshots so an older request cannot race a newer one.
    final operation = _flushQueue.then(
      (_) => _flushOnce(blurBeforeSnapshot: blurBeforeSnapshot),
    );
    _flushQueue = operation.then<void>((_) {}).catchError((Object _) {});
    return operation;
  }

  Future<bool> _flushOnce({required bool blurBeforeSnapshot}) async {
    final host = _editorHost;
    final span = NoteLogService.instance.beginSpan(
      scope: 'notes.markdown_editor.save',
      operation: 'editor_exit_flush',
      sessionId: _diagnosticSessionId,
      metadata: {'dirty': _dirty, 'is_ready': host?.isReady ?? _ready},
    );
    try {
      await _hostUpdateQueue;
      if (host != null) {
        // An unavailable Host is not proof that its last JavaScript
        // transaction reached the accepted Dart mirror. Persist the last
        // accepted mirror best-effort, but never report a completed final flush.
        if (!host.isReady) {
          throw StateError('editor_host_not_ready_for_final_snapshot');
        }
        if (blurBeforeSnapshot) {
          await host.executeCommand(NoteEditorCommand.blur);
        }
        if (!await _refreshHostSnapshot()) {
          await _autosave.flush();
          span.fail(
            StateError('editor_final_snapshot_unavailable'),
            StackTrace.current,
            metadata: {'dirty': _dirty, 'is_ready': host.isReady},
          );
          return false;
        }
      }
      await _autosave.flush();
      final saved = !_dirty;
      if (saved && _saveError != null && mounted) {
        // A successful final snapshot and durable autosave recover a prior
        // transient Host/IME flush error. Keep PopScope's route state aligned
        // with the now-confirmed persisted source.
        setState(() => _saveError = null);
      }
      span.succeed(
        metadata: {
          'dirty': _dirty,
          'save_state': saved ? 'saved' : 'still_dirty',
        },
      );
      if (!saved) {
        NoteLogService.instance.log(
          level: 'warning',
          scope: 'notes.markdown_editor.save',
          event: 'editor_flush_completed_with_dirty_state',
          sessionId: _diagnosticSessionId,
          metadata: {'dirty': _dirty, 'text_length': _body.text.length},
        );
      }
      return saved;
    } catch (error, stackTrace) {
      // Keep the last host-acknowledged mirror durable even when the final
      // WebView snapshot cannot be obtained. This does not authorize route pop.
      try {
        await _autosave.flush();
      } catch (persistError, persistStackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.markdown_editor.save',
          event: 'accepted_mirror_flush_failed',
          level: 'error',
          message: 'The last accepted Markdown mirror could not be persisted.',
          error: persistError,
          stackTrace: persistStackTrace,
        );
      }
      span.fail(error, stackTrace, metadata: {'dirty': _dirty});
      return false;
    }
  }

  Future<void> _switchToTextFieldFallback() async {
    final host = _editorHost;
    if (host == null || _fallbackTransition || _closing) return;
    final restoreFocusOnCancel = _editorHasFocus;

    var snapshotConfirmed = false;
    try {
      // Drain host-originated screen commands and presentation updates before
      // asking for a final snapshot or retiring the WebView.
      await _hostUpdateQueue;
      await _presentationUpdateQueue;
      if (!mounted || !identical(_editorHost, host)) return;

      if (host.isReady) {
        snapshotConfirmed = await _refreshHostSnapshot();
        // A live host that cannot provide a final snapshot must not be
        // discarded silently. The user can retry or explicitly close later.
        if (!snapshotConfirmed && host.isReady) {
          if (mounted) {
            setState(() {
              _saveError ??= 'editor_snapshot_unavailable_before_fallback';
            });
          }
          return;
        }
      }

      // If the renderer stopped after becoming ready, Flutter's controller
      // contains only the last accepted mirror. Ask before abandoning any
      // potentially unacknowledged edits still inside the WebView.
      if (!snapshotConfirmed && _hostEverReady) {
        final confirmed = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            title: Text(
              _rtl ? 'الرجوع إلى محرر النص؟' : 'Switch to TextField?',
            ),
            content: Text(
              _rtl
                  ? 'تعذر الحصول على لقطة نهائية من WebView. سيحتفظ محرر النص بآخر نسخة قبلتها مرآة Flutter وحُفظت أو ستبقى ظاهرة كغير محفوظة. قد لا تتضمن هذه النسخة تعديلات لم يؤكدها الجسر بعد.'
                  : 'The WebView could not provide a final snapshot. TextField will resume from the latest Markdown accepted by Flutter and will preserve it as unsaved if persistence fails. Changes that the bridge had not acknowledged may be missing.',
            ),
            actions: [
              TextButton(
                key: const ValueKey<String>('note-editor-fallback-cancel'),
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(_rtl ? 'إبقاء المحرر' : 'Keep editor'),
              ),
              FilledButton(
                key: const ValueKey<String>('note-editor-fallback-confirm'),
                onPressed: () => Navigator.pop(dialogContext, true),
                child: Text(
                  _rtl
                      ? 'المتابعة بآخر نسخة مقبولة'
                      : 'Continue with accepted copy',
                ),
              ),
            ],
          ),
        );
        if (confirmed != true) {
          if (restoreFocusOnCancel &&
              mounted &&
              identical(_editorHost, host) &&
              host.isReady) {
            await _focusEditor();
          }
          return;
        }
      }

      if (!mounted || !identical(_editorHost, host)) return;
      setState(() => _fallbackTransition = true);

      // Flush the accepted Flutter mirror before detaching the editor. A save
      // failure does not block fallback: the same controller remains mounted
      // as the TextField source and the screen continues to protect dirty data.
      try {
        await _autosave.flush();
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.screens.note_markdown_editor_screen.fallback',
          event: 'fallback_mirror_flush_failed',
          level: 'warning',
          message: 'The accepted Markdown mirror could not be flushed before fallback.',
          error: error,
          stackTrace: stackTrace,
        );
        if (mounted) setState(() => _saveError = error.toString());
      }

      if (!mounted) return;
      final usedAcceptedMirrorOnly = _hostEverReady && !snapshotConfirmed;

      // Detach the WebView/PlatformView first. Complete the transition from
      // a post-frame callback rather than awaiting endOfFrame: the frame is
      // already scheduled by setState, and the callback runs only after Flutter
      // has removed the Host surface from the widget tree.
      setState(() {
        _editorHost = null;
        _hostHasFocus = false;
        _hostRevision = 0;
        _ready = false;
        _loading = true;
        _loadError = null;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // The Host is now detached. Cancel its stream, close the document and
        // dispose the native view asynchronously; none of those platform
        // acknowledgements may block the single TextField fallback.
        unawaited(_retireDetachedEditorHost(host));
        if (!mounted) return;

        setState(() {
          _ready = true;
          _loading = false;
          _fallbackTransition = false;
        });

        // The initial load may have failed before CodeMirror ever reached Ready.
        // In that case the callback belongs to the now-active TextField.
        if (!_hostEverReady) _notifyEditorReady();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _editorHost == null) _bodyFocus.requestFocus();
        });
        _message(
          usedAcceptedMirrorOnly
              ? (_rtl
                    ? 'تم الرجوع إلى محرر النص باستخدام آخر نسخة قبلتها Flutter. راجع حالة الحفظ قبل الإغلاق.'
                    : 'Switched to TextField using Flutter’s latest accepted Markdown. Check the save status before closing.')
              : (_rtl
                    ? 'تم الرجوع إلى محرر النص مع الاحتفاظ بمحتوى الملاحظة.'
                    : 'Switched to TextField and retained the note content.'),
        );
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.fallback',
        event: 'editor_host_fallback_failed',
        level: 'warning',
        message: 'The CodeMirror host could not be safely retired for TextField fallback.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _fallbackTransition = false;
          _loadError = 'editor_host_fallback_shutdown_failed';
          _saveError = error.toString();
        });
      }
    }
  }

  Future<void> _retireDetachedEditorHost(NoteEditorHost host) async {
    final subscription = _hostSubscription;
    _hostSubscription = null;
    try {
      await subscription?.cancel();
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.fallback',
        event: 'detached_editor_host_subscription_cancel_failed',
        level: 'warning',
        message:
            'A detached CodeMirror host stream could not be cancelled cleanly.',
        error: error,
        stackTrace: stackTrace,
      );
    }

    try {
      await host.closeDocument();
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.fallback',
        event: 'detached_editor_host_close_failed',
        level: 'warning',
        message: 'A detached CodeMirror document session could not be closed cleanly.',
        error: error,
        stackTrace: stackTrace,
      );
    }

    try {
      await host.dispose();
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.fallback',
        event: 'detached_editor_host_dispose_failed',
        level: 'warning',
        message: 'A detached CodeMirror host failed its final native disposal.',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    // The AppBar back action does not pass through PopScope's keyboard-first
    // system-back path. Blur CodeMirror first so Android/WebView can finish
    // any active IME composition before the final authoritative snapshot.
    await _dismissKeyboard();
    final saved = await _flush();
    _closing = false;
    if (!mounted) return;

    if (saved) {
      // Let PopScope rebuild after a recovered flush error is cleared before
      // asking Navigator to remove this route.
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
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
    if (state == AppLifecycleState.resumed) {
      final shouldCheckHost = _needsForegroundHealthCheck;
      _needsForegroundHealthCheck = false;
      _lifecycleFlushRequested = false;
      final host = _editorHost;
      if (shouldCheckHost && host != null) {
        unawaited(host.handleAppResume());
      }
      return;
    }

    // Android emits inactive for transient focus/IME changes too. Do not
    // snapshot while the user is still editing; hidden/paused indicates an
    // actual background transition. Blur first so Android can settle its IME.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _needsForegroundHealthCheck = true;
    }
    if ((state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) &&
        !_lifecycleFlushRequested &&
        !_closing) {
      _lifecycleFlushRequested = true;
      unawaited(
        _flush(blurBeforeSnapshot: true).then((saved) {
          if (!saved && mounted) {
            setState(() => _saveError ??= 'lifecycle_flush_failed');
          }
        }),
      );
    }
  }

  Future<void> _disposeEditorHost() async {
    final host = _editorHost;
    if (host == null) return;
    try {
      await _hostUpdateQueue;
    } catch (_) {}
    final subscription = _hostSubscription;
    _hostSubscription = null;
    try {
      await subscription?.cancel();
    } catch (_) {}
    try {
      await host.closeDocument();
    } catch (_) {}
    await host.dispose();
  }

  bool get _editorHasFocus =>
      _editorHost != null ? _hostHasFocus : _bodyFocus.hasFocus;

  Future<void> _focusEditor() async {
    final host = _editorHost;
    if (host == null) {
      if (mounted) _bodyFocus.requestFocus();
      return;
    }

    // Focus restoration shares the same FIFO as document replacements and
    // history commands. It therefore cannot overtake the toolbar transaction
    // whose selection it is meant to preserve.
    final operation = _hostUpdateQueue.then((_) async {
      if (!mounted || !identical(_editorHost, host) || !host.isReady) return;
      await host.executeCommand(NoteEditorCommand.focus);
    });
    _hostUpdateQueue = operation.catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.focus',
        event: 'editor_focus_restore_failed',
        level: 'warning',
        message: 'CodeMirror focus could not be restored after a Flutter interaction.',
        error: error,
        stackTrace: stackTrace,
      );
    });
    await _hostUpdateQueue;
  }

  Future<void> _dismissKeyboard() async {
    final host = _editorHost;
    if (host != null && host.isReady) {
      try {
        await _hostUpdateQueue;
        if (mounted && identical(_editorHost, host) && host.isReady) {
          await host.executeCommand(NoteEditorCommand.blur);
        }
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.screens.note_markdown_editor_screen.focus',
          event: 'editor_keyboard_blur_failed',
          level: 'warning',
          message: 'CodeMirror could not release input focus for the system back action.',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    FocusManager.instance.primaryFocus?.unfocus();
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    } catch (_) {
      // The platform may already have hidden the IME before routing back.
    }
  }

  Future<T> _withEditorFocusRestoration<T>(
    Future<T> Function() operation,
  ) async {
    final restoreFocus = _editorHasFocus;
    final host = _editorHost;
    try {
      return await operation();
    } finally {
      final sameEditorSurface = host == null
          ? _editorHost == null
          : identical(_editorHost, host) && host.isReady;
      if (restoreFocus && mounted && sameEditorSurface) {
        await _focusEditor();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final diagnosticSession = _diagnosticSessionId;
    if (diagnosticSession != null) {
      NoteLogService.instance.endSession(
        diagnosticSession,
        result: _saveError != null || _dirty
            ? 'retained_for_retry'
            : (_didSave ? 'saved' : 'closed'),
        scope: 'notes.markdown_editor',
      );
      _diagnosticSessionId = null;
    }
    unawaited(_disposeEditorHost());
    _autosave.dispose();
    _body
      ..removeListener(_bodyChanged)
      ..dispose();
    _title
      ..removeListener(_metadataChanged)
      ..dispose();
    _summary
      ..removeListener(_metadataChanged)
      ..dispose();
    _bodyUndo.dispose();
    _titleUndo.dispose();
    _bodyFocus.dispose();
    _bodyScroll.dispose();
    super.dispose();
  }

  void _undoMarkdown() {
    final host = _editorHost;
    if (host != null) {
      if (host.isReady) {
        unawaited(_executeHostHistoryCommand(host, NoteEditorCommand.undo));
      }
      return;
    }
    if (_markdownUndoStack.isEmpty) return;
    _markdownRedoStack.add(_body.value);
    final previous = _markdownUndoStack.removeLast();
    _applyMarkdownHistory(previous);
  }

  void _redoMarkdown() {
    final host = _editorHost;
    if (host != null) {
      if (host.isReady) {
        unawaited(_executeHostHistoryCommand(host, NoteEditorCommand.redo));
      }
      return;
    }
    if (_markdownRedoStack.isEmpty) return;
    _markdownUndoStack.add(_body.value);
    final next = _markdownRedoStack.removeLast();
    _applyMarkdownHistory(next);
  }

  Future<void> _executeHostHistoryCommand(
    NoteEditorHost host,
    NoteEditorCommand command,
  ) async {
    // Keep History commands in the same FIFO as Flutter-originated
    // replacements so a rapid toolbar Undo/Redo cannot overtake an edit.
    final operation = _hostUpdateQueue.then((_) async {
      if (!mounted || !identical(_editorHost, host)) return;
      if (!host.isReady) throw StateError('editor_not_ready');
      await host.executeCommand(command);
      if (command == NoteEditorCommand.undo ||
          command == NoteEditorCommand.redo) {
        await host.executeCommand(NoteEditorCommand.focus);
      }
    });
    _hostUpdateQueue = operation.catchError((
      Object error,
      StackTrace stackTrace,
    ) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.history',
        event: 'editor_history_command_failed',
        level: 'warning',
        message: 'A CodeMirror history command could not be completed.',
        error: error,
        stackTrace: stackTrace,
        sessionId: _diagnosticSessionId,
        metadata: {'component': 'history', 'editor_mode': 'codemirror'},
      );
      if (mounted && identical(_editorHost, host)) {
        setState(() => _saveError = error.toString());
      }
    });
    await _hostUpdateQueue;
  }

  Future<void> _replaceHostDocument({
    required NoteEditorHost host,
    required String markdown,
    required TextSelection selection,
  }) async {
    await _hostUpdateQueue;
    if (!mounted || !identical(_editorHost, host) || !host.isReady) {
      throw StateError('editor_host_unavailable');
    }
    final safeSelection =
        selection.isValid &&
            selection.baseOffset <= markdown.length &&
            selection.extentOffset <= markdown.length
        ? selection
        : TextSelection.collapsed(offset: markdown.length);
    await host.replaceDocument(
      expectedDocumentId: _hostDocumentId,
      expectedSessionId: _hostSessionId,
      expectedRevision: _hostRevision,
      markdown: markdown,
      selectionAnchor: safeSelection.baseOffset,
      selectionHead: safeSelection.extentOffset,
    );
  }

  void _applyBodyEdit(TextEditingValue value) {
    final host = _editorHost;
    if (host != null) {
      // The Host owns the live document and is the authoritative readiness
      // signal. Do not drop a toolbar edit just because the screen's ready
      // event has not yet been rendered into Flutter state.
      if (!host.isReady) {
        setState(() => _saveError = 'editor_not_ready');
        return;
      }
      // The Dart controller remains the last acknowledged mirror until the
      // Host emits documentChanged for the accepted CodeMirror transaction.
      _queueHostReplacement(value);
      return;
    }
    _body.value = value;
  }

  void _applyMarkdownHistory(TextEditingValue value) {
    final textLength = value.text.length;
    final selection = value.selection.isValid
        ? TextSelection(
            baseOffset: value.selection.baseOffset.clamp(0, textLength).toInt(),
            extentOffset: value.selection.extentOffset
                .clamp(0, textLength)
                .toInt(),
          )
        : TextSelection.collapsed(offset: textLength);

    _applyingMarkdownHistory = true;
    _body.value = value.copyWith(
      selection: selection,
      composing: TextRange.empty,
    );
    _applyingMarkdownHistory = false;
    _lastBodyValue = _body.value;
  }

  void _runToolbarCommand(
    NoteEditorToolbarCommand command,
    VoidCallback fallback,
  ) {
    final host = _editorHost;
    if (host == null) {
      fallback();
      return;
    }
    if (!host.isReady) {
      if (mounted) setState(() => _saveError = 'editor_not_ready');
      return;
    }
    final expectedRevision = _hostRevision;
    unawaited(() async {
      try {
        await host.executeToolbarCommand(
          command: command,
          expectedRevision: expectedRevision,
        );
        if (mounted && identical(_editorHost, host)) {
          await _focusEditor();
        }
      } catch (error, stackTrace) {
        NoteLogService.instance.recordCaught(
          scope: 'notes.markdown_editor.commands',
          event: 'semantic_toolbar_command_failed',
          level: 'warning',
          error: error,
          stackTrace: stackTrace,
          sessionId: _diagnosticSessionId,
          metadata: {
            'command': command.name,
            'expected_revision': expectedRevision,
            'current_revision': _hostRevision,
          },
        );
        if (mounted && identical(_editorHost, host)) {
          setState(() => _saveError = error.toString());
          if (error is StateError &&
              error.message == 'stale_editor_revision' &&
              host.isReady) {
            await _refreshHostSnapshot();
          }
        }
      }
    }());
  }

  void _wrapSelection(String prefix, String suffix, {String placeholder = ''}) {
    final value = _body.value;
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
    _applyBodyEdit(
      TextEditingValue(
        text: next,
        selection: selected.isEmpty
            ? TextSelection(
                baseOffset: start + prefix.length,
                extentOffset: start + prefix.length + placeholder.length,
              )
            : TextSelection.collapsed(offset: start + insertion.length),
      ),
    );
    unawaited(_focusEditor());
  }

  void _prefixLine(String prefix) {
    final text = _body.text;
    final selection = _body.selection.isValid
        ? _body.selection
        : TextSelection.collapsed(offset: text.length);
    final cursor = selection.extentOffset.clamp(0, text.length).toInt();
    final lineStart = cursor == 0 ? 0 : text.lastIndexOf('\n', cursor - 1) + 1;
    _applyBodyEdit(
      TextEditingValue(
        text: text.replaceRange(lineStart, lineStart, prefix),
        selection: TextSelection.collapsed(offset: cursor + prefix.length),
      ),
    );
    unawaited(_focusEditor());
  }

  void _insertAtCursor(String value) {
    final text = _body.text;
    final selection = _body.selection.isValid
        ? _body.selection
        : TextSelection.collapsed(offset: text.length);
    final start = selection.start.clamp(0, text.length).toInt();
    final end = selection.end.clamp(start, text.length).toInt();
    _applyBodyEdit(
      TextEditingValue(
        text: text.replaceRange(start, end, value),
        selection: TextSelection.collapsed(offset: start + value.length),
      ),
    );
    unawaited(_focusEditor());
  }

  void _insertLink() {
    final text = _body.text;
    final selection = _body.selection.isValid
        ? _body.selection
        : TextSelection.collapsed(offset: text.length);
    final start = selection.start.clamp(0, text.length).toInt();
    final end = selection.end.clamp(start, text.length).toInt();
    final label = text.substring(start, end).isEmpty
        ? 'Link text'
        : text.substring(start, end);
    const destination = 'https://example.com';
    final prefix = '[' + label + '](';
    final whole = prefix + destination + ')';
    _applyBodyEdit(
      TextEditingValue(
        text: text.replaceRange(start, end, whole),
        selection: TextSelection(
          baseOffset: start + prefix.length,
          extentOffset: start + prefix.length + destination.length,
        ),
      ),
    );
    unawaited(_focusEditor());
  }

  void _insertBlock(String markdown) {
    final text = _body.text;
    final offset = _body.selection.isValid
        ? _body.selection.start.clamp(0, text.length).toInt()
        : text.length;
    final spacing = offset > 0 && text[offset - 1] != '\n' ? '\n\n' : '';
    _insertAtCursor(spacing + markdown + '\n\n');
  }

  Future<void> _findReplace() =>
      _withEditorFocusRestoration(_showFindReplaceDialog);

  Future<void> _showFindReplaceDialog() async {
    final result = await showDialog<({String find, String replace})>(
      context: context,
      builder: (_) => _MarkdownFindReplaceDialog(isArabic: _rtl),
    );
    if (result == null || result.find.isEmpty) return;

    final updated = _body.text.replaceAll(result.find, result.replace);
    _applyBodyEdit(
      TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: updated.length),
      ),
    );
  }

  List<Widget> _toolbar() => [
    _tool(Icons.undo_rounded, 'Undo', _undoMarkdown),
    _tool(Icons.redo_rounded, 'Redo', _redoMarkdown),
    _tool(
      Icons.format_bold_rounded,
      'Bold',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.bold,
        () => _wrapSelection('**', '**', placeholder: 'bold text'),
      ),
    ),
    _tool(
      Icons.format_italic_rounded,
      'Italic',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.italic,
        () => _wrapSelection('*', '*', placeholder: 'italic text'),
      ),
    ),
    _tool(
      Icons.format_strikethrough_rounded,
      'Strikethrough',
      () => _wrapSelection('~~', '~~', placeholder: 'strikethrough'),
    ),
    _tool(
      Icons.title_rounded,
      'Heading',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.heading,
        () => _prefixLine('## '),
      ),
    ),
    _tool(
      Icons.format_list_bulleted_rounded,
      'Bullet list',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.bulletList,
        () => _prefixLine('- '),
      ),
    ),
    _tool(
      Icons.format_list_numbered_rounded,
      'Numbered list',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.numberedList,
        () => _prefixLine('1. '),
      ),
    ),
    _tool(
      Icons.check_box_outlined,
      'Checklist',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.checklist,
        () => _prefixLine('- [ ] '),
      ),
    ),
    _tool(
      Icons.format_quote_rounded,
      'Quote',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.quote,
        () => _prefixLine('> '),
      ),
    ),
    _tool(
      Icons.code_rounded,
      'Code block',
      () => _runToolbarCommand(
        NoteEditorToolbarCommand.code,
        () => _wrapSelection('~~~\\n', '\\n~~~', placeholder: 'code'),
      ),
    ),
    _tool(
      Icons.link_rounded,
      'Link',
      () => _runToolbarCommand(NoteEditorToolbarCommand.link, _insertLink),
    ),
    _tool(
      Icons.table_chart_outlined,
      'Table',
      () => _insertBlock('| Column | Column |\\n| --- | --- |\\n| Value | Value |'),
    ),
    _tool(
      Icons.info_outline_rounded,
      'Callout',
      () => _insertBlock('> [!NOTE]\\n> Important information.'),
    ),
    _tool(
      Icons.functions_rounded,
      'Math',
      () => _wrapSelection(
        r'$$' + '\n',
        '\n' + r'$$',
        placeholder: 'x^2 + y^2',
      ),
    ),
    _tool(
      Icons.account_tree_outlined,
      'Mermaid',
      () => _insertBlock('~~~mermaid\\nflowchart TD\\n  A --> B\\n~~~'),
    ),
    _tool(Icons.image_outlined, 'Insert image', _pickImage),
    _tool(Icons.attach_file_rounded, 'Attach file', _pickFile),
  ];

  Widget _tool(IconData icon, String name, VoidCallback action) => IconButton(
    visualDensity: VisualDensity.compact,
    tooltip: name,
    onPressed:
        _preview || _saving || _picking || (_editorHost != null && !_ready)
        ? null
        : action,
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
      contentMd: _body.text,
    );
    _pageId = page.id;
    _contentVersion = page.contentVersion;
    _savedBody = page.contentMd;
    _savedTitle = page.title;
    _savedSummary = page.summary ?? '';
    _didSave = true;
    if (mounted) setState(() {});
    return page.id;
  }

  Future<void> _pickImage() => _withEditorFocusRestoration(_pickImageImpl);

  Future<void> _pickImageImpl() async {
    if (_picking || _preview || _saving) return;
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
      _scheduleFlutterBodySave();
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

  Future<void> _pickFile() => _withEditorFocusRestoration(_pickFileImpl);

  Future<void> _pickFileImpl() async {
    if (_picking || _preview || _saving) return;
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
      _scheduleFlutterBodySave();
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

  Widget _previewView() {
    final document = _engine.parse(_body.text);
    return SingleChildScrollView(
      key: const ValueKey<String>('note-markdown-preview'),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      child: NoteMarkdownView(
        document: document,
        attachmentBuilder: _attachmentPlaceholder,
      ),
    );
  }

  Widget _hostSurfaceView(NoteEditorHost editorHost) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      // Keep the screen-level metrics: Scaffold removes bottom viewInsets
      // from its body subtree after using them to resize the body itself.
      final screenMetrics = MediaQuery.of(this.context);
      final width = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : media.size.width;
      final height = constraints.maxHeight.isFinite
          ? constraints.maxHeight
          : media.size.height;
      _queueHostPresentation(
        NoteEditorPresentation.fromContext(
          context,
          viewportWidth: width,
          viewportHeight: height,
          mediaQueryData: screenMetrics,
        ),
      );

      return Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: SizedBox.expand(
              child: Semantics(
                label: _rtl ? 'محرر Markdown' : 'Markdown editor',
                child: editorHost.buildSurface(),
              ),
            ),
          ),
          if (!_ready)
            Positioned.fill(
              child: AbsorbPointer(
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surface
                      .withValues(alpha: 0.78),
                  child: const Center(child: CircularProgressIndicator()),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _bodyView() {
    final editorHost = _editorHost;
    if (editorHost != null) {
      // Offstage keeps the Android PlatformView mounted while the user reads
      // Preview. Removing AndroidView disposes its MethodChannel, but the
      // existing driver cannot bind a second platform-view ID.
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(offstage: _preview, child: _hostSurfaceView(editorHost)),
          Offstage(offstage: !_preview, child: _previewView()),
        ],
      );
    }

    if (_preview) return _previewView();

    return TextField(
      key: const ValueKey<String>('note-markdown-content-field'),
      controller: _body,
      focusNode: _bodyFocus,
      undoController: _bodyUndo,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: const [MarkdownAutoIndentFormatter()],
      textDirection: resolveNoteTextDirection(
        _body.text,
        fallback: Directionality.maybeOf(context) ?? TextDirection.ltr,
      ),
      textAlign: TextAlign.start,
      maxLines: null,
      expands: true,
      scrollController: _bodyScroll,
      scrollPadding: const EdgeInsets.fromLTRB(18, 18, 18, 100),
      style: const TextStyle(fontSize: 16, height: 1.65),
      decoration: const InputDecoration(
        hintText: 'Write Markdown…',
        border: InputBorder.none,
        contentPadding: EdgeInsets.fromLTRB(18, 14, 18, 28),
      ),
    );
  }

  NoteTransferService get _transferService =>
      NoteTransferService(repository: _repository, fileStore: _fileStore);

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
        contentMd: _body.text,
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
    final start = reference.range.start.clamp(0, _body.text.length).toInt();
    final end = reference.range.end.clamp(start, _body.text.length).toInt();
    if (end <= start) return;
    final updated = _body.text.replaceRange(start, end, '');
    _applyBodyEdit(
      TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: start),
      ),
    );
    _scheduleFlutterBodySave();
    _message(
      _rtl ? 'أزيل مرجع المرفق؛ ستحتفظ به المراجعات التي ما زالت تستخدمه.' : 'Attachment reference removed; retained revisions keep their files.',
    );
  }

  Widget _attachmentActions(NoteMarkdownReference reference) {
    return PopupMenuButton<String>(
      tooltip: _rtl ? 'خيارات المرفق' : 'Attachment actions',
      icon: const Icon(Icons.more_vert, size: 19),
      onOpened: () => _attachmentMenuHadEditorFocus = _editorHasFocus,
      onCanceled: () {
        final restoreFocus = _attachmentMenuHadEditorFocus;
        _attachmentMenuHadEditorFocus = false;
        if (restoreFocus) unawaited(_focusEditor());
      },
      onSelected: (action) {
        final restoreFocus = _attachmentMenuHadEditorFocus;
        _attachmentMenuHadEditorFocus = false;
        if (action == 'copy') {
          unawaited(
            _copyAttachmentUri(reference.uri).whenComplete(() {
              if (restoreFocus && mounted) unawaited(_focusEditor());
            }),
          );
        } else if (action == 'remove') {
          _removeAttachmentReference(reference);
          if (restoreFocus) unawaited(_focusEditor());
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

  Future<void> _showRevisions() =>
      _withEditorFocusRestoration(_showRevisionsSheet);

  Future<void> _showRevisionsSheet() async {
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

    final host = _editorHost;
    final previousValue = _body.value;
    var hostReplacementApplied = false;
    var hostReplacementRevision = -1;
    var repositoryRestoreCommitted = false;
    var reconcileHostAfterFailure = false;
    var hostRollbackFailed = false;
    _restoringRevision = true;
    try {
      if (host != null) {
        if (!host.isReady) throw StateError('editor_host_unavailable');
        // The live CodeMirror document is authoritative. Apply the restored
        // source through the Host before committing the repository revision.
        await _replaceHostDocument(
          host: host,
          markdown: selected.contentMd,
          selection: TextSelection.collapsed(offset: selected.contentMd.length),
        );
        hostReplacementApplied = true;
        hostReplacementRevision = _hostRevision;
      }

      await _repository.restorePageRevision(
        pageId: pageId,
        revisionId: selected.id,
      );
      repositoryRestoreCommitted = true;
      final restored = await _repository.getPageById(pageId);
      if (!mounted) return;
      if (restored == null) {
        throw StateError('restored_note_page_not_found');
      }
      // Update the SQLite version baseline before validating the live mirror.
      // If the user makes a newer Host edit while the repository read is in
      // flight, the reconciliation path below must save against this version.
      _contentVersion = restored.contentVersion;
      _savedBody = restored.contentMd;

      if (restored.contentMd != selected.contentMd) {
        throw StateError('restored_note_page_content_mismatch');
      }

      if (host == null) {
        _suppressEditorChanges = true;
        _body.value = TextEditingValue(
          text: restored.contentMd,
          selection: TextSelection.collapsed(offset: restored.contentMd.length),
        );
        _suppressEditorChanges = false;
        _lastBodyValue = _body.value;
      } else if (_body.text != restored.contentMd) {
        throw StateError('editor_restore_mirror_mismatch');
      }

      _markdownUndoStack.clear();
      _markdownRedoStack.clear();
      setState(() {
        _didSave = true;
        _saveError = null;
      });
      _message(_rtl ? 'تمت استعادة المراجعة.' : 'Revision restored.');
    } catch (error, stackTrace) {
      _suppressEditorChanges = false;
      if (host != null &&
          mounted &&
          identical(_editorHost, host) &&
          host.isReady) {
        // A CAS rejection may mean the user typed while restoration was
        // starting. Read the actual accepted Host revision before deciding
        // whether it is safe to roll back; never overwrite a newer edit.
        final snapshotRecovered = await _refreshHostSnapshot();
        if (snapshotRecovered) {
          final hostStillAtRestoredRevision =
              hostReplacementApplied &&
              _hostRevision == hostReplacementRevision &&
              _body.text == selected.contentMd;
          if (!repositoryRestoreCommitted && hostStillAtRestoredRevision) {
            try {
              await _replaceHostDocument(
                host: host,
                markdown: previousValue.text,
                selection: previousValue.selection,
              );
            } catch (rollbackError, rollbackStackTrace) {
              hostRollbackFailed = true;
              reconcileHostAfterFailure = true;
              NoteLogService.instance.recordCaught(
                scope: 'notes.screens.note_markdown_editor_screen.revisions',
                event: 'revision_restore_host_rollback_failed',
                level: 'error',
                message: 'The editor source could not be rolled back after a failed revision restore.',
                error: rollbackError,
                stackTrace: rollbackStackTrace,
              );
            }
          } else {
            reconcileHostAfterFailure = _body.text != _savedBody;
          }
        } else {
          // Snapshot recovery can itself time out. Retry after clearing the
          // restore guard so a recovered live document can still be persisted.
          reconcileHostAfterFailure = true;
        }
      }
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.revisions',
        event: 'revision_restore_failed',
        level: 'warning',
        message: 'The selected Markdown revision could not be restored.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) _message(error.toString());
    } finally {
      _restoringRevision = false;
      if ((reconcileHostAfterFailure || hostRollbackFailed) &&
          mounted &&
          host != null &&
          identical(_editorHost, host) &&
          host.isReady) {
        // Preserve a newer Host edit when the restore CAS loses a race, or
        // reconcile the accepted source if a compensating rollback failed.
        final recovered = await _refreshHostSnapshot();
        if (recovered) {
          try {
            await _autosave.flush();
          } catch (error, stackTrace) {
            NoteLogService.instance.recordCaught(
              scope: 'notes.screens.note_markdown_editor_screen.revisions',
              event: 'revision_restore_reconciliation_failed',
              level: 'error',
              message: 'The accepted editor source could not be persisted after revision restore failed.',
              error: error,
              stackTrace: stackTrace,
            );
            if (mounted) setState(() => _saveError = error.toString());
          }
        }
      }
    }
  }

  String get _status {
    if (_saveError != null) return _rtl ? 'فشل الحفظ' : 'Save failed';
    if (_saving) return _rtl ? 'جارٍ الحفظ…' : 'Saving…';
    if (_dirty) return _rtl ? 'تعديلات غير محفوظة' : 'Unsaved changes';
    if (_didSave || _pageId != null) return _rtl ? 'تم الحفظ' : 'Saved';
    return _rtl ? 'ملاحظة جديدة' : 'New note';
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => developer.Timeline.timeSync(
    'notes.markdown_editor.build',
    () => _buildEditorScaffold(context),
    arguments: const {'surface': 'markdown_editor'},
  );

  Widget _buildEditorScaffold(BuildContext context) {
    final keyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    return PopScope<bool>(
      canPop: !keyboardVisible && !_dirty && !_saving && _saveError == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          if (keyboardVisible) {
            unawaited(_dismissKeyboard());
          } else {
            unawaited(_close());
          }
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            onPressed: _close,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: Text(
            _pageId == null
                ? (_rtl ? 'ملاحظة جديدة' : 'New note')
                : (_rtl ? 'تحرير الملاحظة' : 'Edit note'),
          ),
          actions: [
            if (!_loading && _loadError == null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Center(
                  child: Text(
                    _status,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ),
            PopupMenuButton<String>(
              tooltip: _rtl ? 'استيراد وتصدير' : 'Import and export',
              onOpened: () => _transferMenuHadEditorFocus = _editorHasFocus,
              onCanceled: () {
                final restoreFocus = _transferMenuHadEditorFocus;
                _transferMenuHadEditorFocus = false;
                if (restoreFocus) unawaited(_focusEditor());
              },
              onSelected: (action) {
                final restoreFocus = _transferMenuHadEditorFocus;
                _transferMenuHadEditorFocus = false;
                unawaited(
                  _handleTransferAction(action).whenComplete(() {
                    if (restoreFocus && mounted) unawaited(_focusEditor());
                  }),
                );
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'save-template',
                  child: Text(_rtl ? 'حفظ كقالب' : 'Save as template'),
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
            ),
            if (_pageId != null)
              IconButton(
                tooltip: _rtl ? 'سجل المراجعات' : 'Revision history',
                onPressed: _loading || _loadError != null || _saving
                    ? null
                    : _showRevisions,
                icon: const Icon(Icons.history_rounded),
              ),
            IconButton(
              tooltip: 'Find and replace',
              onPressed: _loading || _loadError != null ? null : _findReplace,
              icon: const Icon(Icons.search_rounded),
            ),
            IconButton(
              tooltip: _preview ? 'Edit' : 'Preview',
              onPressed: _loading || _loadError != null
                  ? null
                  : () {
                      setState(() => _preview = !_preview);
                      if (!_preview) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) unawaited(_focusEditor());
                        });
                      }
                    },
              icon: Icon(
                _preview ? Icons.edit_outlined : Icons.visibility_outlined,
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: true,
          child: _loading && _editorHost == null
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
                          onPressed: _fallbackTransition
                              ? null
                              : () {
                                  setState(() {
                                    _loading = true;
                                    _loadError = null;
                                  });
                                  _retryLoad();
                                },
                          child: const Text('Retry'),
                        ),
                        if (_editorHost != null && _documentDataLoaded) ...[
                          const SizedBox(height: 8),
                          if (_hostEverReady)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Text(
                                _rtl
                                    ? 'عند تعذر استعادة WebView يمكنك الرجوع إلى TextField. سيُطلب تأكيد إضافي إذا لم تتوفر لقطة نهائية.'
                                    : 'If WebView recovery is unavailable, you can return to TextField. An additional confirmation is required when no final snapshot is available.',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const ValueKey<String>(
                              'note-editor-textfield-fallback',
                            ),
                            onPressed: _fallbackTransition
                                ? null
                                : _switchToTextFieldFallback,
                            icon: const Icon(Icons.edit_note_rounded),
                            label: Text(
                              _fallbackTransition
                                  ? (_rtl ? 'جارٍ التبديل…' : 'Switching…')
                                  : (_rtl
                                        ? 'استخدام محرر النص'
                                        : 'Use TextField editor'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    // Keep the title, summary and toolbar reachable on short
                    // screens and with large text scales. At least 120 logical
                    // pixels remain allocated to the actual editor viewport.
                    final maxHeaderHeight = constraints.maxHeight > 120
                        ? constraints.maxHeight - 120
                        : 0.0;
                    return Column(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: maxHeaderHeight,
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    8,
                                    18,
                                    4,
                                  ),
                                  child: TextField(
                                    key: const ValueKey<String>(
                                      'note-markdown-title-field',
                                    ),
                                    controller: _title,
                                    undoController: _titleUndo,
                                    textInputAction: TextInputAction.next,
                                    maxLines: 1,
                                    textDirection: resolveNoteTextDirection(
                                      _title.text,
                                      fallback:
                                          Directionality.maybeOf(context) ??
                                          TextDirection.ltr,
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                    decoration: InputDecoration(
                                      hintText: _rtl
                                          ? 'عنوان الملاحظة'
                                          : 'Note title',
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  child: TextField(
                                    key: const ValueKey<String>(
                                      'note-markdown-summary-field',
                                    ),
                                    controller: _summary,
                                    textDirection: resolveNoteTextDirection(
                                      _summary.text,
                                      fallback:
                                          Directionality.maybeOf(context) ??
                                          TextDirection.ltr,
                                    ),
                                    minLines: 1,
                                    maxLines: 2,
                                    decoration: InputDecoration(
                                      hintText: _rtl
                                          ? 'ملخص (اختياري)'
                                          : 'Summary (optional)',
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                                if (!_preview)
                                  SizedBox(
                                    height: 48,
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(children: _toolbar()),
                                    ),
                                  ),
                                const Divider(height: 1),
                              ],
                            ),
                          ),
                        ),
                        Expanded(child: _bodyView()),
                      ],
                    );
                  },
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
,
        placeholder: 'x^2 + y^2',
      ),
    ),
    _tool(
      Icons.account_tree_outlined,
      'Mermaid',
      () => _insertBlock('~~~mermaid\\nflowchart TD\\n  A --> B\\n~~~'),
    ),
    _tool(Icons.image_outlined, 'Insert image', _pickImage),
    _tool(Icons.attach_file_rounded, 'Attach file', _pickFile),
  ];

  Widget _tool(IconData icon, String name, VoidCallback action) => IconButton(
    visualDensity: VisualDensity.compact,
    tooltip: name,
    onPressed:
        _preview || _saving || _picking || (_editorHost != null && !_ready)
        ? null
        : action,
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
      contentMd: _body.text,
    );
    _pageId = page.id;
    _contentVersion = page.contentVersion;
    _savedBody = page.contentMd;
    _savedTitle = page.title;
    _savedSummary = page.summary ?? '';
    _didSave = true;
    if (mounted) setState(() {});
    return page.id;
  }

  Future<void> _pickImage() => _withEditorFocusRestoration(_pickImageImpl);

  Future<void> _pickImageImpl() async {
    if (_picking || _preview || _saving) return;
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
      _scheduleFlutterBodySave();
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

  Future<void> _pickFile() => _withEditorFocusRestoration(_pickFileImpl);

  Future<void> _pickFileImpl() async {
    if (_picking || _preview || _saving) return;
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
      _scheduleFlutterBodySave();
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

  Widget _previewView() {
    final document = _engine.parse(_body.text);
    return SingleChildScrollView(
      key: const ValueKey<String>('note-markdown-preview'),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
      child: NoteMarkdownView(
        document: document,
        attachmentBuilder: _attachmentPlaceholder,
      ),
    );
  }

  Widget _hostSurfaceView(NoteEditorHost editorHost) => LayoutBuilder(
    builder: (context, constraints) {
      final media = MediaQuery.of(context);
      // Keep the screen-level metrics: Scaffold removes bottom viewInsets
      // from its body subtree after using them to resize the body itself.
      final screenMetrics = MediaQuery.of(this.context);
      final width = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : media.size.width;
      final height = constraints.maxHeight.isFinite
          ? constraints.maxHeight
          : media.size.height;
      _queueHostPresentation(
        NoteEditorPresentation.fromContext(
          context,
          viewportWidth: width,
          viewportHeight: height,
          mediaQueryData: screenMetrics,
        ),
      );

      return Stack(
        fit: StackFit.expand,
        children: [
          ClipRect(
            child: SizedBox.expand(
              child: Semantics(
                label: _rtl ? 'محرر Markdown' : 'Markdown editor',
                child: editorHost.buildSurface(),
              ),
            ),
          ),
          if (!_ready)
            Positioned.fill(
              child: AbsorbPointer(
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surface
                      .withValues(alpha: 0.78),
                  child: const Center(child: CircularProgressIndicator()),
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _bodyView() {
    final editorHost = _editorHost;
    if (editorHost != null) {
      // Offstage keeps the Android PlatformView mounted while the user reads
      // Preview. Removing AndroidView disposes its MethodChannel, but the
      // existing driver cannot bind a second platform-view ID.
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(offstage: _preview, child: _hostSurfaceView(editorHost)),
          Offstage(offstage: !_preview, child: _previewView()),
        ],
      );
    }

    if (_preview) return _previewView();

    return TextField(
      key: const ValueKey<String>('note-markdown-content-field'),
      controller: _body,
      focusNode: _bodyFocus,
      undoController: _bodyUndo,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: const [MarkdownAutoIndentFormatter()],
      textDirection: resolveNoteTextDirection(
        _body.text,
        fallback: Directionality.maybeOf(context) ?? TextDirection.ltr,
      ),
      textAlign: TextAlign.start,
      maxLines: null,
      expands: true,
      scrollController: _bodyScroll,
      scrollPadding: const EdgeInsets.fromLTRB(18, 18, 18, 100),
      style: const TextStyle(fontSize: 16, height: 1.65),
      decoration: const InputDecoration(
        hintText: 'Write Markdown…',
        border: InputBorder.none,
        contentPadding: EdgeInsets.fromLTRB(18, 14, 18, 28),
      ),
    );
  }

  NoteTransferService get _transferService =>
      NoteTransferService(repository: _repository, fileStore: _fileStore);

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
        contentMd: _body.text,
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
    final start = reference.range.start.clamp(0, _body.text.length).toInt();
    final end = reference.range.end.clamp(start, _body.text.length).toInt();
    if (end <= start) return;
    final updated = _body.text.replaceRange(start, end, '');
    _applyBodyEdit(
      TextEditingValue(
        text: updated,
        selection: TextSelection.collapsed(offset: start),
      ),
    );
    _scheduleFlutterBodySave();
    _message(
      _rtl ? 'أزيل مرجع المرفق؛ ستحتفظ به المراجعات التي ما زالت تستخدمه.' : 'Attachment reference removed; retained revisions keep their files.',
    );
  }

  Widget _attachmentActions(NoteMarkdownReference reference) {
    return PopupMenuButton<String>(
      tooltip: _rtl ? 'خيارات المرفق' : 'Attachment actions',
      icon: const Icon(Icons.more_vert, size: 19),
      onOpened: () => _attachmentMenuHadEditorFocus = _editorHasFocus,
      onCanceled: () {
        final restoreFocus = _attachmentMenuHadEditorFocus;
        _attachmentMenuHadEditorFocus = false;
        if (restoreFocus) unawaited(_focusEditor());
      },
      onSelected: (action) {
        final restoreFocus = _attachmentMenuHadEditorFocus;
        _attachmentMenuHadEditorFocus = false;
        if (action == 'copy') {
          unawaited(
            _copyAttachmentUri(reference.uri).whenComplete(() {
              if (restoreFocus && mounted) unawaited(_focusEditor());
            }),
          );
        } else if (action == 'remove') {
          _removeAttachmentReference(reference);
          if (restoreFocus) unawaited(_focusEditor());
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

  Future<void> _showRevisions() =>
      _withEditorFocusRestoration(_showRevisionsSheet);

  Future<void> _showRevisionsSheet() async {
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

    final host = _editorHost;
    final previousValue = _body.value;
    var hostReplacementApplied = false;
    var hostReplacementRevision = -1;
    var repositoryRestoreCommitted = false;
    var reconcileHostAfterFailure = false;
    var hostRollbackFailed = false;
    _restoringRevision = true;
    try {
      if (host != null) {
        if (!host.isReady) throw StateError('editor_host_unavailable');
        // The live CodeMirror document is authoritative. Apply the restored
        // source through the Host before committing the repository revision.
        await _replaceHostDocument(
          host: host,
          markdown: selected.contentMd,
          selection: TextSelection.collapsed(offset: selected.contentMd.length),
        );
        hostReplacementApplied = true;
        hostReplacementRevision = _hostRevision;
      }

      await _repository.restorePageRevision(
        pageId: pageId,
        revisionId: selected.id,
      );
      repositoryRestoreCommitted = true;
      final restored = await _repository.getPageById(pageId);
      if (!mounted) return;
      if (restored == null) {
        throw StateError('restored_note_page_not_found');
      }
      // Update the SQLite version baseline before validating the live mirror.
      // If the user makes a newer Host edit while the repository read is in
      // flight, the reconciliation path below must save against this version.
      _contentVersion = restored.contentVersion;
      _savedBody = restored.contentMd;

      if (restored.contentMd != selected.contentMd) {
        throw StateError('restored_note_page_content_mismatch');
      }

      if (host == null) {
        _suppressEditorChanges = true;
        _body.value = TextEditingValue(
          text: restored.contentMd,
          selection: TextSelection.collapsed(offset: restored.contentMd.length),
        );
        _suppressEditorChanges = false;
        _lastBodyValue = _body.value;
      } else if (_body.text != restored.contentMd) {
        throw StateError('editor_restore_mirror_mismatch');
      }

      _markdownUndoStack.clear();
      _markdownRedoStack.clear();
      setState(() {
        _didSave = true;
        _saveError = null;
      });
      _message(_rtl ? 'تمت استعادة المراجعة.' : 'Revision restored.');
    } catch (error, stackTrace) {
      _suppressEditorChanges = false;
      if (host != null &&
          mounted &&
          identical(_editorHost, host) &&
          host.isReady) {
        // A CAS rejection may mean the user typed while restoration was
        // starting. Read the actual accepted Host revision before deciding
        // whether it is safe to roll back; never overwrite a newer edit.
        final snapshotRecovered = await _refreshHostSnapshot();
        if (snapshotRecovered) {
          final hostStillAtRestoredRevision =
              hostReplacementApplied &&
              _hostRevision == hostReplacementRevision &&
              _body.text == selected.contentMd;
          if (!repositoryRestoreCommitted && hostStillAtRestoredRevision) {
            try {
              await _replaceHostDocument(
                host: host,
                markdown: previousValue.text,
                selection: previousValue.selection,
              );
            } catch (rollbackError, rollbackStackTrace) {
              hostRollbackFailed = true;
              reconcileHostAfterFailure = true;
              NoteLogService.instance.recordCaught(
                scope: 'notes.screens.note_markdown_editor_screen.revisions',
                event: 'revision_restore_host_rollback_failed',
                level: 'error',
                message: 'The editor source could not be rolled back after a failed revision restore.',
                error: rollbackError,
                stackTrace: rollbackStackTrace,
              );
            }
          } else {
            reconcileHostAfterFailure = _body.text != _savedBody;
          }
        } else {
          // Snapshot recovery can itself time out. Retry after clearing the
          // restore guard so a recovered live document can still be persisted.
          reconcileHostAfterFailure = true;
        }
      }
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_markdown_editor_screen.revisions',
        event: 'revision_restore_failed',
        level: 'warning',
        message: 'The selected Markdown revision could not be restored.',
        error: error,
        stackTrace: stackTrace,
      );
      if (mounted) _message(error.toString());
    } finally {
      _restoringRevision = false;
      if ((reconcileHostAfterFailure || hostRollbackFailed) &&
          mounted &&
          host != null &&
          identical(_editorHost, host) &&
          host.isReady) {
        // Preserve a newer Host edit when the restore CAS loses a race, or
        // reconcile the accepted source if a compensating rollback failed.
        final recovered = await _refreshHostSnapshot();
        if (recovered) {
          try {
            await _autosave.flush();
          } catch (error, stackTrace) {
            NoteLogService.instance.recordCaught(
              scope: 'notes.screens.note_markdown_editor_screen.revisions',
              event: 'revision_restore_reconciliation_failed',
              level: 'error',
              message: 'The accepted editor source could not be persisted after revision restore failed.',
              error: error,
              stackTrace: stackTrace,
            );
            if (mounted) setState(() => _saveError = error.toString());
          }
        }
      }
    }
  }

  String get _status {
    if (_saveError != null) return _rtl ? 'فشل الحفظ' : 'Save failed';
    if (_saving) return _rtl ? 'جارٍ الحفظ…' : 'Saving…';
    if (_dirty) return _rtl ? 'تعديلات غير محفوظة' : 'Unsaved changes';
    if (_didSave || _pageId != null) return _rtl ? 'تم الحفظ' : 'Saved';
    return _rtl ? 'ملاحظة جديدة' : 'New note';
  }

  void _message(String value) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  @override
  Widget build(BuildContext context) => developer.Timeline.timeSync(
    'notes.markdown_editor.build',
    () => _buildEditorScaffold(context),
    arguments: const {'surface': 'markdown_editor'},
  );

  Widget _buildEditorScaffold(BuildContext context) {
    final keyboardVisible = MediaQuery.of(context).viewInsets.bottom > 0;
    return PopScope<bool>(
      canPop: !keyboardVisible && !_dirty && !_saving && _saveError == null,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          if (keyboardVisible) {
            unawaited(_dismissKeyboard());
          } else {
            unawaited(_close());
          }
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            onPressed: _close,
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          title: Text(
            _pageId == null
                ? (_rtl ? 'ملاحظة جديدة' : 'New note')
                : (_rtl ? 'تحرير الملاحظة' : 'Edit note'),
          ),
          actions: [
            if (!_loading && _loadError == null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: Center(
                  child: Text(
                    _status,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ),
            PopupMenuButton<String>(
              tooltip: _rtl ? 'استيراد وتصدير' : 'Import and export',
              onOpened: () => _transferMenuHadEditorFocus = _editorHasFocus,
              onCanceled: () {
                final restoreFocus = _transferMenuHadEditorFocus;
                _transferMenuHadEditorFocus = false;
                if (restoreFocus) unawaited(_focusEditor());
              },
              onSelected: (action) {
                final restoreFocus = _transferMenuHadEditorFocus;
                _transferMenuHadEditorFocus = false;
                unawaited(
                  _handleTransferAction(action).whenComplete(() {
                    if (restoreFocus && mounted) unawaited(_focusEditor());
                  }),
                );
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'save-template',
                  child: Text(_rtl ? 'حفظ كقالب' : 'Save as template'),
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
            ),
            if (_pageId != null)
              IconButton(
                tooltip: _rtl ? 'سجل المراجعات' : 'Revision history',
                onPressed: _loading || _loadError != null || _saving
                    ? null
                    : _showRevisions,
                icon: const Icon(Icons.history_rounded),
              ),
            IconButton(
              tooltip: 'Find and replace',
              onPressed: _loading || _loadError != null ? null : _findReplace,
              icon: const Icon(Icons.search_rounded),
            ),
            IconButton(
              tooltip: _preview ? 'Edit' : 'Preview',
              onPressed: _loading || _loadError != null
                  ? null
                  : () {
                      setState(() => _preview = !_preview);
                      if (!_preview) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (mounted) unawaited(_focusEditor());
                        });
                      }
                    },
              icon: Icon(
                _preview ? Icons.edit_outlined : Icons.visibility_outlined,
              ),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: true,
          child: _loading && _editorHost == null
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
                          onPressed: _fallbackTransition
                              ? null
                              : () {
                                  setState(() {
                                    _loading = true;
                                    _loadError = null;
                                  });
                                  _retryLoad();
                                },
                          child: const Text('Retry'),
                        ),
                        if (_editorHost != null && _documentDataLoaded) ...[
                          const SizedBox(height: 8),
                          if (_hostEverReady)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: Text(
                                _rtl
                                    ? 'عند تعذر استعادة WebView يمكنك الرجوع إلى TextField. سيُطلب تأكيد إضافي إذا لم تتوفر لقطة نهائية.'
                                    : 'If WebView recovery is unavailable, you can return to TextField. An additional confirmation is required when no final snapshot is available.',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            key: const ValueKey<String>(
                              'note-editor-textfield-fallback',
                            ),
                            onPressed: _fallbackTransition
                                ? null
                                : _switchToTextFieldFallback,
                            icon: const Icon(Icons.edit_note_rounded),
                            label: Text(
                              _fallbackTransition
                                  ? (_rtl ? 'جارٍ التبديل…' : 'Switching…')
                                  : (_rtl
                                        ? 'استخدام محرر النص'
                                        : 'Use TextField editor'),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    // Keep the title, summary and toolbar reachable on short
                    // screens and with large text scales. At least 120 logical
                    // pixels remain allocated to the actual editor viewport.
                    final maxHeaderHeight = constraints.maxHeight > 120
                        ? constraints.maxHeight - 120
                        : 0.0;
                    return Column(
                      children: [
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: maxHeaderHeight,
                          ),
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    18,
                                    8,
                                    18,
                                    4,
                                  ),
                                  child: TextField(
                                    key: const ValueKey<String>(
                                      'note-markdown-title-field',
                                    ),
                                    controller: _title,
                                    undoController: _titleUndo,
                                    textInputAction: TextInputAction.next,
                                    maxLines: 1,
                                    textDirection: resolveNoteTextDirection(
                                      _title.text,
                                      fallback:
                                          Directionality.maybeOf(context) ??
                                          TextDirection.ltr,
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(fontWeight: FontWeight.w700),
                                    decoration: InputDecoration(
                                      hintText: _rtl
                                          ? 'عنوان الملاحظة'
                                          : 'Note title',
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                  ),
                                  child: TextField(
                                    key: const ValueKey<String>(
                                      'note-markdown-summary-field',
                                    ),
                                    controller: _summary,
                                    textDirection: resolveNoteTextDirection(
                                      _summary.text,
                                      fallback:
                                          Directionality.maybeOf(context) ??
                                          TextDirection.ltr,
                                    ),
                                    minLines: 1,
                                    maxLines: 2,
                                    decoration: InputDecoration(
                                      hintText: _rtl
                                          ? 'ملخص (اختياري)'
                                          : 'Summary (optional)',
                                      border: InputBorder.none,
                                    ),
                                  ),
                                ),
                                if (!_preview)
                                  SizedBox(
                                    height: 48,
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      child: Row(children: _toolbar()),
                                    ),
                                  ),
                                const Divider(height: 1),
                              ],
                            ),
                          ),
                        ),
                        Expanded(child: _bodyView()),
                      ],
                    );
                  },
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
