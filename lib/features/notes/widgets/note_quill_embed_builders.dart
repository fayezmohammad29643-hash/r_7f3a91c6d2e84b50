import 'dart:async';
import 'dart:io';
import 'dart:math' as math;


import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:dart_quill_delta/dart_quill_delta.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:mermaid_flutter/mermaid_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/note_file_store.dart';
import '../data/note_media_resolver.dart';
import '../editor/note_quill_document_codec.dart';
import '../models/note_block.dart';
import '../utils/note_table_model.dart';
import '../utils/note_paired_character_behavior.dart';
import '../utils/note_image_transform.dart';
import '../utils/note_text_direction.dart';
import '../utils/note_table_diagnostics.dart';
import '../services/note_log_service.dart';

void _logNoteEmbedEvent(
  String event,
  NoteBlock block, {
  Map<String, Object?> metadata = const <String, Object?>{},
  int? traceId,
  int? durationMs,
}) {
  final logs = NoteLogService.instance;
  logs.log(
    level: 'debug',
    scope: 'embed',
    event: event,
    message: 'A note embed interaction or edit was observed.',
    traceId: traceId,
    durationMs: durationMs,
    metadata: {
      'block_ref': logs.privateReference('block', block.id),
      'block_type': block.type,
      ...metadata,
    },
  );
}

String? _privateTargetNoteReference(NoteBlock block) {
  final targetId = block.data['target_page_id']?.toString().trim() ?? '';
  if (targetId.isEmpty) return null;
  return NoteLogService.instance.privateReference('note', targetId);
}

typedef NoteQuillEmbedAction = Future<void> Function(NoteBlock block, int embedOffset);
typedef NoteEmbedSourceAction = void Function(
  NoteBlock block, {
  int? sourceCaretOffset,
});
typedef NoteTableCellSourceAction = void Function(
  NoteBlock block,
  int row,
  int column,
);
typedef NoteTableCellFocusCallback = void Function(
  String tableId,
  bool hasFocus, {
  int? row,
  int? column,
});
typedef NoteTablePendingFlushCallback = bool Function();
typedef NoteTablePendingFlushRegistration = void Function(
  String tableId,
  NoteTablePendingFlushCallback? flushCallback,
);
typedef NoteTablePointerInteractionCallback = bool Function(
  int traceId,
  Offset globalPosition, {
  required bool longPress,
  required bool activateCell,
});
typedef NoteTablePointerInteractionRegistration = void Function(
  String tableId,
  NoteTablePointerInteractionCallback? pointerCallback,
);


/// Custom embed renderers for the note-specific block types. Content edits in the main editor replace the owning embed. Read-only note
/// transclusions use a separate controller so the source page is never changed.
class NoteTableEmbedBuilder extends EmbedBuilder {
  const NoteTableEmbedBuilder({
    this.onEditSource,
    this.onCellFocusChanged,
    this.onRegisterPendingFlush,
    this.onRegisterPointerInteraction,
    this.autoFocusBlockId,
    this.onAutoFocusConsumed,
    this.textDirection,
  });

  final NoteTableCellSourceAction? onEditSource;
  final NoteTableCellFocusCallback? onCellFocusChanged;
  final NoteTablePendingFlushRegistration? onRegisterPendingFlush;
  final NoteTablePointerInteractionRegistration? onRegisterPointerInteraction;
  final String? autoFocusBlockId;
  final ValueChanged<String>? onAutoFocusConsumed;
  final TextDirection? textDirection;

  @override
  String get key => NoteQuillDocumentCodec.tableEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return KeyedSubtree(
      // Keep the table state stable when text before the embed changes its
      // Quill document offset. The block ID, not its current position, is its
      // persistent identity.
      key: ValueKey('note-table-${block.id}'),
      child: _NoteTableEmbed(
        block: block,
        controller: embedContext.controller,
        embedOffset: embedContext.node.documentOffset,
        readOnly: embedContext.readOnly,
        onEditSource: onEditSource,
        onCellFocusChanged: onCellFocusChanged,
        onRegisterPendingFlush: onRegisterPendingFlush,
        onRegisterPointerInteraction: onRegisterPointerInteraction,
        autoFocus: autoFocusBlockId == block.id,
        onAutoFocusConsumed: onAutoFocusConsumed,
        textDirection: textDirection,
      ),
    );
  }
}

class NoteToggleEmbedBuilder extends EmbedBuilder {
  const NoteToggleEmbedBuilder({this.onDelete});

  final NoteQuillEmbedAction? onDelete;

  @override
  String get key => NoteQuillDocumentCodec.toggleEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return _NoteToggleEmbed(
      block: block,
      controller: embedContext.controller,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onDelete: onDelete,
    );
  }
}

class NoteDividerEmbedBuilder extends EmbedBuilder {
  const NoteDividerEmbedBuilder();

  @override
  String get key => NoteQuillDocumentCodec.dividerEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 12),
      child: Divider(height: 1, thickness: 1),
    );
  }
}

class NoteImageEmbedBuilder extends EmbedBuilder {
  const NoteImageEmbedBuilder({this.onDelete, this.onOpen, this.mediaResolver});

  final NoteQuillEmbedAction? onDelete;
  final NoteQuillEmbedAction? onOpen;
  final NoteMediaResolver? mediaResolver;

  @override
  String get key => NoteQuillDocumentCodec.imageEmbedType;

  // Images are inline WidgetSpans rather than expanded block widgets. This
  // leaves the unused width on the text line available for typing beside the
  // image, while the newline remains a normal paragraph break.
  @override
  bool get expanded => false;

  @override
  WidgetSpan buildWidgetSpan(Widget widget) => WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: widget,
      );

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final decoded = _decode(embedContext);
    if (decoded == null) return const _UnsupportedEmbedPlaceholder();
    final block = mediaResolver?.hydrateBlock(decoded) ?? decoded;
    return _NoteImageEmbed(
      block: block,
      embedType: NoteQuillDocumentCodec.imageEmbedType,
      controller: embedContext.controller,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onDelete: onDelete,
      onOpen: onOpen,
    );
  }
}

class NoteFileEmbedBuilder extends EmbedBuilder {
  const NoteFileEmbedBuilder({
    this.onDelete,
    this.onOpen,
    this.onOpenImage,
    this.mediaResolver,
  });

  final NoteQuillEmbedAction? onDelete;
  final NoteQuillEmbedAction? onOpen;
  final NoteQuillEmbedAction? onOpenImage;
  final NoteMediaResolver? mediaResolver;

  @override
  String get key => NoteQuillDocumentCodec.fileEmbedType;

  // File cards use the same inline WidgetSpan flow as images, leaving room for
  // text before or after a compact attachment card on the same paragraph.
  @override
  bool get expanded => false;

  @override
  WidgetSpan buildWidgetSpan(Widget widget) => WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: widget,
      );

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final decoded = _decode(embedContext);
    if (decoded == null) return const _UnsupportedEmbedPlaceholder();
    final block = mediaResolver?.hydrateBlock(decoded) ?? decoded;
    final fileName = block.data['file_name']?.toString() ?? '';
    final mimeType = NoteFileStore.resolveMimeType(
      mimeType: block.data['mime_type']?.toString(),
      fileName: fileName,
    ) ?? '';
    if (mimeType.toLowerCase().startsWith('image/')) {
      // Older versions saved images selected through the attachment picker as
      // `file` blocks. Keep them visible as images and retain their original
      // file embed type so a transform updates the correct Delta node.
      return _NoteImageEmbed(
        block: block,
        embedType: NoteQuillDocumentCodec.fileEmbedType,
        controller: embedContext.controller,
        embedOffset: embedContext.node.documentOffset,
        readOnly: embedContext.readOnly,
        onDelete: onDelete,
        onOpen: onOpenImage ?? onOpen,
      );
    }
    return _NoteFileEmbed(
      block: block,
      controller: embedContext.controller,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onDelete: onDelete,
      onOpen: onOpen,
    );
  }
}

class NoteLinkEmbedBuilder extends EmbedBuilder {
  const NoteLinkEmbedBuilder({
    this.onOpen,
    this.onEditSource,
  });

  final NoteQuillEmbedAction? onOpen;
  final NoteEmbedSourceAction? onEditSource;

  @override
  String get key => NoteQuillDocumentCodec.linkEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return _NoteLinkEmbed(
      block: block,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onOpen: onOpen,
      onEditSource: onEditSource,
    );
  }
}

class NotePageLinkEmbedBuilder extends EmbedBuilder {
  const NotePageLinkEmbedBuilder({
    this.onOpen,
    this.onEditSource,
  });

  final NoteQuillEmbedAction? onOpen;
  final NoteEmbedSourceAction? onEditSource;

  @override
  String get key => NoteQuillDocumentCodec.pageLinkEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return _NotePageLinkEmbed(
      block: block,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onOpen: onOpen,
      onEditSource: onEditSource,
    );
  }
}

class NotePageEmbedBuilder extends EmbedBuilder {
  const NotePageEmbedBuilder({
    this.onOpen,
    this.onEditSource,
  });

  final NoteQuillEmbedAction? onOpen;
  final NoteEmbedSourceAction? onEditSource;

  @override
  String get key => NoteQuillDocumentCodec.noteEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return _NotePageEmbed(
      block: block,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onOpen: onOpen,
      onEditSource: onEditSource,
    );
  }
}

class NoteCalloutEmbedBuilder extends EmbedBuilder {
  const NoteCalloutEmbedBuilder({this.onEditSource});

  final NoteEmbedSourceAction? onEditSource;

  @override
  String get key => NoteQuillDocumentCodec.calloutEmbedType;

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return KeyedSubtree(
      key: ValueKey('note-callout-${block.id}'),
      child: _NoteCalloutEmbed(
        block: block,
        controller: embedContext.controller,
        embedOffset: embedContext.node.documentOffset,
        readOnly: embedContext.readOnly,
        onEditSource: onEditSource,
      ),
    );
  }
}

/// Renderer for structured rich-document blocks imported from Markdown/Obsidian.
/// The complete source stays in NoteBlock.data so it survives edits, undo/redo,
/// SQLite persistence, and cloud synchronization without converting diagrams
/// or equations into lossy screenshots.
class NoteRichDocumentEmbedBuilder extends EmbedBuilder {
  const NoteRichDocumentEmbedBuilder({
    required this.blockType,
    this.onEditSource,
  });

  final String blockType;
  final NoteEmbedSourceAction? onEditSource;

  @override
  String get key => NoteQuillDocumentCodec.embedTypeForBlock(blockType);

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null || block.type != blockType) {
      return const _UnsupportedEmbedPlaceholder();
    }
    return KeyedSubtree(
      key: ValueKey('note-rich-${block.id}'),
      child: _NoteRichDocumentEmbed(
        block: block,
        readOnly: embedContext.readOnly,
        onEditSource: onEditSource,
      ),
    );
  }
}

class _NoteRichDocumentEmbed extends StatelessWidget {
  const _NoteRichDocumentEmbed({
    required this.block,
    required this.readOnly,
    this.onEditSource,
  });

  final NoteBlock block;
  final bool readOnly;
  final NoteEmbedSourceAction? onEditSource;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: GestureDetector(
        key: ValueKey('note-rich-open-${block.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: readOnly ? null : () => onEditSource?.call(block),
        child: _buildContent(context),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final data = block.data;
    switch (block.type) {
      case 'markdown_source':
        final rawMarkdown = data['text']?.toString() ?? '';
        return SelectableText(
          rawMarkdown,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 13,
            height: 1.5,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        );
      case 'math':
        final rawLatex = data['latex']?.toString() ?? data['text']?.toString() ?? '';
        final latex = _normalizeDisplayMathSource(rawLatex);
        if (latex.trim().isEmpty) return const Text('معادلة فارغة');
        return Directionality(
          textDirection: TextDirection.ltr,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Center(
              child: Math.tex(
                latex,
                mathStyle: MathStyle.text,
                textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                onErrorFallback: (error) => SelectableText(
                  'تعذر عرض المعادلة: ${error.messageWithType}',
                  textDirection: TextDirection.ltr,
                ),
              ),
            ),
          ),
        );
      case 'diagram':
      case 'chart':
        final source = data['source']?.toString() ?? data['text']?.toString() ?? '';
        if (source.trim().isEmpty) return const Text('مصدر المخطط فارغ');
        return SizedBox(
          height: 360,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: MermaidView(
              source: source,
              theme: MaterialMermaidTheme.fromTheme(Theme.of(context)),
              keepLastGoodSceneOnError: true,
              errorBuilder: (context, error) => Padding(
                padding: const EdgeInsets.all(12),
                child: SelectableText(
                  'تعذر عرض المخطط. اضغط هنا لتحرير المصدر داخل الملاحظة.\n$error',
                  textDirection: TextDirection.ltr,
                ),
              ),
            ),
          ),
        );
      case 'properties':
        final raw = data['properties'];
        final properties = raw is Map
            ? raw.map((key, value) => MapEntry(key.toString(), value))
            : <String, dynamic>{};
        if (properties.isEmpty) {
          return SelectableText(
            data['properties_source']?.toString() ?? data['text']?.toString() ?? '',
            textDirection: TextDirection.ltr,
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: properties.entries.map((entry) {
            final value = entry.value;
            final isList = value is List;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 104,
                    child: Text(
                      entry.key,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w700,
                      ),
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SelectableText(
                      isList
                          ? value.map((item) => item.toString()).join('، ')
                          : value?.toString() ?? '—',
                    ),
                  ),
                ],
              ),
            );
          }).toList(growable: false),
        );
      case 'tags':
        final raw = data['tags'];
        final tags = raw is List
            ? raw.map((value) => value.toString()).toList(growable: false)
            : <String>[];
        final tagColor = Theme.of(context).colorScheme.primary;
        return Wrap(
          spacing: 12,
          runSpacing: 5,
          children: tags
              .map((tag) => SelectableText.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: '#',
                          style: TextStyle(
                            color: tagColor,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextSpan(
                          text: tag,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ))
              .toList(growable: false),
        );
      default:
        return const _UnsupportedEmbedPlaceholder();
    }
  }
}

NoteBlock? _decode(EmbedContext context) {
  final raw = context.node.value.data?.toString() ?? '';
  return NoteQuillDocumentCodec.decodeEmbedPayload(
    context.node.value.type,
    raw,
  );
}

bool _replaceEmbed({
  required QuillController controller,
  required NoteBlock block,
  required String embedType,
  required int embedOffset,
  required Map<String, dynamic> data,
  TextSelection? selection,
}) {
  final updated = block.copyWith(data: data, updatedAt: DateTime.now());
  // Embed offsets can move when text elsewhere in the same Quill document is
  // edited. Resolve by the stable NoteBlock ID before giving up on a save.
  final offset = _isEmbedAt(controller, embedOffset, embedType, block.id)
      ? embedOffset
      : _findEmbedOffset(controller, embedType, block.id);
  if (offset == null) return false;
  final embed = BlockEmbed.custom(
    CustomBlockEmbed(
      embedType,
      NoteQuillDocumentCodec.encodeUpdatedEmbedPayload(updated),
    ),
  );
  controller.replaceText(
    offset,
    1,
    embed,
    selection ?? TextSelection.collapsed(offset: offset + 1),
    ignoreFocus: true,
  );
  return true;
}

Future<void> _deleteEmbed({
  required QuillController controller,
  required NoteBlock block,
  required String embedType,
  required int embedOffset,
  NoteQuillEmbedAction? onDelete,
}) async {
  if (onDelete != null) {
    await onDelete(block, embedOffset);
    return;
  }
  if (!_isEmbedAt(controller, embedOffset, embedType, block.id)) return;
  final offset = embedOffset;
  final plainText = controller.document.toPlainText();
  final hasLineTerminator = offset + 1 < plainText.length &&
      plainText.codeUnitAt(offset + 1) == 10;
  final isFinalLine = hasLineTerminator && offset + 2 >= controller.document.length;
  controller.replaceText(
    offset,
    hasLineTerminator ? 2 : 1,
    isFinalLine ? '\n' : '',
    TextSelection.collapsed(offset: offset + (isFinalLine ? 1 : 0)),
    ignoreFocus: true,
  );
}

int? _findEmbedOffset(
  QuillController controller,
  String embedType,
  String blockId,
) {
  var offset = 0;
  for (final operation in NoteQuillDocumentCodec.canonicalDeltaJson(controller.document)) {
    if (operation is! Map) continue;
    final insert = operation['insert'];
    if (insert is String) {
      offset += insert.length;
      continue;
    }
    if (insert is Map) {
      final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
      if (custom != null && custom['type']?.toString() == embedType) {
        final payload = NoteQuillDocumentCodec.decodeEmbedPayload(
          embedType,
          custom['data']?.toString() ?? '',
        );
        if (payload?.id == blockId) return offset;
      }
      offset++;
    }
  }
  return null;
}

bool _isEmbedAt(
  QuillController controller,
  int targetOffset,
  String embedType,
  String blockId,
) {
  if (targetOffset < 0) return false;
  var offset = 0;
  for (final operation in NoteQuillDocumentCodec.canonicalDeltaJson(controller.document)) {
    if (operation is! Map) continue;
    final insert = operation['insert'];
    if (insert is String) {
      if (targetOffset >= offset && targetOffset < offset + insert.length) {
        return false;
      }
      offset += insert.length;
      continue;
    }
    if (insert is Map) {
      if (offset == targetOffset) {
        final custom = NoteQuillDocumentCodec.normalizeCustom(insert);
        if (custom == null || custom['type']?.toString() != embedType) {
          return false;
        }
        final payload = NoteQuillDocumentCodec.decodeEmbedPayload(
          embedType,
          custom['data']?.toString() ?? '',
        );
        return payload?.id == blockId;
      }
      offset++;
    }
  }
  return false;
}

Future<void> _confirmDelete(
  BuildContext context, {
  required QuillController controller,
  required NoteBlock block,
  required String embedType,
  required int embedOffset,
  NoteQuillEmbedAction? onDelete,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final preferenceKey = 'observant_confirm_delete_${embedType}_v1';
  final shouldConfirm = prefs.getBool(preferenceKey) ?? true;
  if (!context.mounted) return;

  if (shouldConfirm) {
    final isArabic = Localizations.maybeLocaleOf(context)?.languageCode == 'ar';
    var dontAskAgain = false;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setState) => AlertDialog(
          title: const Text('حذف العنصر؟'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('سيُحذف هذا العنصر من الصفحة.'),
              const SizedBox(height: 8),
              CheckboxListTile(
                value: dontAskAgain,
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(isArabic ? 'عدم إظهار التأكيد مرة أخرى' : 'Do not ask again'),
                onChanged: (value) => setState(() => dontAskAgain = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(isArabic ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(isArabic ? 'حذف' : 'Delete'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true || !context.mounted) return;
    if (dontAskAgain) await prefs.setBool(preferenceKey, false);
  }

  if (context.mounted) {
    await _deleteEmbed(
      controller: controller,
      block: block,
      embedType: embedType,
      embedOffset: embedOffset,
      onDelete: onDelete,
    );
  }
}

class _NoteTableEmbed extends StatefulWidget {
  const _NoteTableEmbed({
    required this.block,
    required this.controller,
    required this.embedOffset,
    required this.readOnly,
    this.onEditSource,
    this.onCellFocusChanged,
    this.onRegisterPendingFlush,
    this.onRegisterPointerInteraction,
    this.autoFocus = false,
    this.onAutoFocusConsumed,
    this.textDirection,
  });

  final NoteBlock block;
  final QuillController controller;
  final int embedOffset;
  final bool readOnly;
  final NoteTableCellSourceAction? onEditSource;
  final NoteTableCellFocusCallback? onCellFocusChanged;
  final NoteTablePendingFlushRegistration? onRegisterPendingFlush;
  final NoteTablePointerInteractionRegistration? onRegisterPointerInteraction;
  final bool autoFocus;
  final ValueChanged<String>? onAutoFocusConsumed;
  final TextDirection? textDirection;

  @override
  State<_NoteTableEmbed> createState() => _NoteTableEmbedState();
}

/// The table keeps a single active TextField, while its remaining cells are
/// rendered as ordinary text. The table owns the keyboard navigation, cell
/// selection and structural actions so they cannot accidentally target the
/// Quill caret outside the embed.
class _NoteTableEmbedState extends State<_NoteTableEmbed> {
  late List<List<String>> _rows;
  late List<String> _alignments;
  List<List<String>> _persistedRows = <List<String>>[];
  List<String> _persistedAlignments = <String>[];
  bool _hasHeader = false;
  bool _persistedHasHeader = false;
  String _persistedDirection = '';
  bool _hasPersistedDirectionMetadata = false;
  TextEditingController? _cellController;

  TextEditingController get _cellEditingController =>
      _cellController ??= TextEditingController();
  final FocusNode _cellFocusNode = FocusNode(debugLabel: 'Observant table active cell');
  final GlobalKey _activeCellEditorKey = GlobalKey();
  final GlobalKey _tableGridKey = GlobalKey();
  final Map<String, GlobalKey> _cellHitKeys = <String, GlobalKey>{};
  final List<GlobalKey> _rowAnchorKeys = <GlobalKey>[];
  final Map<String, GlobalKey> _tableControlKeys = <String, GlobalKey>{};
  final Map<String, VoidCallback> _tableControlActions = <String, VoidCallback>{};
  Timer? _persistTimer;
  Timer? _activeCellLongPressTimer;
  int? _activeCellLongPressPointer;
  Offset? _activeCellLongPressOrigin;
  int? _selectedRow;
  int? _selectedColumn;
  bool _reportedCellFocus = false;
  bool _tableContextMenuOpen = false;
  int? _reportedFocusRow;
  int? _reportedFocusColumn;
  bool _autoFocusScheduled = false;
  bool _autoFocusPerformed = false;
  String _lastCellText = '';
  List<double> _rowInsertionOffsets = <double>[];
  double _tableGridHeight = 0;
  TextDirection _inheritedTextDirection = TextDirection.ltr;
  String? _lastLoggedTableGeometryFingerprint;

  bool get _isArabic =>
      Localizations.maybeLocaleOf(context)?.languageCode == 'ar';

  TextDirection get _tableDirection {
    final stored = widget.block.data['table_direction']?.toString().toLowerCase();
    if (stored == 'rtl') return TextDirection.rtl;
    if (stored == 'ltr') return TextDirection.ltr;
    return widget.textDirection ?? _inheritedTextDirection;
  }

  @override
  void initState() {
    super.initState();
    // Inherited Directionality is read in didChangeDependencies, never initState.
    _inheritedTextDirection = widget.textDirection ?? TextDirection.ltr;
    _rows = NoteTableModel.normalize(widget.block.data['table_rows']);
    _alignments = _normalizeAlignments(widget.block.data['table_alignments'], _rows.first.length);
    _hasHeader = widget.block.data['table_has_header'] == true;
    _persistedRows = _copyRows(_rows);
    _persistedAlignments = List<String>.of(_alignments);
    _persistedHasHeader = _hasHeader;
    final storedDirection = widget.block.data['table_direction']?.toString().toLowerCase();
    _hasPersistedDirectionMetadata =
        storedDirection == 'rtl' || storedDirection == 'ltr';
    // An omitted direction inherits the effective table direction. Keep it
    // as the comparison baseline, but remember that the metadata is absent:
    // focus-only updates must not write, while an explicit flush still stores it.
    _persistedDirection = _hasPersistedDirectionMetadata
        ? storedDirection!
        : _tableDirection.name;
    _lastCellText = _rows.first.first;
    _ensureRowAnchorKeys();
    NoteTableDiagnostics.log(
      'table.lifecycle.init',
      tableId: widget.block.id,
      details: {
        'rows': _rows.length,
        'columns': _rows.first.length,
        'readOnly': widget.readOnly,
        'direction': _tableDirection.name,
      },
    );
    _cellFocusNode.addListener(_handleCellFocusChanged);
    widget.onRegisterPendingFlush?.call(widget.block.id, _flushPendingEdits);
    widget.onRegisterPointerInteraction?.call(
      widget.block.id,
      _handlePointerInteraction,
    );
    _scheduleAutoFocusIfRequested();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final inheritedDirection = Directionality.of(context);
    if (_inheritedTextDirection != inheritedDirection) {
      _inheritedTextDirection = inheritedDirection;
      if (!_hasPersistedDirectionMetadata && widget.textDirection == null) {
        _persistedDirection = inheritedDirection.name;
      }
    }
  }

  @override
  void didUpdateWidget(covariant _NoteTableEmbed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.id != widget.block.id) {
      _autoFocusPerformed = false;
      oldWidget.onRegisterPendingFlush?.call(oldWidget.block.id, null);
      widget.onRegisterPendingFlush?.call(widget.block.id, _flushPendingEdits);
    } else if (oldWidget.onRegisterPendingFlush != widget.onRegisterPendingFlush) {
      oldWidget.onRegisterPendingFlush?.call(oldWidget.block.id, null);
      widget.onRegisterPendingFlush?.call(widget.block.id, _flushPendingEdits);
    }
    if (oldWidget.block.id != widget.block.id ||
        oldWidget.onRegisterPointerInteraction !=
            widget.onRegisterPointerInteraction) {
      oldWidget.onRegisterPointerInteraction?.call(oldWidget.block.id, null);
      widget.onRegisterPointerInteraction?.call(
        widget.block.id,
        _handlePointerInteraction,
      );
    }

    if (!oldWidget.autoFocus && widget.autoFocus) {
      _autoFocusPerformed = false;
      _scheduleAutoFocusIfRequested();
    }
    if (!oldWidget.readOnly && widget.readOnly) {
      _flushPendingEdits();
      _cellFocusNode.unfocus();
      _reportCellFocus(false);
    }

    final incomingRows = NoteTableModel.normalize(widget.block.data['table_rows']);
    if (!_sameRows(incomingRows, _persistedRows)) {
      _rows = incomingRows;
      _persistedRows = _copyRows(incomingRows);
      _selectedRow = _selectedRow?.clamp(0, _rows.length - 1).toInt();
      _selectedColumn = _selectedColumn?.clamp(0, _rows.first.length - 1).toInt();
      _syncActiveCellValue();
      _ensureRowAnchorKeys();
      _rowInsertionOffsets = <double>[];
      _tableGridHeight = 0;
    }

    final incomingAlignments = _normalizeAlignments(
      widget.block.data['table_alignments'],
      _rows.first.length,
    );
    if (!_sameStrings(incomingAlignments, _persistedAlignments)) {
      _alignments = incomingAlignments;
      _persistedAlignments = List<String>.of(incomingAlignments);
    }
    final incomingHasHeader = widget.block.data['table_has_header'] == true;
    if (incomingHasHeader != _persistedHasHeader) {
      _hasHeader = incomingHasHeader;
      _persistedHasHeader = incomingHasHeader;
    }
    final storedDirection = widget.block.data['table_direction']?.toString().toLowerCase();
    _hasPersistedDirectionMetadata =
        storedDirection == 'rtl' || storedDirection == 'ltr';
    // Match initState so a focus-only rebuild is not mistaken for an edit.
    _persistedDirection = _hasPersistedDirectionMetadata
        ? storedDirection!
        : _tableDirection.name;
    _scheduleAutoFocusIfRequested();
  }

  static List<List<String>> _copyRows(List<List<String>> rows) =>
      rows.map((row) => List<String>.of(row)).toList(growable: true);

  static bool _sameRows(List<List<String>> a, List<List<String>> b) {
    if (a.length != b.length) return false;
    for (var row = 0; row < a.length; row++) {
      if (a[row].length != b[row].length) return false;
      for (var column = 0; column < a[row].length; column++) {
        if (a[row][column] != b[row][column]) return false;
      }
    }
    return true;
  }

  static List<String> _normalizeAlignments(Object? raw, int columns) =>
      List<String>.generate(columns, (index) {
        final value = raw is List && index < raw.length
            ? raw[index]?.toString().toLowerCase()
            : '';
        return const {'left', 'center', 'right'}.contains(value) ? value! : '';
      }, growable: true);

  static bool _sameStrings(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }

  void _ensureRowAnchorKeys() {
    while (_rowAnchorKeys.length < _rows.length) {
      _rowAnchorKeys.add(GlobalKey(debugLabel: 'Observant table row anchor'));
    }
    if (_rowAnchorKeys.length > _rows.length) {
      _rowAnchorKeys.removeRange(_rows.length, _rowAnchorKeys.length);
    }
  }

  void _scheduleAutoFocusIfRequested() {
    if (!widget.autoFocus ||
        widget.readOnly ||
        _autoFocusPerformed ||
        _autoFocusScheduled) {
      return;
    }
    _autoFocusScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoFocusScheduled = false;
      if (!mounted || !widget.autoFocus || widget.readOnly || _autoFocusPerformed) {
        return;
      }
      _autoFocusPerformed = true;
      widget.onAutoFocusConsumed?.call(widget.block.id);
      _activateCell(0, 0);
    });
  }

  @override
  void dispose() {
    _cancelActiveCellLongPressTracking();
    // The host editor calls the registered flush before snapshot/disposal. This
    // final synchronous flush is a second safety net for direct widget removal.
    _flushPendingEdits();
    widget.onRegisterPendingFlush?.call(widget.block.id, null);
    widget.onRegisterPointerInteraction?.call(widget.block.id, null);
    _cellFocusNode.removeListener(_handleCellFocusChanged);
    if (_reportedCellFocus) {
      final callback = widget.onCellFocusChanged;
      final tableId = widget.block.id;
      _reportedCellFocus = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        callback?.call(tableId, false);
      });
    }
    _cellController?.dispose();
    _cellFocusNode.dispose();
    super.dispose();
  }

  bool _flushPendingEdits() {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (widget.readOnly) {
      NoteTableDiagnostics.log(
        'table.persist.flush_skipped',
        tableId: widget.block.id,
        details: {'reason': 'read_only'},
      );
      return true;
    }
    final persisted = _persistRows(force: true);
    NoteTableDiagnostics.log(
      'table.persist.flush_result',
      tableId: widget.block.id,
      details: {
        'persisted': persisted,
        'selectedRow': _selectedRow,
        'selectedColumn': _selectedColumn,
      },
    );
    return persisted;
  }

  void _reportCellFocus(bool hasFocus) {
    final row = hasFocus ? _selectedRow : null;
    final column = hasFocus ? _selectedColumn : null;
    if (_reportedCellFocus == hasFocus &&
        (!hasFocus || (_reportedFocusRow == row && _reportedFocusColumn == column))) {
      NoteTableDiagnostics.log(
        'table.focus.report_unchanged',
        tableId: widget.block.id,
        details: {'hasFocus': hasFocus, 'row': row, 'column': column},
      );
      return;
    }
    NoteTableDiagnostics.log(
      'table.focus.report',
      tableId: widget.block.id,
      details: {'hasFocus': hasFocus, 'row': row, 'column': column},
    );
    _reportedCellFocus = hasFocus;
    _reportedFocusRow = row;
    _reportedFocusColumn = column;
    widget.onCellFocusChanged?.call(
      widget.block.id,
      hasFocus,
      row: row,
      column: column,
    );
  }

  void _handleCellFocusChanged() {
    final hasFocus = _cellFocusNode.hasFocus;
    NoteTableDiagnostics.log(
      'table.focus.node_changed',
      tableId: widget.block.id,
      details: {
        'hasFocus': hasFocus,
        'selectedRow': _selectedRow,
        'selectedColumn': _selectedColumn,
      },
    );
    _reportCellFocus(hasFocus);
    if (!hasFocus) {
      if (mounted && (_selectedRow != null || _selectedColumn != null)) {
        setState(() {
          _selectedRow = null;
          _selectedColumn = null;
        });
      }
      _persistRows();
    }
  }

  void _syncActiveCellValue() {
    final row = _selectedRow;
    final column = _selectedColumn;
    if (row == null || column == null ||
        row < 0 || row >= _rows.length ||
        column < 0 || column >= _rows[row].length) {
      return;
    }
    final nextText = _rows[row][column];
    if (_cellEditingController.text == nextText) return;
    _cellEditingController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
    _lastCellText = nextText;
  }

  GlobalKey _cellHitKey(int row, int column) =>
      _cellHitKeys.putIfAbsent(
        '$row:$column',
        () => GlobalKey(debugLabel: 'Observant table cell $row:$column'),
      );

  String? _diagnosticRenderConstraints(RenderBox? renderBox) {
    if (renderBox == null) return null;
    try {
      return renderBox.constraints.toString();
    } catch (error) {
      return 'unavailable:${error.runtimeType}';
    }
  }

  Map<String, Object?> _diagnosticRect(Rect? rect) {
    if (rect == null) return <String, Object?>{'available': false};
    return <String, Object?>{
      'available': true,
      'left': rect.left,
      'top': rect.top,
      'right': rect.right,
      'bottom': rect.bottom,
      'width': rect.width,
      'height': rect.height,
    };
  }

  List<Map<String, Object?>> _diagnosticRowAnchorSizes() {
    final snapshots = <Map<String, Object?>>[];
    for (var row = 0; row < _rowAnchorKeys.length; row++) {
      final rowContext = _rowAnchorKeys[row].currentContext;
      final renderObject = rowContext?.findRenderObject();
      final RenderBox? rowBox =
          renderObject is RenderBox ? renderObject : null;
      Size? rowSize;
      Rect? rowGlobalRect;
      if (rowBox != null) {
        if (rowBox.hasSize) rowSize = rowBox.size;
        if (rowBox.attached && rowBox.hasSize) {
          rowGlobalRect = rowBox.localToGlobal(Offset.zero) & rowBox.size;
        }
      }
      snapshots.add(<String, Object?>{
        'row': row,
        'hasContext': rowContext != null,
        'renderType': renderObject?.runtimeType.toString() ?? 'null',
        'attached': rowBox?.attached ?? false,
        'hasSize': rowBox?.hasSize ?? false,
        'width': rowSize?.width,
        'height': rowSize?.height,
        'sizeIsEmpty': rowSize?.isEmpty,
        'renderConstraints': _diagnosticRenderConstraints(rowBox),
        'globalRect': _diagnosticRect(rowGlobalRect),
      });
    }
    return snapshots;
  }

  void _scheduleTableGeometrySnapshot({
    required BoxConstraints layoutConstraints,
    required double availableWidth,
    required double computedTableWidth,
    required double contentWidth,
    required double computedColumnWidth,
    required int columnCount,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final renderObject = _tableGridKey.currentContext?.findRenderObject();
      final RenderBox? tableBox =
          renderObject is RenderBox ? renderObject : null;
      Size? actualSize;
      Rect? globalRect;
      if (tableBox != null) {
        if (tableBox.hasSize) actualSize = tableBox.size;
        if (tableBox.attached && tableBox.hasSize) {
          globalRect = tableBox.localToGlobal(Offset.zero) & tableBox.size;
        }
      }
      final rowAnchors = _diagnosticRowAnchorSizes();
      final fingerprint = <String>[
        layoutConstraints.toString(),
        availableWidth.toStringAsFixed(2),
        computedTableWidth.toStringAsFixed(2),
        contentWidth.toStringAsFixed(2),
        computedColumnWidth.toStringAsFixed(2),
        columnCount.toString(),
        renderObject?.runtimeType.toString() ?? 'null',
        (tableBox?.attached ?? false).toString(),
        (tableBox?.hasSize ?? false).toString(),
        actualSize?.width.toStringAsFixed(2) ?? 'no-width',
        actualSize?.height.toStringAsFixed(2) ?? 'no-height',
        globalRect?.left.toStringAsFixed(2) ?? 'no-left',
        globalRect?.top.toStringAsFixed(2) ?? 'no-top',
        for (final anchor in rowAnchors)
          '${anchor['row']}:${anchor['width']}:${anchor['height']}:${anchor['attached']}:${anchor['hasSize']}',
      ].join('|');
      if (fingerprint == _lastLoggedTableGeometryFingerprint) return;
      _lastLoggedTableGeometryFingerprint = fingerprint;

      NoteTableDiagnostics.log(
        'table.layout.snapshot',
        tableId: widget.block.id,
        details: {
          'renderType': renderObject?.runtimeType.toString() ?? 'null',
          'attached': tableBox?.attached ?? false,
          'hasSize': tableBox?.hasSize ?? false,
          'sizeIsEmpty': actualSize?.isEmpty,
          'tableWidth': actualSize?.width,
          'tableHeight': actualSize?.height,
          'globalRect': _diagnosticRect(globalRect),
          'renderConstraints': _diagnosticRenderConstraints(tableBox),
          'layoutConstraints': layoutConstraints.toString(),
          'availableWidth': availableWidth,
          'computedTableWidth': computedTableWidth,
          'contentWidth': contentWidth,
          'computedColumnWidth': computedColumnWidth,
          'rowCount': _rows.length,
          'columnCount': columnCount,
          'rowAnchorCount': _rowAnchorKeys.length,
          'rowAnchorSizes': rowAnchors,
          'rowInsertionOffsets': List<double>.of(_rowInsertionOffsets),
          'tableGridHeightMemo': _tableGridHeight,
          'geometryFingerprint': fingerprint,
        },
      );
    });
  }

  bool _handlePointerInteraction(
    int traceId,
    Offset globalPosition, {
    required bool longPress,
    required bool activateCell,
  }) {
    if (!mounted || widget.readOnly || _rows.isEmpty || _rows.first.isEmpty) {
      NoteTableDiagnostics.log(
        'table.pointer.rejected',
        tableId: widget.block.id,
        traceId: traceId,
        details: {
          'reason': !mounted
              ? 'not_mounted'
              : widget.readOnly
                  ? 'read_only'
                  : 'empty_rows_or_columns',
          'mounted': mounted,
          'readOnly': widget.readOnly,
          'rows': _rows.length,
          'columns': _rows.isEmpty ? 0 : _rows.first.length,
        },
      );
      return false;
    }

    // Controls are also children of a Quill embed, so their own InkWell or
    // IconButton may not be the pointer hit target. Resolve them by their
    // measured global render bounds and invoke their existing model actions.
    if (_handleControlPointerInteraction(
      globalPosition,
      activate: activateCell && !longPress,
      traceId: traceId,
    )) {
      NoteTableDiagnostics.log(
        'table.pointer.control_hit',
        tableId: widget.block.id,
        traceId: traceId,
        details: {'activate': activateCell && !longPress},
      );
      return true;
    }

    // Quill's RenderEmbedProxy can own the gesture hit-test path for a whole
    // WidgetSpan. Resolve the cell from the actual Table RenderBox and the
    // measured row anchors. Child InkWells are not reliable hit-test targets
    // inside this embed, so cell selection is routed through QuillEditorConfig.
    final tableContext = _tableGridKey.currentContext;
    final tableRenderObject = tableContext?.findRenderObject();
    final RenderBox? tableObject =
        tableRenderObject is RenderBox ? tableRenderObject : null;
    Size? tableSize;
    Rect? tableGlobalRect;
    if (tableObject != null) {
      if (tableObject.hasSize) tableSize = tableObject.size;
      if (tableObject.attached && tableObject.hasSize) {
        tableGlobalRect =
            tableObject.localToGlobal(Offset.zero) & tableObject.size;
      }
    }
    final tableSizeIsEmpty = tableSize == null || tableSize.isEmpty;
    if (tableObject == null ||
        !tableObject.attached ||
        !tableObject.hasSize ||
        tableSizeIsEmpty) {
      NoteTableDiagnostics.log(
        'table.pointer.rejected',
        tableId: widget.block.id,
        traceId: traceId,
        details: {
          'reason': 'table_render_box_unavailable',
          'hasContext': tableContext != null,
          'renderType': tableRenderObject?.runtimeType.toString() ?? 'null',
          'attached': tableObject?.attached ?? false,
          'hasSize': tableObject?.hasSize ?? false,
          'sizeIsEmpty': tableSizeIsEmpty,
          'tableWidth': tableSize?.width,
          'tableHeight': tableSize?.height,
          'globalRect': _diagnosticRect(tableGlobalRect),
          'renderConstraints': _diagnosticRenderConstraints(tableObject),
          'globalX': globalPosition.dx,
          'globalY': globalPosition.dy,
          'rowCount': _rows.length,
          'columnCount': _rows.first.length,
          'rowAnchorSizes': _diagnosticRowAnchorSizes(),
          'rowInsertionOffsets': List<double>.of(_rowInsertionOffsets),
          'layoutSnapshotFingerprint': _lastLoggedTableGeometryFingerprint,
        },
      );
      return false;
    }

    final tableLocalPosition = tableObject.globalToLocal(globalPosition);
    final tableBounds = Offset.zero & tableObject.size;
    if (!tableBounds.inflate(1.0).contains(tableLocalPosition)) {
      NoteTableDiagnostics.log(
        'table.pointer.rejected',
        tableId: widget.block.id,
        traceId: traceId,
        details: {
          'reason': 'outside_table_bounds',
          'globalX': globalPosition.dx,
          'globalY': globalPosition.dy,
          'localX': tableLocalPosition.dx,
          'localY': tableLocalPosition.dy,
          'tableWidth': tableObject.size.width,
          'tableHeight': tableObject.size.height,
          'globalRect': _diagnosticRect(tableGlobalRect),
          'renderConstraints': _diagnosticRenderConstraints(tableObject),
          'rowCount': _rows.length,
          'columnCount': _rows.first.length,
        },
      );
      return false;
    }

    final columnCount = _rows.first.length;
    final columnWidth = tableObject.size.width / columnCount;
    if (!columnWidth.isFinite || columnWidth <= 0) {
      NoteTableDiagnostics.log(
        'table.pointer.rejected',
        tableId: widget.block.id,
        traceId: traceId,
        details: {
          'reason': 'invalid_column_geometry',
          'columnWidth': columnWidth,
          'tableWidth': tableObject.size.width,
          'columnCount': columnCount,
        },
      );
      return false;
    }
    final physicalColumn = (tableLocalPosition.dx / columnWidth)
        .floor()
        .clamp(0, columnCount - 1)
        .toInt();
    final hitColumn = _tableDirection == TextDirection.rtl
        ? columnCount - 1 - physicalColumn
        : physicalColumn;

    int? hitRow;
    var rowResolution = 'unresolved';
    var attachedRowAnchors = 0;
    var hitRowTop = tableObject.localToGlobal(Offset.zero).dy;
    var hitRowHeight = tableObject.size.height / _rows.length;

    // Each row anchor is attached to its first cell and stretched to the
    // TableRow's actual height, including wrapped/multiline cell contents.
    for (var row = 0; row < _rows.length && row < _rowAnchorKeys.length; row++) {
      final rowObject =
          _rowAnchorKeys[row].currentContext?.findRenderObject();
      if (rowObject is! RenderBox ||
          !rowObject.attached ||
          !rowObject.hasSize ||
          rowObject.size.isEmpty) {
        continue;
      }
      attachedRowAnchors++;
      final rowTop = rowObject.localToGlobal(Offset.zero).dy;
      final rowBottom = rowTop + rowObject.size.height;
      if (globalPosition.dy >= rowTop - 1.0 &&
          globalPosition.dy <= rowBottom + 1.0) {
        hitRow = row;
        rowResolution = 'row_anchor';
        hitRowTop = rowTop;
        hitRowHeight = rowObject.size.height;
        break;
      }
    }

    // Row anchors can be temporarily unavailable during the first layout or
    // while a structural edit rebuilds the Table. Use measured insertion
    // boundaries first, then a proportional fallback for that one frame.
    if (hitRow == null) {
      final localY = tableLocalPosition.dy
          .clamp(0.0, tableObject.size.height)
          .toDouble();
      if (_rowInsertionOffsets.length == _rows.length - 1) {
        rowResolution = 'insertion_offsets';
        var row = 0;
        while (row < _rowInsertionOffsets.length &&
            localY > _rowInsertionOffsets[row]) {
          row++;
        }
        hitRow = row.clamp(0, _rows.length - 1).toInt();
        final rowTopOffset =
            hitRow == 0 ? 0.0 : _rowInsertionOffsets[hitRow - 1];
        final rowBottomOffset = hitRow == _rows.length - 1
            ? tableObject.size.height
            : _rowInsertionOffsets[hitRow];
        hitRowTop = tableObject.localToGlobal(Offset(0, rowTopOffset)).dy;
        hitRowHeight = math.max(1.0, rowBottomOffset - rowTopOffset);
      } else {
        rowResolution = 'proportional_fallback';
        final estimatedRowHeight = tableObject.size.height / _rows.length;
        hitRow = (localY / estimatedRowHeight)
            .floor()
            .clamp(0, _rows.length - 1)
            .toInt();
        hitRowTop = tableObject.localToGlobal(
          Offset(0, estimatedRowHeight * hitRow),
        ).dy;
        hitRowHeight = estimatedRowHeight;
      }
    }

    // Every path above resolves hitRow: measured anchor, insertion boundary,
    // or the final proportional fallback. Keep this non-null assertion out of
    // the hot path and report which geometry strategy was used instead.
    final resolvedRow = hitRow;
    NoteTableDiagnostics.log(
      'table.pointer.cell_hit',
      tableId: widget.block.id,
      traceId: traceId,
      details: {
        'row': resolvedRow,
        'column': hitColumn,
        'physicalColumn': physicalColumn,
        'rowResolution': rowResolution,
        'attachedRowAnchors': attachedRowAnchors,
        'anchorCount': _rowAnchorKeys.length,
        'insertionOffsetCount': _rowInsertionOffsets.length,
        'longPress': longPress,
        'activateCell': activateCell,
        'localX': tableLocalPosition.dx,
        'localY': tableLocalPosition.dy,
        'tableWidth': tableObject.size.width,
        'tableHeight': tableObject.size.height,
        'globalRect': _diagnosticRect(tableGlobalRect),
        'renderConstraints': _diagnosticRenderConstraints(tableObject),
        'rowCount': _rows.length,
        'columnCount': columnCount,
        'rowAnchorSizes': _diagnosticRowAnchorSizes(),
        'columnWidth': columnWidth,
      },
    );

    final localCellPosition = Offset(
      (tableLocalPosition.dx - physicalColumn * columnWidth)
          .clamp(0.0, columnWidth)
          .toDouble(),
      (globalPosition.dy - hitRowTop)
          .clamp(0.0, hitRowHeight)
          .toDouble(),
    );
    final hitCellWidth = columnWidth;

    if (longPress) {
      NoteTableDiagnostics.log(
        'table.pointer.long_press_menu',
        tableId: widget.block.id,
        traceId: traceId,
        details: {'row': resolvedRow, 'column': hitColumn},
      );
      // The table's long-press contract is consistent for both inactive and
      // active cells: show the row/column operation sheet for the exact cell.
      unawaited(_showTableContextMenu(resolvedRow, hitColumn));
      return true;
    }

    if (activateCell) {
      NoteTableDiagnostics.log(
        'table.pointer.activate_requested',
        tableId: widget.block.id,
        traceId: traceId,
        details: {'row': resolvedRow, 'column': hitColumn},
      );
      final cellText = _rows[resolvedRow][hitColumn];
      final baseTextStyle = Theme.of(context).textTheme.bodyMedium ??
          const TextStyle(fontSize: 14);
      final textStyle = _hasHeader && resolvedRow == 0
          ? baseTextStyle.copyWith(fontWeight: FontWeight.w700)
          : baseTextStyle;
      final caretOffset = _caretOffsetForTap(
        text: cellText,
        style: textStyle,
        textAlign: _cellTextAlign(hitColumn),
        cellWidth: hitCellWidth,
        localPosition: localCellPosition,
      );
      NoteTableDiagnostics.log(
        'table.pointer.caret_resolved',
        tableId: widget.block.id,
        traceId: traceId,
        details: {
          'row': resolvedRow,
          'column': hitColumn,
          'caretOffset': caretOffset,
          'cellLength': cellText.length,
        },
      );
      _activateCell(resolvedRow, hitColumn, caretOffset: caretOffset);
    }
    return true;
  }

  void _handleActiveCellPointerDown(
    PointerDownEvent event,
    int row,
    int column,
  ) {
    NoteTableDiagnostics.log(
      'table.active_pointer.down',
      tableId: widget.block.id,
      details: {
        'row': row,
        'column': column,
        'pointer': event.pointer,
        'selectedRow': _selectedRow,
        'selectedColumn': _selectedColumn,
      },
    );
    _cancelActiveCellLongPressTracking();
    _activeCellLongPressPointer = event.pointer;
    _activeCellLongPressOrigin = event.position;
    _activeCellLongPressTimer = Timer(kLongPressTimeout, () {
      if (!mounted ||
          _activeCellLongPressPointer != event.pointer ||
          _selectedRow != row ||
          _selectedColumn != column) {
        NoteTableDiagnostics.log(
          'table.active_pointer.long_press_cancelled',
          tableId: widget.block.id,
          details: {
            'mounted': mounted,
            'pointerMatches': _activeCellLongPressPointer == event.pointer,
            'rowMatches': _selectedRow == row,
            'columnMatches': _selectedColumn == column,
          },
        );
        return;
      }
      NoteTableDiagnostics.log(
        'table.active_pointer.long_press_fired',
        tableId: widget.block.id,
        details: {'row': row, 'column': column, 'pointer': event.pointer},
      );
      _activeCellLongPressTimer = null;
      // EditableText owns the long-press recognizer while a cell is active.
      // Observe the raw pointer sequence so active cells still expose the
      // same table action sheet as inactive cells.
      _cellFocusNode.unfocus();
      unawaited(_showTableContextMenu(row, column));
    });
  }

  void _handleActiveCellPointerMove(PointerMoveEvent event) {
    if (_activeCellLongPressPointer != event.pointer) return;
    final origin = _activeCellLongPressOrigin;
    if (origin != null && (event.position - origin).distance > kTouchSlop) {
      NoteTableDiagnostics.log(
        'table.active_pointer.long_press_moved_outside_slop',
        tableId: widget.block.id,
        details: {
          'pointer': event.pointer,
          'distance': (event.position - origin).distance,
        },
      );
      _cancelActiveCellLongPressTracking();
    }
  }

  void _handleActiveCellPointerEnd(PointerEvent event) {
    if (_activeCellLongPressPointer == event.pointer) {
      NoteTableDiagnostics.log(
        'table.active_pointer.end',
        tableId: widget.block.id,
        details: {'pointer': event.pointer, 'eventType': event.runtimeType.toString()},
      );
      _cancelActiveCellLongPressTracking();
    }
  }

  void _cancelActiveCellLongPressTracking() {
    _activeCellLongPressTimer?.cancel();
    _activeCellLongPressTimer = null;
    _activeCellLongPressPointer = null;
    _activeCellLongPressOrigin = null;
  }

  void _activateCell(int row, int column, {int? caretOffset}) {
    _cancelActiveCellLongPressTracking();
    if (widget.readOnly ||
        row < 0 || row >= _rows.length ||
        column < 0 || column >= _rows[row].length) {
      NoteTableDiagnostics.log(
        'table.cell.activation_rejected',
        tableId: widget.block.id,
        details: {
          'reason': widget.readOnly ? 'read_only' : 'index_out_of_range',
          'row': row,
          'column': column,
          'rowCount': _rows.length,
          'columnCount': _rows.isEmpty ? 0 : _rows.first.length,
        },
      );
      return;
    }

    final editSource = widget.onEditSource;
    if (editSource != null) {
      _persistTimer?.cancel();
      _flushPendingEdits();
      editSource(widget.block, row, column);
      return;
    }

    _persistTimer?.cancel();
    _persistRows();
    final nextText = _rows[row][column];
    final offset = (caretOffset ?? nextText.length).clamp(0, nextText.length).toInt();
    NoteTableDiagnostics.log(
      'table.cell.activation_started',
      tableId: widget.block.id,
      details: {
        'row': row,
        'column': column,
        'previousRow': _selectedRow,
        'previousColumn': _selectedColumn,
        'caretOffset': offset,
        'cellLength': nextText.length,
        'focusBefore': _cellFocusNode.hasFocus,
      },
    );
    setState(() {
      _selectedRow = row;
      _selectedColumn = column;
      _cellEditingController.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: offset),
      );
      _lastCellText = nextText;
    });
    _reportCellFocus(_cellFocusNode.hasFocus);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.readOnly) {
        _cellFocusNode.requestFocus();
        NoteTableDiagnostics.log(
          'table.cell.focus_requested',
          tableId: widget.block.id,
          details: {
            'row': _selectedRow,
            'column': _selectedColumn,
            'hasFocusAfterRequest': _cellFocusNode.hasFocus,
          },
        );
      } else {
        NoteTableDiagnostics.log(
          'table.cell.focus_request_skipped',
          tableId: widget.block.id,
          details: {'mounted': mounted, 'readOnly': widget.readOnly},
        );
      }
    });
  }

  int _caretOffsetForTap({
    required String text,
    required TextStyle style,
    required TextAlign textAlign,
    required double cellWidth,
    required Offset localPosition,
  }) {
    if (text.isEmpty) return 0;
    final direction = resolveNoteTextDirection(text, fallback: _tableDirection);
    final maxWidth = math.max(1.0, cellWidth - 18.0);
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textAlign: textAlign,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: maxWidth);
    final position = painter.getPositionForOffset(Offset(
      (localPosition.dx - 9).clamp(0.0, maxWidth),
      math.max(0.0, localPosition.dy - 10),
    ));
    painter.dispose();
    return position.offset.clamp(0, text.length).toInt();
  }

  void _onCellChanged(String value) {
    final row = _selectedRow;
    final column = _selectedColumn;
    if (row == null || column == null || widget.readOnly) {
      NoteTableDiagnostics.log(
        'table.edit.change_ignored',
        tableId: widget.block.id,
        details: {
          'reason': widget.readOnly ? 'read_only' : 'no_selected_cell',
          'newLength': value.length,
        },
      );
      return;
    }
    if (row >= _rows.length || column >= _rows[row].length) {
      NoteTableDiagnostics.log(
        'table.edit.change_ignored',
        tableId: widget.block.id,
        details: {'reason': 'selection_out_of_range', 'row': row, 'column': column},
      );
      return;
    }
    NoteTableDiagnostics.log(
      'table.edit.changed',
      tableId: widget.block.id,
      details: {
        'row': row,
        'column': column,
        'newLength': value.length,
        'caret': _cellEditingController.selection.extentOffset,
        'focusNodeHasFocus': _cellFocusNode.hasFocus,
      },
    );

    var nextText = value;
    final editingValue = _cellEditingController.value;
    final caret = editingValue.selection.extentOffset;
    final composing = editingValue.composing;
    final isComposing = composing.isValid && !composing.isCollapsed;
    final selectionIsCollapsed = editingValue.selection.isValid &&
        editingValue.selection.isCollapsed;
    final edit = isComposing || !selectionIsCollapsed
        ? null
        : NotePairedCharacterBehavior.detect(
            previousText: _lastCellText,
            currentText: value,
            caretOffset: caret,
            isCodeContext: false,
          );

    if (edit != null) {
      switch (edit.kind) {
        case NotePairedCharacterEditKind.insertClosing:
        case NotePairedCharacterEditKind.wrapSelection:
          nextText = value.replaceRange(edit.editOffset, edit.editOffset, edit.insertedText);
          break;
        case NotePairedCharacterEditKind.skipExistingClosing:
        case NotePairedCharacterEditKind.deleteMatchingPair:
          nextText = value.replaceRange(edit.editOffset, edit.editOffset + 1, '');
          break;
      }
      _cellEditingController.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(
          offset: edit.selectionOffset.clamp(0, nextText.length).toInt(),
        ),
        composing: TextRange.empty,
      );
    }

    _lastCellText = nextText;
    _rows[row][column] = nextText;
    _schedulePersist(const Duration(milliseconds: 350));
  }

  void _schedulePersist(Duration delay) {
    if (widget.readOnly) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(delay, _persistRows);
  }

  bool _persistRows({bool force = false}) {
    _persistTimer?.cancel();
    _persistTimer = null;
    if (!force && widget.readOnly) return true;
    final directionValue = _tableDirection == TextDirection.rtl ? 'rtl' : 'ltr';
    final directionMetadataNeedsFlush = force && !_hasPersistedDirectionMetadata;
    if (_sameRows(_rows, _persistedRows) &&
        _sameStrings(_alignments, _persistedAlignments) &&
        _hasHeader == _persistedHasHeader &&
        directionValue == _persistedDirection &&
        !directionMetadataNeedsFlush) {
      NoteTableDiagnostics.log(
        'table.persist.no_change',
        tableId: widget.block.id,
        details: {'force': force},
      );
      return true;
    }

    final data = Map<String, dynamic>.from(widget.block.data)
      ..['table_rows'] = _copyRows(_rows)
      ..['table_alignments'] = List<String>.of(_alignments)
      ..['table_has_header'] = _hasHeader
      ..['table_direction'] = directionValue;
    try {
      final replaced = _replaceEmbed(
        controller: widget.controller,
        block: widget.block,
        embedType: NoteQuillDocumentCodec.tableEmbedType,
        embedOffset: widget.embedOffset,
        data: data,
        selection: widget.controller.selection,
      );
      if (!replaced) {
        NoteTableDiagnostics.log(
          'table.persist.replace_failed',
          tableId: widget.block.id,
          details: {'embedOffset': widget.embedOffset},
        );
        return false;
      }
      _persistedRows = _copyRows(_rows);
      _persistedAlignments = List<String>.of(_alignments);
      _persistedHasHeader = _hasHeader;
      _persistedDirection = directionValue;
      _hasPersistedDirectionMetadata = true;
      NoteTableDiagnostics.log(
        'table.persist.success',
        tableId: widget.block.id,
        details: {
          'rows': _rows.length,
          'columns': _rows.first.length,
          'force': force,
        },
      );
      return true;
    } catch (error, stackTrace) {
      NoteTableDiagnostics.log(
        'table.persist.exception',
        tableId: widget.block.id,
        details: {'errorType': error.runtimeType.toString(), 'embedOffset': widget.embedOffset},
      );
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'Observant table editor',
        context: ErrorDescription('while persisting table cell and layout edits'),
      ));
      return false;
    }
  }

  void _applyStructure(
    List<List<String>> nextRows, {
    int? row,
    int? column,
    List<String>? alignments,
  }) {
    NoteTableDiagnostics.log(
      'table.structure.requested',
      tableId: widget.block.id,
      details: {
        'oldRows': _rows.length,
        'oldColumns': _rows.first.length,
        'requestedRows': nextRows.length,
        'requestedColumns': nextRows.isEmpty ? 0 : nextRows.first.length,
        'selectedRow': row,
        'selectedColumn': column,
      },
    );
    _cancelActiveCellLongPressTracking();
    _persistRows(force: true);
    final normalizedRows = NoteTableModel.normalize(nextRows);
    final normalizedAlignments = _normalizeAlignments(
      alignments ?? _alignments,
      normalizedRows.first.length,
    );
    if (_sameRows(normalizedRows, _rows) && _sameStrings(normalizedAlignments, _alignments)) {
      return;
    }
    setState(() {
      _rows = _copyRows(normalizedRows);
      _alignments = normalizedAlignments;
      _selectedRow = row?.clamp(0, _rows.length - 1).toInt();
      _selectedColumn = column?.clamp(0, _rows.first.length - 1).toInt();
      _syncActiveCellValue();
      _ensureRowAnchorKeys();
      _rowInsertionOffsets = <double>[];
      _tableGridHeight = 0;
    });
    _persistRows(force: true);
    if (!widget.readOnly && _selectedRow != null && _selectedColumn != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _cellFocusNode.requestFocus();
          _reportCellFocus(true);
        }
      });
    }
  }

  bool _moveLinear(int delta, {bool appendRowAtEnd = false}) {
    final row = _selectedRow;
    final column = _selectedColumn;
    if (row == null || column == null) return false;
    final columnCount = _rows.first.length;
    final currentIndex = row * columnCount + column;
    final nextIndex = currentIndex + delta;
    final totalCells = _rows.length * columnCount;
    if (nextIndex < 0) return false;
    if (nextIndex >= totalCells) {
      if (!appendRowAtEnd || _rows.length >= NoteTableModel.maxRows) return false;
      final nextRows = NoteTableModel.addRow(_rows);
      _applyStructure(nextRows, row: _rows.length, column: 0);
      return true;
    }
    _activateCell(nextIndex ~/ columnCount, nextIndex % columnCount);
    return true;
  }

  void _insertNewlineAtSelection() {
    final row = _selectedRow;
    final column = _selectedColumn;
    if (row == null || column == null || widget.readOnly) return;
    final value = _cellEditingController.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final start = selection.start.clamp(0, value.text.length).toInt();
    final end = selection.end.clamp(start, value.text.length).toInt();
    final nextText = value.text.replaceRange(start, end, '\n');
    final nextOffset = start + 1;
    _cellEditingController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextOffset),
      composing: TextRange.empty,
    );
    _rows[row][column] = nextText;
    _lastCellText = nextText;
    _schedulePersist(const Duration(milliseconds: 350));
  }

  /// Deletes text inside the active cell and consumes the key so it cannot
  /// bubble into Quill's document-level embed deletion shortcuts.
  ///
  /// The table editor is a TextField hosted inside a Quill embed. Without this
  /// boundary, Backspace/Delete at the cell caret could also be interpreted by
  /// the parent editor, removing the table embed while the cell was being edited.
  bool _deleteActiveCellText({required bool backwards}) {
    if (widget.readOnly) return true;
    final value = _cellEditingController.value;
    final text = value.text;
    final selection = value.selection;
    if (!selection.isValid) return true;

    var start = selection.start.clamp(0, text.length).toInt();
    var end = selection.end.clamp(start, text.length).toInt();
    if (selection.isCollapsed) {
      final caret = selection.extentOffset.clamp(0, text.length).toInt();
      if (backwards) {
        if (caret == 0) return true;
        final previousCharacter = text.substring(0, caret).characters.last;
        start = caret - previousCharacter.length;
        end = caret;
      } else {
        if (caret >= text.length) return true;
        final nextCharacter = text.substring(caret).characters.first;
        start = caret;
        end = caret + nextCharacter.length;
      }
    }
    if (end <= start) return true;

    final nextText = text.replaceRange(start, end, '');
    _cellEditingController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start),
      composing: TextRange.empty,
    );
    _onCellChanged(nextText);
    NoteTableDiagnostics.log(
      'table.keyboard.cell_text_deleted',
      tableId: widget.block.id,
      details: {
        'backwards': backwards,
        'start': start,
        'end': end,
        'newLength': nextText.length,
      },
    );
    return true;
  }

  KeyEventResult _handleCellKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final row = _selectedRow;
    final column = _selectedColumn;
    final key = event.logicalKey;
    if (row == null || column == null) {
      NoteTableDiagnostics.log(
        'table.keyboard.ignored',
        tableId: widget.block.id,
        details: {
          'reason': 'no_selected_cell',
          'key': key.keyLabel,
          'focusNodeHasFocus': _cellFocusNode.hasFocus,
        },
      );
      return KeyEventResult.ignored;
    }
    final shift = HardwareKeyboard.instance.isShiftPressed;
    NoteTableDiagnostics.log(
      'table.keyboard.received',
      tableId: widget.block.id,
      details: {
        'key': key.keyLabel,
        'shift': shift,
        'row': row,
        'column': column,
        'focusNodeHasFocus': _cellFocusNode.hasFocus,
        'caret': _cellEditingController.selection.extentOffset,
        'textLength': _cellEditingController.text.length,
      },
    );

    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      _deleteActiveCellText(
        backwards: key == LogicalKeyboardKey.backspace,
      );
      NoteTableDiagnostics.log(
        'table.keyboard.result',
        tableId: widget.block.id,
        details: {
          'key': key.keyLabel,
          'handled': true,
          'target': 'active_cell_text',
        },
      );
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.tab) {
      final moved = _moveLinear(shift ? -1 : 1, appendRowAtEnd: !shift);
      NoteTableDiagnostics.log(
        'table.keyboard.result',
        tableId: widget.block.id,
        details: {'key': key.keyLabel, 'handled': true, 'moved': moved},
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      if (shift) {
        _insertNewlineAtSelection();
      } else if (row < _rows.length - 1) {
        // Start at the beginning of the next row so Shift+Enter inserts a
        // newline before its existing content, matching spreadsheet-style
        // row navigation.
        _activateCell(row + 1, column, caretOffset: 0);
      }
      NoteTableDiagnostics.log(
        'table.keyboard.result',
        tableId: widget.block.id,
        details: {'key': key.keyLabel, 'handled': true, 'shift': shift},
      );
      return KeyEventResult.handled;
    }

    final value = _cellEditingController.value;
    final selection = value.selection;
    if (!selection.isValid || !selection.isCollapsed) {
      NoteTableDiagnostics.log(
        'table.keyboard.ignored',
        tableId: widget.block.id,
        details: {
          'reason': 'selection_not_collapsed_or_invalid',
          'key': key.keyLabel,
          'selectionValid': selection.isValid,
          'selectionCollapsed': selection.isCollapsed,
        },
      );
      return KeyEventResult.ignored;
    }
    final caret = selection.extentOffset;
    final atStart = caret <= 0;
    final atEnd = caret >= value.text.length;
    final isRtl = _tableDirection == TextDirection.rtl;

    if ((key == LogicalKeyboardKey.arrowRight && atEnd) ||
        (key == LogicalKeyboardKey.arrowLeft && atStart)) {
      final delta = key == LogicalKeyboardKey.arrowRight
          ? (isRtl ? -1 : 1)
          : (isRtl ? 1 : -1);
      if (_moveLinear(delta)) {
        NoteTableDiagnostics.log(
          'table.keyboard.result',
          tableId: widget.block.id,
          details: {'key': key.keyLabel, 'handled': true, 'reason': 'horizontal_boundary'},
        );
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowUp && atStart && row > 0) {
      _activateCell(row - 1, column);
      NoteTableDiagnostics.log(
        'table.keyboard.result',
        tableId: widget.block.id,
        details: {'key': key.keyLabel, 'handled': true, 'targetRow': row - 1},
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown && atEnd && row < _rows.length - 1) {
      _activateCell(row + 1, column);
      NoteTableDiagnostics.log(
        'table.keyboard.result',
        tableId: widget.block.id,
        details: {'key': key.keyLabel, 'handled': true, 'targetRow': row + 1},
      );
      return KeyEventResult.handled;
    }
    NoteTableDiagnostics.log(
      'table.keyboard.ignored',
      tableId: widget.block.id,
      details: {
        'reason': 'key_not_actionable_at_caret',
        'key': key.keyLabel,
        'atStart': atStart,
        'atEnd': atEnd,
        'row': row,
        'column': column,
      },
    );
    return KeyEventResult.ignored;
  }

  Future<void> _showTableContextMenu(int row, int column) async {
    final rejection = widget.readOnly
        ? 'read_only'
        : _tableContextMenuOpen
            ? 'menu_already_open'
            : row < 0 || row >= _rows.length ||
                    column < 0 ||
                    (row >= 0 && row < _rows.length &&
                        column >= _rows[row].length)
                ? 'cell_index_out_of_range'
                : null;
    if (rejection != null) {
      NoteTableDiagnostics.log(
        'table.menu.rejected',
        tableId: widget.block.id,
        details: {
          'reason': rejection,
          'row': row,
          'column': column,
          'menuAlreadyOpen': _tableContextMenuOpen,
        },
      );
      return;
    }
    NoteTableDiagnostics.log(
      'table.menu.open_requested',
      tableId: widget.block.id,
      details: {
        'row': row,
        'column': column,
        'locale': Localizations.maybeLocaleOf(context)?.languageCode,
        'direction': _tableDirection.name,
      },
    );
    _cancelActiveCellLongPressTracking();
    _tableContextMenuOpen = true;
    final isRtl = _tableDirection == TextDirection.rtl;
    final isArabic = _isArabic;
    String? action;
    try {
      action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheetContext) => Directionality(
          textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _menuSection(isArabic ? 'الصف ${row + 1}' : 'Row ${row + 1}'),
                  _menuAction(
                    sheetContext,
                    'row:insert_before',
                    isArabic ? 'إضافة صف أعلى' : 'Insert row above',
                    Icons.arrow_upward_rounded,
                    enabled: _rows.length < NoteTableModel.maxRows,
                  ),
                  _menuAction(
                    sheetContext,
                    'row:insert_after',
                    isArabic ? 'إضافة صف أسفل' : 'Insert row below',
                    Icons.arrow_downward_rounded,
                    enabled: _rows.length < NoteTableModel.maxRows,
                  ),
                  _menuAction(
                    sheetContext,
                    'row:move_before',
                    isArabic ? 'تحريك الصف للأعلى' : 'Move row up',
                    Icons.keyboard_arrow_up_rounded,
                    enabled: row > 0,
                  ),
                  _menuAction(
                    sheetContext,
                    'row:move_after',
                    isArabic ? 'تحريك الصف للأسفل' : 'Move row down',
                    Icons.keyboard_arrow_down_rounded,
                    enabled: row < _rows.length - 1,
                  ),
                  _menuAction(
                    sheetContext,
                    'row:delete',
                    isArabic ? 'حذف الصف' : 'Delete row',
                    Icons.delete_outline_rounded,
                    destructive: true,
                    enabled: _rows.length > NoteTableModel.minRows,
                  ),
                  const Divider(height: 12),
                  _menuSection(isArabic ? 'العمود ${column + 1}' : 'Column ${column + 1}'),
                  _menuAction(
                    sheetContext,
                    'column:insert_before',
                    isArabic
                        ? (isRtl ? 'إضافة عمود إلى اليمين' : 'إضافة عمود إلى اليسار')
                        : (isRtl ? 'Insert column to the right' : 'Insert column to the left'),
                    isRtl ? Icons.arrow_forward_rounded : Icons.arrow_back_rounded,
                    enabled: _rows.first.length < NoteTableModel.maxColumns,
                  ),
                  _menuAction(
                    sheetContext,
                    'column:insert_after',
                    isArabic
                        ? (isRtl ? 'إضافة عمود إلى اليسار' : 'إضافة عمود إلى اليمين')
                        : (isRtl ? 'Insert column to the left' : 'Insert column to the right'),
                    isRtl ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded,
                    enabled: _rows.first.length < NoteTableModel.maxColumns,
                  ),
                  _menuAction(
                    sheetContext,
                    'column:move_before',
                    isArabic
                        ? (isRtl ? 'تحريك العمود لليمين' : 'تحريك العمود لليسار')
                        : (isRtl ? 'Move column right' : 'Move column left'),
                    isRtl
                        ? Icons.keyboard_arrow_right_rounded
                        : Icons.keyboard_arrow_left_rounded,
                    enabled: column > 0,
                  ),
                  _menuAction(
                    sheetContext,
                    'column:move_after',
                    isArabic
                        ? (isRtl ? 'تحريك العمود لليسار' : 'تحريك العمود لليمين')
                        : (isRtl ? 'Move column left' : 'Move column right'),
                    isRtl
                        ? Icons.keyboard_arrow_left_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    enabled: column < _rows.first.length - 1,
                  ),
                  _menuAction(
                    sheetContext,
                    'column:delete',
                    isArabic ? 'حذف العمود' : 'Delete column',
                    Icons.delete_outline_rounded,
                    destructive: true,
                    enabled: _rows.first.length > NoteTableModel.minColumns,
                  ),
                  const Divider(height: 12),
                  _menuSection(isArabic ? 'إعدادات الجدول' : 'Table settings'),
                  ListTile(
                    leading: Icon(
                      _hasHeader ? Icons.table_rows_outlined : Icons.table_rows_rounded,
                    ),
                    title: Text(
                      _hasHeader
                          ? (isArabic ? 'إلغاء صف العناوين' : 'Disable header row')
                          : (isArabic ? 'جعل الصف الأول عنواناً' : 'Use first row as header'),
                    ),
                    onTap: () => Navigator.of(sheetContext).pop('header'),
                  ),
                  _menuAction(
                    sheetContext,
                    'align:right',
                    isArabic ? 'محاذاة العمود لليمين' : 'Align column right',
                    Icons.format_align_right_rounded,
                  ),
                  _menuAction(
                    sheetContext,
                    'align:center',
                    isArabic ? 'توسيط العمود' : 'Center column',
                    Icons.format_align_center_rounded,
                  ),
                  _menuAction(
                    sheetContext,
                    'align:left',
                    isArabic ? 'محاذاة العمود لليسار' : 'Align column left',
                    Icons.format_align_left_rounded,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } finally {
      _tableContextMenuOpen = false;
    }

    NoteTableDiagnostics.log(
      'table.menu.closed',
      tableId: widget.block.id,
      details: {'mounted': mounted, 'action': action},
    );
    if (!mounted || action == null) return;

    if (action == 'header') {
      setState(() => _hasHeader = !_hasHeader);
      _persistRows(force: true);
      return;
    }
    if (action.startsWith('align:')) {
      final alignment = action.substring('align:'.length);
      final next = List<String>.of(_alignments);
      next[column] = alignment;
      setState(() => _alignments = next);
      _persistRows(force: true);
      return;
    }
    final separator = action.indexOf(':');
    if (separator <= 0) return;
    final axis = action.substring(0, separator);
    final operation = action.substring(separator + 1);
    if (axis == 'row') {
      await _runAxisAction(
        true,
        row,
        operation,
        preferredColumn: column,
      );
    } else if (axis == 'column') {
      await _runAxisAction(
        false,
        column,
        operation,
        preferredRow: row,
      );
    }
  }

  Widget _menuSection(String title) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 16, 2),
        child: Text(
          title,
          style: TextStyle(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      );

  Widget _menuAction(
    BuildContext sheetContext,
    String value,
    String title,
    IconData icon, {
    bool destructive = false,
    bool enabled = true,
  }) => ListTile(
        leading: Icon(
          icon,
          color: !enabled
              ? Theme.of(context).colorScheme.onSurface.withValues(alpha: .38)
              : destructive
                  ? Theme.of(context).colorScheme.error
                  : null,
          size: 20,
        ),
        title: Text(
          title,
          style: !enabled
              ? TextStyle(color: Theme.of(context).colorScheme.onSurface.withValues(alpha: .38))
              : destructive
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null,
        ),
        dense: true,
        enabled: enabled,
        onTap: enabled ? () => Navigator.of(sheetContext).pop(value) : null,
      );

  Future<bool> _confirmTableAxisDelete({required bool rowsAxis}) async {
    final prefs = await SharedPreferences.getInstance();
    final key = rowsAxis
        ? 'observant_confirm_delete_table_row_v1'
        : 'observant_confirm_delete_table_column_v1';
    final shouldConfirm = prefs.getBool(key) ?? true;
    if (!mounted) return false;
    if (!shouldConfirm) return true;

    final isArabic = _isArabic;
    var dontAskAgain = false;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(rowsAxis
              ? (isArabic ? 'حذف الصف؟' : 'Delete row?')
              : (isArabic ? 'حذف العمود؟' : 'Delete column?')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(rowsAxis
                  ? (isArabic ? 'سيُحذف الصف المحدد من الجدول.' : 'The selected row will be deleted.')
                  : (isArabic ? 'سيُحذف العمود المحدد من الجدول.' : 'The selected column will be deleted.')),
              const SizedBox(height: 8),
              CheckboxListTile(
                value: dontAskAgain,
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text(isArabic ? 'عدم إظهار التأكيد مرة أخرى' : 'Do not ask again'),
                onChanged: (value) => setDialogState(() => dontAskAgain = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(isArabic ? 'إلغاء' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(isArabic ? 'حذف' : 'Delete'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true) return false;
    if (dontAskAgain) await prefs.setBool(key, false);
    return true;
  }

  Future<void> _runAxisAction(
    bool rowsAxis,
    int index,
    String action, {
    int? preferredRow,
    int? preferredColumn,
  }) async {
    final next = _copyRows(_rows);
    var selected = index;
    if (rowsAxis) {
      final selectedColumn = preferredColumn ?? _selectedColumn ?? 0;
      switch (action) {
        case 'insert_before':
          _applyStructure(
            NoteTableModel.insertRow(next, index),
            row: index,
            column: selectedColumn,
          );
          return;
        case 'insert_after':
          _applyStructure(
            NoteTableModel.insertRow(next, index + 1),
            row: index + 1,
            column: selectedColumn,
          );
          return;
        case 'move_before':
          if (index > 0) selected--;
          _applyStructure(
            NoteTableModel.moveRow(next, index, selected),
            row: selected,
            column: selectedColumn,
          );
          return;
        case 'move_after':
          if (index < next.length - 1) selected++;
          _applyStructure(
            NoteTableModel.moveRow(next, index, selected),
            row: selected,
            column: selectedColumn,
          );
          return;
        case 'delete':
          if (_rows.length <= NoteTableModel.minRows ||
              !await _confirmTableAxisDelete(rowsAxis: true)) {
            return;
          }
          final updated = NoteTableModel.removeRowAt(next, index);
          _applyStructure(
            updated,
            row: math.min(index, updated.length - 1).toInt(),
            column: selectedColumn,
          );
          return;
      }
    } else {
      final selectedRow = preferredRow ?? _selectedRow ?? 0;
      switch (action) {
        case 'insert_before':
          if (next.first.length >= NoteTableModel.maxColumns) return;
          final alignments = List<String>.of(_alignments)..insert(index, '');
          _applyStructure(
            NoteTableModel.insertColumn(next, index),
            row: selectedRow,
            column: index,
            alignments: alignments,
          );
          return;
        case 'insert_after':
          if (next.first.length >= NoteTableModel.maxColumns) return;
          final target = index + 1;
          final alignments = List<String>.of(_alignments)..insert(target, '');
          _applyStructure(
            NoteTableModel.insertColumn(next, target),
            row: selectedRow,
            column: target,
            alignments: alignments,
          );
          return;
        case 'move_before':
          if (index > 0) selected--;
          final alignments = List<String>.of(_alignments);
          if (selected != index) {
            final alignment = alignments.removeAt(index);
            alignments.insert(selected, alignment);
          }
          _applyStructure(
            NoteTableModel.moveColumn(next, index, selected),
            row: selectedRow,
            column: selected,
            alignments: alignments,
          );
          return;
        case 'move_after':
          if (index < next.first.length - 1) selected++;
          final alignments = List<String>.of(_alignments);
          if (selected != index) {
            final alignment = alignments.removeAt(index);
            alignments.insert(selected, alignment);
          }
          _applyStructure(
            NoteTableModel.moveColumn(next, index, selected),
            row: selectedRow,
            column: selected,
            alignments: alignments,
          );
          return;
        case 'delete':
          if (next.first.length <= NoteTableModel.minColumns ||
              !await _confirmTableAxisDelete(rowsAxis: false)) {
            return;
          }
          final alignments = List<String>.of(_alignments)..removeAt(index);
          final updated = NoteTableModel.removeColumnAt(next, index);
          _applyStructure(
            updated,
            row: selectedRow,
            column: math.min(index, updated.first.length - 1).toInt(),
            alignments: alignments,
          );
          return;
      }
    }
  }

  GlobalKey _controlHitKey(String keyName) =>
      _tableControlKeys.putIfAbsent(
        keyName,
        () => GlobalKey(debugLabel: 'Observant table control $keyName'),
      );

  Widget _registerControlHitTarget(
    String keyName,
    Widget child, {
    VoidCallback? onActivate,
  }) {
    if (onActivate == null) {
      _tableControlActions.remove(keyName);
    } else {
      _tableControlActions[keyName] = onActivate;
    }
    return SizedBox(key: _controlHitKey(keyName), child: child);
  }

  bool _handleControlPointerInteraction(
    Offset globalPosition, {
    required bool activate,
    required int traceId,
  }) {
    String? hitKey;
    var hitDistance = double.infinity;
    for (final entry in _tableControlKeys.entries) {
      final renderObject = entry.value.currentContext?.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize ||
          renderObject.size.isEmpty) {
        continue;
      }
      final local = renderObject.globalToLocal(globalPosition);
      final bounds = Offset.zero & renderObject.size;
      if (!bounds.inflate(2.0).contains(local)) continue;
      final center = bounds.center;
      final distance = (local - center).distanceSquared;
      if (distance < hitDistance) {
        hitDistance = distance;
        hitKey = entry.key;
      }
    }
    if (hitKey == null) return false;
    NoteTableDiagnostics.log(
      'table.control.hit',
      tableId: widget.block.id,
      traceId: traceId,
      details: {
        'control': hitKey,
        'activate': activate,
        'actionRegistered': _tableControlActions.containsKey(hitKey),
      },
    );
    if (activate) {
      NoteTableDiagnostics.log(
        'table.control.action_invoked',
        tableId: widget.block.id,
        traceId: traceId,
        details: {'control': hitKey},
      );
      _tableControlActions[hitKey]?.call();
    }
    return true;
  }

  Widget _outerEdgeButton({
    required String keyName,
    required String tooltip,
    required bool add,
    required bool enabled,
    required VoidCallback onPressed,
  }) {
    final colors = Theme.of(context).colorScheme;
    return _registerControlHitTarget(
      keyName,
      Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        // Pointer activation is performed once by the enclosing Quill
        // dispatcher. This outer semantic action remains the real accessible
        // action; the IconButton callback is intentionally a no-op so a child
        // gesture cannot duplicate the model mutation.
        onTap: enabled ? onPressed : null,
        child: ExcludeSemantics(
          child: IconButton(
            key: ValueKey(keyName),
            tooltip: tooltip,
            onPressed: enabled ? () {} : null,
            constraints: const BoxConstraints.tightFor(width: 36, height: 36),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            iconSize: 19,
            color: add ? colors.onSurface : colors.error,
            disabledColor: colors.outlineVariant,
            icon: Icon(add ? Icons.add_rounded : Icons.remove_rounded),
          ),
        ),
      ),
      onActivate: enabled ? onPressed : null,
    );
  }

  Widget _boundaryAddButton({
    required String keyName,
    required String tooltip,
    required VoidCallback onPressed,
    required Color color,
  }) => _registerControlHitTarget(
        keyName,
        Semantics(
          button: true,
          label: tooltip,
          onTap: onPressed,
          child: SizedBox(
            key: ValueKey(keyName),
            width: 36,
            height: 36,
            child: Center(
              child: Icon(Icons.add_rounded, size: 14, color: color),
            ),
          ),
        ),
        onActivate: onPressed,
      );

  Widget _rowEdgePair({required bool atStart}) {
    final id = widget.block.id;
    final index = atStart ? 0 : _rows.length - 1;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _outerEdgeButton(
            keyName: 'note-table-edge-$id-${atStart ? 'top' : 'bottom'}-add-row',
            tooltip: atStart
                ? (_isArabic ? 'إضافة صف في الأعلى' : 'Add row at top')
                : (_isArabic ? 'إضافة صف في الأسفل' : 'Add row at bottom'),
            add: true,
            enabled: _rows.length < NoteTableModel.maxRows,
            onPressed: () {
              _runAxisAction(true, index, atStart ? 'insert_before' : 'insert_after');
            },
          ),
          const SizedBox(width: 2),
          _outerEdgeButton(
            keyName: 'note-table-edge-$id-${atStart ? 'top' : 'bottom'}-remove-row',
            tooltip: atStart
                ? (_isArabic ? 'حذف الصف الأول' : 'Remove first row')
                : (_isArabic ? 'حذف الصف الأخير' : 'Remove last row'),
            add: false,
            enabled: _rows.length > NoteTableModel.minRows,
            onPressed: () => _runAxisAction(true, index, 'delete'),
          ),
        ],
      ),
    );
  }

  Widget _columnEdgePair({required bool atStart}) {
    final id = widget.block.id;
    final index = atStart ? 0 : _rows.first.length - 1;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _outerEdgeButton(
          keyName: 'note-table-edge-$id-${atStart ? 'start' : 'end'}-add-column',
          tooltip: atStart
              ? (_isArabic ? 'إضافة عمود في بداية الجدول' : 'Add column at start')
              : (_isArabic ? 'إضافة عمود في نهاية الجدول' : 'Add column at end'),
          add: true,
          enabled: _rows.first.length < NoteTableModel.maxColumns,
          onPressed: () { _runAxisAction(false, index, atStart ? 'insert_before' : 'insert_after'); },
        ),
        const SizedBox(height: 2),
        _outerEdgeButton(
          keyName: 'note-table-edge-$id-${atStart ? 'start' : 'end'}-remove-column',
          tooltip: atStart
              ? (_isArabic ? 'حذف العمود الأول' : 'Remove first column')
              : (_isArabic ? 'حذف العمود الأخير' : 'Remove last column'),
          add: false,
          enabled: _rows.first.length > NoteTableModel.minColumns,
          onPressed: () { _runAxisAction(false, index, 'delete'); },
        ),
      ],
    );
  }

  void _scheduleRowInsertionMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tableObject = _tableGridKey.currentContext?.findRenderObject();
      if (tableObject is! RenderBox || !tableObject.hasSize) return;
      final tableTop = tableObject.localToGlobal(Offset.zero).dy;
      final tableHeight = tableObject.size.height;
      final nextOffsets = <double>[];
      for (var row = 0; row < _rows.length - 1; row++) {
        final rowObject = _rowAnchorKeys[row].currentContext?.findRenderObject();
        if (rowObject is! RenderBox || !rowObject.hasSize) return;
        final rowBottom = rowObject.localToGlobal(Offset(0, rowObject.size.height)).dy;
        nextOffsets.add(rowBottom - tableTop);
      }
      final offsetsChanged = nextOffsets.length != _rowInsertionOffsets.length ||
          List<int>.generate(nextOffsets.length, (i) => i).any(
            (i) => (nextOffsets[i] - _rowInsertionOffsets[i]).abs() > 0.75,
          );
      final heightChanged = (tableHeight - _tableGridHeight).abs() > 0.75;
      if (offsetsChanged || heightChanged) {
        setState(() {
          _rowInsertionOffsets = nextOffsets;
          _tableGridHeight = tableHeight;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final borderColor = colors.outlineVariant.withValues(alpha: .72);
    _ensureRowAnchorKeys();

    return Directionality(
      textDirection: _tableDirection,
      child: Padding(
        padding: const EdgeInsetsDirectional.only(top: 5, bottom: 9),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availableWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 0
                ? constraints.maxWidth
                : 320.0;
            final columnCount = _rows.first.length;

            // Keep the grid itself as a direct child in the normal scrollable
            // layout.  Overlaying a Stack over a Quill WidgetSpan made pointer
            // hits land on the embed's scroll listener instead of the cell's
            // InkWell/TextField.  Side controls are now siblings of the grid,
            // so taps and long-presses reach the actual cell render objects.
            const sideControlWidth = 36.0;
            const rowBoundaryLaneWidth = 36.0;
            final controlGutters = widget.readOnly
                ? 0.0
                : sideControlWidth * 2 + rowBoundaryLaneWidth;
            final tableWidth = math.max(
              math.max(1.0, availableWidth - controlGutters),
              136.0 * columnCount,
            ).toDouble();
            final columnWidth = tableWidth / columnCount;
            final contentWidth = tableWidth + controlGutters;
            final gridLine = BorderSide(color: borderColor, width: .75);

            final table = Table(
              key: _tableGridKey,
              textDirection: _tableDirection,
              defaultColumnWidth: FixedColumnWidth(columnWidth),
              defaultVerticalAlignment: TableCellVerticalAlignment.top,
              border: TableBorder(
                top: gridLine,
                bottom: gridLine,
                left: gridLine,
                right: gridLine,
                horizontalInside: gridLine,
                verticalInside: gridLine,
              ),
              children: [
                for (var row = 0; row < _rows.length; row++)
                  TableRow(
                    children: [
                      for (var column = 0; column < _rows[row].length; column++)
                        if (column == 0)
                          KeyedSubtree(
                            key: _rowAnchorKeys[row],
                            child: _buildCell(row, column, colors),
                          )
                        else
                          _buildCell(row, column, colors),
                    ],
                  ),
              ],
            );
            _scheduleRowInsertionMeasure();
            _scheduleTableGeometrySnapshot(
              layoutConstraints: constraints,
              availableWidth: availableWidth,
              computedTableWidth: tableWidth,
              contentWidth: contentWidth,
              computedColumnWidth: columnWidth,
              columnCount: columnCount,
            );

            if (widget.readOnly) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: SizedBox(width: tableWidth, child: table),
              );
            }

            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              child: SizedBox(
                width: contentWidth,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _rowEdgeControlStrip(
                      tableWidth: tableWidth,
                      contentWidth: contentWidth,
                      sideControlWidth: sideControlWidth,
                      rowBoundaryLaneWidth: rowBoundaryLaneWidth,
                      atStart: true,
                    ),
                    Row(
                      textDirection: _tableDirection,
                      children: [
                        const SizedBox(width: sideControlWidth),
                        _columnBoundaryControls(
                          tableWidth: tableWidth,
                          columnWidth: columnWidth,
                          columnCount: columnCount,
                          color: borderColor,
                        ),
                        const SizedBox(width: rowBoundaryLaneWidth),
                        const SizedBox(width: sideControlWidth),
                      ],
                    ),
                    Row(
                      textDirection: _tableDirection,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: sideControlWidth,
                          child: Center(child: _columnEdgePair(atStart: true)),
                        ),
                        SizedBox(width: tableWidth, child: table),
                        SizedBox(
                          width: rowBoundaryLaneWidth,
                          height: _rowBoundaryControlHeight,
                          child: _rowBoundaryControls(),
                        ),
                        SizedBox(
                          width: sideControlWidth,
                          child: Center(child: _columnEdgePair(atStart: false)),
                        ),
                      ],
                    ),
                    _rowEdgeControlStrip(
                      tableWidth: tableWidth,
                      contentWidth: contentWidth,
                      sideControlWidth: sideControlWidth,
                      rowBoundaryLaneWidth: rowBoundaryLaneWidth,
                      atStart: false,
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _rowEdgeControlStrip({
    required double tableWidth,
    required double contentWidth,
    required double sideControlWidth,
    required double rowBoundaryLaneWidth,
    required bool atStart,
  }) => SizedBox(
        width: contentWidth,
        height: 36,
        child: Row(
          textDirection: _tableDirection,
          children: [
            SizedBox(width: sideControlWidth),
            SizedBox(
              width: tableWidth,
              child: Center(child: _rowEdgePair(atStart: atStart)),
            ),
            SizedBox(width: rowBoundaryLaneWidth),
            SizedBox(width: sideControlWidth),
          ],
        ),
      );

  Widget _columnBoundaryControls({
    required double tableWidth,
    required double columnWidth,
    required int columnCount,
    required Color color,
  }) {
    if (columnCount < 2 || columnCount >= NoteTableModel.maxColumns) {
      return SizedBox(width: tableWidth, height: 36);
    }

    final children = <Widget>[
      SizedBox(width: math.max(0.0, columnWidth - 18.0)),
    ];
    for (var boundary = 1; boundary < columnCount; boundary++) {
      children.add(
        _boundaryAddButton(
          keyName: 'note-table-boundary-add-column-${widget.block.id}-$boundary',
          tooltip: _isArabic
              ? 'إضافة عمود بين العمودين'
              : 'Add column between columns',
          color: color,
          onPressed: () => _runAxisAction(false, boundary, 'insert_before'),
        ),
      );
      children.add(
        SizedBox(
          width: math.max(
            0.0,
            boundary == columnCount - 1 ? columnWidth - 18.0 : columnWidth - 36.0,
          ),
        ),
      );
    }
    return SizedBox(
      width: tableWidth,
      height: 36,
      child: Row(
        textDirection: _tableDirection,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  double get _rowBoundaryControlHeight =>
      _tableGridHeight > 0 ? _tableGridHeight : _rows.length * 46.0;

  Widget _rowBoundaryControls() {
    final tableHeight = _rowBoundaryControlHeight;
    if (widget.readOnly ||
        _rows.length < 2 ||
        _rows.length >= NoteTableModel.maxRows ||
        tableHeight <= 0) {
      return SizedBox(width: 36, height: math.max(0.0, tableHeight));
    }

    final offsets = _rowInsertionOffsets.length == _rows.length - 1
        ? _rowInsertionOffsets
        : List<double>.generate(
            _rows.length - 1,
            (index) => tableHeight * (index + 1) / _rows.length,
          );
    return SizedBox(
      width: 36,
      height: tableHeight,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var row = 0; row < offsets.length; row++)
            Positioned(
              top: (offsets[row] - 18.0)
                  .clamp(0.0, math.max(0.0, tableHeight - 36.0))
                  .toDouble(),
              left: 0,
              width: 36,
              height: 36,
              child: _boundaryAddButton(
                keyName: 'note-table-boundary-add-row-${widget.block.id}-$row',
                tooltip: _isArabic ? 'إضافة صف بين الصفين' : 'Add row between rows',
                color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: .72),
                onPressed: () => _runAxisAction(true, row, 'insert_after'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildCell(int row, int column, ColorScheme colors) {
    final selected = _selectedRow == row && _selectedColumn == column;
    final baseTextStyle = Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final isHeader = _hasHeader && row == 0;
    final textStyle = isHeader
        ? baseTextStyle.copyWith(fontWeight: FontWeight.w700)
        : baseTextStyle;
    final cellText = _rows[row][column];
    final textAlign = _cellTextAlign(column);
    final child = widget.readOnly
        ? _cellText(cellText, textStyle, column)
        : AnimatedBuilder(
            animation: _cellFocusNode,
            builder: (context, _) {
              if (selected) {
                return ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _cellEditingController,
                  builder: (context, value, _) => Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (event) =>
                        _handleActiveCellPointerDown(event, row, column),
                    onPointerMove: _handleActiveCellPointerMove,
                    onPointerUp: _handleActiveCellPointerEnd,
                    onPointerCancel: _handleActiveCellPointerEnd,
                    child: Focus(
                      onKeyEvent: _handleCellKeyEvent,
                      child: TextField(
                        key: _activeCellEditorKey,
                        controller: _cellEditingController,
                        focusNode: _cellFocusNode,
                        minLines: 1,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textAlignVertical: TextAlignVertical.top,
                        textAlign: textAlign,
                        textDirection: resolveNoteTextDirection(
                          value.text,
                          fallback: _tableDirection,
                        ),
                        contextMenuBuilder: (context, editableTextState) {
                          final items = List<ContextMenuButtonItem>.of(
                            editableTextState.contextMenuButtonItems,
                          )..add(
                              ContextMenuButtonItem(
                                label: _isArabic ? 'خيارات الجدول' : 'Table options',
                                onPressed: () {
                                  editableTextState.hideToolbar();
                                  _showTableContextMenu(row, column);
                                },
                              ),
                            );
                          return AdaptiveTextSelectionToolbar.buttonItems(
                            anchors: editableTextState.contextMenuAnchors,
                            buttonItems: items,
                          );
                        },
                        scrollPadding: const EdgeInsets.only(bottom: 96),
                        style: textStyle,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          fillColor: Colors.transparent,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 10,
                          ),
                        ),
                        onChanged: _onCellChanged,
                        onEditingComplete: _flushPendingEdits,
                      ),
                    ),
                  ),
                );
              }

              return InkWell(
                key: ValueKey('note-table-cell-${widget.block.id}-$row-$column'),
                // This is a semantic/visual cell surface, not a second gesture
                // recognizer. RenderEmbedProxy routes pointer input to the
                // table through QuillEditorConfig to avoid missed and duplicate
                // events from nested InkWells.
                child: _cellText(cellText, textStyle, column),
              );
            },
          );

    return SizedBox(
      key: _cellHitKey(row, column),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        constraints: const BoxConstraints(minHeight: 46),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: .045)
              : isHeader
                  ? colors.surfaceContainerHighest.withValues(alpha: .32)
                  : Colors.transparent,
          border: selected
              ? Border.all(color: colors.primary.withValues(alpha: .72), width: 1)
              : null,
        ),
        child: child,
      ),
    );
  }

  TextAlign _cellTextAlign(int column) {
    if (column < 0 || column >= _alignments.length) return TextAlign.start;
    return switch (_alignments[column]) {
      'left' => TextAlign.left,
      'center' => TextAlign.center,
      'right' => TextAlign.right,
      _ => TextAlign.start,
    };
  }

  Widget _cellText(String value, TextStyle style, int column) => Container(
        constraints: const BoxConstraints(minHeight: 46),
        width: double.infinity,
        alignment: AlignmentDirectional.topStart,
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 11),
        child: SizedBox(
          width: double.infinity,
          child: Text(
            value.isEmpty ? ' ' : value,
            style: style,
            textAlign: _cellTextAlign(column),
            textDirection: resolveNoteTextDirection(value, fallback: _tableDirection),
          ),
        ),
      );
}

class _NoteToggleEmbed extends StatefulWidget {
  const _NoteToggleEmbed({
    required this.block,
    required this.controller,
    required this.embedOffset,
    required this.readOnly,
    this.onDelete,
  });

  final NoteBlock block;
  final QuillController controller;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onDelete;

  @override
  State<_NoteToggleEmbed> createState() => _NoteToggleEmbedState();
}

class _NoteToggleEmbedState extends State<_NoteToggleEmbed> {
  late bool _collapsed;

  @override
  void initState() {
    super.initState();
    _collapsed = widget.block.data['collapsed'] == true;
  }

  @override
  void didUpdateWidget(covariant _NoteToggleEmbed oldWidget) {
    super.didUpdateWidget(oldWidget);
    _collapsed = widget.block.data['collapsed'] == true;
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.block.data['text']?.toString() ?? 'عنوان قابل للطي';
    final body = widget.block.data['toggle_body']?.toString() ?? '';
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          ListTile(
            leading: IconButton(
              tooltip: _collapsed ? 'فتح' : 'طي',
              onPressed: widget.readOnly ? null : _toggle,
              icon: Icon(_collapsed ? Icons.chevron_right : Icons.expand_more),
            ),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
            trailing: widget.readOnly
                ? null
                : PopupMenuButton<String>(
                    onSelected: (action) {
                      if (action == 'edit') _edit(title, body);
                      if (action == 'delete') {
                        _confirmDelete(
                          context,
                          controller: widget.controller,
                          block: widget.block,
                          embedType: NoteQuillDocumentCodec.toggleEmbedType,
                          embedOffset: widget.embedOffset,
                          onDelete: widget.onDelete,
                        );
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('تعديل')),
                      PopupMenuItem(value: 'delete', child: Text('حذف')),
                    ],
                  ),
          ),
          if (!_collapsed && body.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(58, 0, 16, 14),
                child: Text(body, textDirection: _textDirectionFor(body)),
              ),
            ),
        ],
      ),
    );
  }

  TextDirection _textDirectionFor(String value) {
    final hasArabic = RegExp(r'[\u0600-\u06FF]').hasMatch(value);
    return hasArabic ? TextDirection.rtl : TextDirection.ltr;
  }

  void _toggle() {
    final next = !_collapsed;
    setState(() => _collapsed = next);
    final data = Map<String, dynamic>.from(widget.block.data)..['collapsed'] = next;
    _replaceEmbed(
      controller: widget.controller,
      block: widget.block,
      embedType: NoteQuillDocumentCodec.toggleEmbedType,
      embedOffset: widget.embedOffset,
      data: data,
    );
  }

  Future<void> _edit(String title, String body) async {
    final edited = await showDialog<({String title, String body})>(
      context: context,
      builder: (_) => _ToggleEmbedEditor(title: title, body: body),
    );
    if (edited == null) return;
    final data = Map<String, dynamic>.from(widget.block.data)
      ..['text'] = edited.title
      ..['toggle_body'] = edited.body;
    _replaceEmbed(
      controller: widget.controller,
      block: widget.block,
      embedType: NoteQuillDocumentCodec.toggleEmbedType,
      embedOffset: widget.embedOffset,
      data: data,
    );
  }
}

class _ToggleEmbedEditor extends StatefulWidget {
  const _ToggleEmbedEditor({required this.title, required this.body});

  final String title;
  final String body;

  @override
  State<_ToggleEmbedEditor> createState() => _ToggleEmbedEditorState();
}

class _ToggleEmbedEditorState extends State<_ToggleEmbedEditor> {
  late final TextEditingController _title = TextEditingController(text: widget.title);
  late final TextEditingController _body = TextEditingController(text: widget.body);

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('تعديل العنصر القابل للطي'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'العنوان'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _body,
              minLines: 3,
              maxLines: 8,
              decoration: const InputDecoration(
                labelText: 'المحتوى',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            title: _title.text,
            body: _body.text,
          )),
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}

/// True when the editor selection covers exactly this block embed (optionally
/// together with its line break). The editor creates this selection when the
/// user presses Backspace on the line below an embed; a second Backspace then
/// deletes it.
bool _isEmbedSelected(
  QuillController controller,
  String embedType,
  String blockId,
) {
  final selection = controller.selection;
  if (!selection.isValid || selection.isCollapsed) return false;
  final length = selection.end - selection.start;
  if (length < 1 || length > 2) return false;
  return _isEmbedAt(controller, selection.start, embedType, blockId);
}

/// Replaces one embed's payload with a direct Delta (retain / insert / delete).
/// This bypasses Quill's text rules, which are designed for typing and can
/// reject or undo a same-position embed replacement.
bool _replaceEmbedDirect({
  required QuillController controller,
  required NoteBlock block,
  required String embedType,
  required int embedOffset,
  required Map<String, dynamic> data,
}) {
  final updated = block.copyWith(data: data, updatedAt: DateTime.now());
  final offset = _isEmbedAt(controller, embedOffset, embedType, block.id)
      ? embedOffset
      : _findEmbedOffset(controller, embedType, block.id);
  if (offset == null) return false;
  final embedInsert = NoteQuillDocumentCodec.customEmbedInsertJson(
    embedType: embedType,
    payload: NoteQuillDocumentCodec.encodeUpdatedEmbedPayload(updated),
  );
  final change = Delta()
    ..retain(offset)
    ..insert(embedInsert)
    ..delete(1);
  controller.compose(change, controller.selection, ChangeSource.local);
  return true;
}

/// Draws a thin outline while an embed is selected. Used for the embeds that
/// have no outline of their own (tables, charts, dividers, callouts...).
class NoteEmbedSelectionFrame extends StatefulWidget {
  const NoteEmbedSelectionFrame({
    super.key,
    required this.controller,
    required this.embedType,
    required this.blockId,
    required this.child,
  });

  final QuillController controller;
  final String embedType;
  final String blockId;
  final Widget child;

  @override
  State<NoteEmbedSelectionFrame> createState() => _NoteEmbedSelectionFrameState();
}

class _NoteEmbedSelectionFrameState extends State<NoteEmbedSelectionFrame> {
  bool _selected = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncSelection);
  }

  @override
  void didUpdateWidget(covariant NoteEmbedSelectionFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_syncSelection);
      widget.controller.addListener(_syncSelection);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncSelection);
    super.dispose();
  }

  void _syncSelection() {
    if (!mounted) return;
    final selection = widget.controller.selection;
    if (!_selected && (!selection.isValid || selection.isCollapsed)) return;
    final selected = _isEmbedSelected(
      widget.controller,
      widget.embedType,
      widget.blockId,
    );
    if (selected != _selected) setState(() => _selected = selected);
  }

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _selected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          width: 2,
        ),
      ),
      child: widget.child,
    );
  }
}

/// Adds a stable render identity to a persisted block.
///
/// The key follows NoteBlock.id rather than the block's transient Quill offset,
/// so stateful embeds keep their state when text is inserted before them.
/// Expensive embeds can opt into a dedicated paint layer without changing
/// their layout constraints or interaction hit-testing.
class NoteBlockRenderBoundary extends StatelessWidget {
  const NoteBlockRenderBoundary({
    super.key,
    required this.blockId,
    required this.child,
    this.isolatePaint = false,
  });

  final String blockId;
  final Widget child;
  final bool isolatePaint;

  @override
  Widget build(BuildContext context) {
    return isolatePaint ? RepaintBoundary(child: child) : child;
  }
}

/// Adds block-stable rendering around a Quill embed. Selection framing remains
/// optional because inline media has its own selection/transform affordances.
class NoteSelectableEmbedBuilder extends EmbedBuilder {
  const NoteSelectableEmbedBuilder(
    this.inner, {
    this.showSelectionFrame = true,
    this.isolatePaint = false,
  });

  final EmbedBuilder inner;
  final bool showSelectionFrame;
  final bool isolatePaint;

  @override
  String get key => inner.key;

  // Preserve inline-vs-expanded behavior when wrapping image/file builders.
  @override
  bool get expanded => inner.expanded;

  @override
  WidgetSpan buildWidgetSpan(Widget widget) {
    final blockId = switch (widget) {
      _NoteImageEmbed image => image.block.id,
      _NoteFileEmbed file => file.block.id,
      _ => null,
    };
    if (blockId == null) return inner.buildWidgetSpan(widget);

    return inner.buildWidgetSpan(
      NoteBlockRenderBoundary(
        key: ValueKey<String>('note-block-render-$blockId'),
        blockId: blockId,
        isolatePaint: isolatePaint,
        child: widget,
      ),
    );
  }

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final child = inner.build(context, embedContext);
    final block = _decode(embedContext);
    if (block == null) return child;

    final framedChild = showSelectionFrame
        ? NoteEmbedSelectionFrame(
            controller: embedContext.controller,
            embedType: embedContext.node.value.type,
            blockId: block.id,
            child: child,
          )
        : child;

    return NoteBlockRenderBoundary(
      key: ValueKey<String>('note-block-render-${block.id}'),
      blockId: block.id,
      isolatePaint: isolatePaint,
      child: framedChild,
    );
  }
}
class _NoteImageEmbed extends StatefulWidget {
  const _NoteImageEmbed({
    required this.block,
    required this.embedType,
    required this.controller,
    required this.embedOffset,
    required this.readOnly,
    this.onDelete,
    this.onOpen,
  });

  final NoteBlock block;
  final String embedType;
  final QuillController controller;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onDelete;
  final NoteQuillEmbedAction? onOpen;

  @override
  State<_NoteImageEmbed> createState() => _NoteImageEmbedState();
}

/// An image shows only the picture. Tap to open it full screen, long-press
/// and drag to reposition it, or use two fingers to resize and rotate it.
/// Every transform is stored in the note without rewriting the image file.
class _NoteImageEmbedState extends State<_NoteImageEmbed> {
  bool _selected = false;
  bool _isTransforming = false;
  bool _isRepositioning = false;
  double? _previewWidth;
  double? _previewRotation;
  Offset? _previewOffset;
  Offset _gestureStartOffset = Offset.zero;
  double _gestureStartWidth = NoteImageTransform.defaultWidth;
  double _gestureStartRotation = 0;
  double _gestureStartDistance = 1;
  double _gestureStartPointerAngle = 0;
  double _gestureMaximumWidth = NoteImageTransform.maxPersistedWidth;
  final Map<int, Offset> _activePointers = <int, Offset>{};

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncSelection);
  }

  @override
  void didUpdateWidget(covariant _NoteImageEmbed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_syncSelection);
      widget.controller.addListener(_syncSelection);
    }
    // The committed transform is kept on screen until the document delivers
    // the stored values, so the image never snaps back after a gesture.
    if (oldWidget.block.data['canvas_width'] != widget.block.data['canvas_width'] ||
        oldWidget.block.data['canvas_rotation'] != widget.block.data['canvas_rotation'] ||
        oldWidget.block.data['canvas_offset_x'] != widget.block.data['canvas_offset_x'] ||
        oldWidget.block.data['canvas_offset_y'] != widget.block.data['canvas_offset_y']) {
      _previewWidth = null;
      _previewRotation = null;
      _previewOffset = null;
      _isTransforming = false;
      _isRepositioning = false;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncSelection);
    super.dispose();
  }

  void _syncSelection() {
    if (!mounted) return;
    final selection = widget.controller.selection;
    if (!_selected && (!selection.isValid || selection.isCollapsed)) return;
    final selected = _isEmbedSelected(
      widget.controller,
      widget.embedType,
      widget.block.id,
    );
    if (selected != _selected) {
      _logNoteEmbedEvent(
        selected ? 'image_selected' : 'image_deselected',
        widget.block,
        metadata: {'selection_valid': selection.isValid},
      );
      setState(() => _selected = selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = NoteFileStore.existingPath(widget.block.data['local_path']?.toString());
    final exists = path != null;
    final ratioValue = widget.block.data['image_aspect_ratio'];
    final ratio = ratioValue is num && ratioValue > 0 ? ratioValue.toDouble() : 1.4;
    final widthValue = widget.block.data['canvas_width'];
    final targetWidth = widthValue is num ? widthValue.toDouble() : NoteImageTransform.defaultWidth;
    final rotationValue = widget.block.data['canvas_rotation'];
    final storedRotation = rotationValue is num ? rotationValue.toDouble() : 0.0;
    final storedOffset = Offset(
      _asEmbedDouble(widget.block.data['canvas_offset_x']),
      _asEmbedDouble(widget.block.data['canvas_offset_y']),
    );
    final outline = Theme.of(context).colorScheme.primary;

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : targetWidth;
        final maxWidth = availableWidth.clamp(
          NoteImageTransform.minWidth,
          NoteImageTransform.maxPersistedWidth,
        ).toDouble();
        final width = (_previewWidth ?? targetWidth)
            .clamp(NoteImageTransform.minWidth, maxWidth)
            .toDouble();
        final rotation = _previewRotation ?? storedRotation;
        final maxHorizontalOffset = math.max(0.0, availableWidth - width);
        final offset = NoteImageTransform.clampedOffset(
          offset: _previewOffset ?? storedOffset,
          maxHorizontal: maxHorizontalOffset,
        );
        final height = (width / ratio).clamp(72.0, 520.0).toDouble();

        final picture = path != null
            ? Image.file(
                File(path),
                key: ValueKey('$path|${widget.block.id}'),
                width: width,
                height: height,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _missingImage(width),
              )
            : _missingImage(width);

        final framed = DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _selected ? outline : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: picture,
          ),
        );

        final locale = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
        return Align(
          widthFactor: 1,
          heightFactor: 1,
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Listener(
              // Listener is passive: tracking two fingers here does not
              // compete with the page's one-finger scrolling gesture.
              onPointerDown: widget.readOnly || !exists
                  ? null
                  : (event) => _handlePointerDown(
                        event,
                        width: width,
                        rotation: rotation,
                        maxWidth: maxWidth,
                      ),
              onPointerMove: widget.readOnly || !exists ? null : _handlePointerMove,
              onPointerUp: widget.readOnly || !exists ? null : _handlePointerEnd,
              onPointerCancel: widget.readOnly || !exists ? null : _handlePointerEnd,
              child: Tooltip(
                message: locale == 'ar'
                    ? 'اضغط مطولاً واسحب لتحريك الصورة'
                    : 'Long-press and drag to move the image',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onOpen == null
                      ? null
                      : () {
                          _logNoteEmbedEvent(
                            'image_open_requested',
                            widget.block,
                            metadata: {'embed_offset': widget.embedOffset},
                          );
                          widget.onOpen!(widget.block, widget.embedOffset);
                        },
                  onLongPressStart: widget.readOnly || !exists
                      ? null
                      : (_) {
                          _logNoteEmbedEvent(
                            'image_reposition_started',
                            widget.block,
                            metadata: {
                              'canvas_width': width,
                              'canvas_rotation': rotation,
                              'offset_x': offset.dx,
                              'offset_y': offset.dy,
                            },
                          );
                          _isRepositioning = true;
                          _gestureStartOffset = offset;
                          setState(() => _selected = true);
                        },
                  onLongPressMoveUpdate: widget.readOnly || !exists
                      ? null
                      : (details) {
                          if (!_isRepositioning) return;
                          setState(() {
                            _previewOffset = NoteImageTransform.clampedOffset(
                              offset: _gestureStartOffset + details.offsetFromOrigin,
                              maxHorizontal: maxHorizontalOffset,
                            );
                          });
                        },
                  onLongPressEnd: widget.readOnly || !exists
                      ? null
                      : (_) => _commitTransform(),
                  child: Transform.translate(
                    offset: offset,
                    child: Transform.rotate(angle: rotation, child: framed),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _handlePointerDown(
    PointerDownEvent event, {
    required double width,
    required double rotation,
    required double maxWidth,
  }) {
    // Only track the first two pointers; extra touches must not change the
    // gesture baseline or turn a two-finger transform into a three-finger one.
    if (_activePointers.length >= 2) return;
    _activePointers[event.pointer] = event.position;
    if (_activePointers.length != 2 || _isTransforming) return;
    final points = _activePointers.values.toList(growable: false);
    final delta = points[1] - points[0];
    _gestureStartDistance = math.max(1.0, delta.distance).toDouble();
    _gestureStartPointerAngle = math.atan2(delta.dy, delta.dx);
    _gestureStartWidth = width;
    _gestureStartRotation = rotation;
    _gestureMaximumWidth = maxWidth;
    _isTransforming = true;
    _logNoteEmbedEvent(
      'image_transform_started',
      widget.block,
      metadata: {
        'pointer_count': _activePointers.length,
        'canvas_width': width,
        'canvas_rotation': rotation,
        'available_width': maxWidth,
      },
    );
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_activePointers.containsKey(event.pointer)) return;
    _activePointers[event.pointer] = event.position;
    if (!_isTransforming || _activePointers.length != 2) return;
    final points = _activePointers.values.toList(growable: false);
    final delta = points[1] - points[0];
    final distance = math.max(1.0, delta.distance).toDouble();
    final pointerAngle = math.atan2(delta.dy, delta.dx);
    final rotationDelta = NoteImageTransform.rotatedAngle(
      startingAngle: 0,
      rotationDelta: pointerAngle - _gestureStartPointerAngle,
    );
    setState(() {
      _previewWidth = NoteImageTransform.scaledWidth(
        startingWidth: _gestureStartWidth,
        scale: distance / _gestureStartDistance,
        max: _gestureMaximumWidth,
      );
      _previewRotation = NoteImageTransform.rotatedAngle(
        startingAngle: _gestureStartRotation,
        rotationDelta: rotationDelta,
      );
    });
  }

  void _handlePointerEnd(PointerEvent event) {
    _activePointers.remove(event.pointer);
    if (_isTransforming && _activePointers.length < 2) {
      _logNoteEmbedEvent(
        'image_transform_pointer_released',
        widget.block,
        metadata: {'pointer_count': _activePointers.length},
      );
      _commitTransform();
    }
  }

  void _commitTransform() {
    final wasTransforming = _isTransforming;
    final wasRepositioning = _isRepositioning;
    if (!wasTransforming && !wasRepositioning) return;
    _isTransforming = false;
    _isRepositioning = false;
    _activePointers.clear();

    final storedWidthValue = widget.block.data['canvas_width'];
    final storedWidth = storedWidthValue is num
        ? storedWidthValue.toDouble()
        : NoteImageTransform.defaultWidth;
    final storedRotationValue = widget.block.data['canvas_rotation'];
    final storedRotation = storedRotationValue is num
        ? storedRotationValue.toDouble()
        : 0.0;
    final storedOffset = Offset(
      _asEmbedDouble(widget.block.data['canvas_offset_x']),
      _asEmbedDouble(widget.block.data['canvas_offset_y']),
    );
    final width = _previewWidth ?? storedWidth;
    final rotation = _previewRotation ?? storedRotation;
    final offset = _previewOffset ?? storedOffset;
    _logNoteEmbedEvent(
      'image_transform_commit_requested',
      widget.block,
      metadata: {
        'canvas_width': width,
        'canvas_rotation': rotation,
        'offset_x': offset.dx,
        'offset_y': offset.dy,
        'was_transforming': wasTransforming,
        'was_repositioning': wasRepositioning,
      },
    );
    if ((width - storedWidth).abs() < .5 &&
        (rotation - storedRotation).abs() < .002 &&
        (offset - storedOffset).distance < .5) {
      setState(() {
        _previewWidth = null;
        _previewRotation = null;
        _previewOffset = null;
      });
      _logNoteEmbedEvent(
        'image_transform_commit_skipped',
        widget.block,
        metadata: {'reason': 'no_effective_change'},
      );
      return;
    }
    final data = NoteImageTransform.applyToData(
      original: widget.block.data,
      width: width,
      rotation: rotation,
      offsetX: offset.dx,
      offsetY: offset.dy,
    );
    final stored = _replaceEmbedDirect(
      controller: widget.controller,
      block: widget.block,
      embedType: widget.embedType,
      embedOffset: widget.embedOffset,
      data: data,
    );
    _logNoteEmbedEvent(
      'image_transform_commit_completed',
      widget.block,
      metadata: {
        'result': stored ? 'success' : 'failure',
        'canvas_width': width,
        'canvas_rotation': rotation,
        'offset_x': offset.dx,
        'offset_y': offset.dy,
      },
    );
    // On success the preview stays until didUpdateWidget receives the stored
    // values; if the document refused the change, return to the saved look.
    if (!stored && mounted) {
      setState(() {
        _previewWidth = null;
        _previewRotation = null;
        _previewOffset = null;
      });
    }
  }

  double _asEmbedDouble(Object? value) =>
      value is num && value.isFinite ? value.toDouble() : 0.0;

  Widget _missingImage(double width) => Container(
        width: width,
        height: 130,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.black12,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.broken_image_outlined, size: 30),
      );
}


class _NoteFileEmbed extends StatefulWidget {
  const _NoteFileEmbed({
    required this.block,
    required this.controller,
    required this.embedOffset,
    required this.readOnly,
    this.onDelete,
    this.onOpen,
  });

  final NoteBlock block;
  final QuillController controller;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onDelete;
  final NoteQuillEmbedAction? onOpen;

  @override
  State<_NoteFileEmbed> createState() => _NoteFileEmbedState();
}

/// A file attachment shows its filename and a type-appropriate icon. The tile
/// uses its natural content width up to the available editor width, wrapping
/// long filenames instead of clipping them or imposing a fixed tile size.
class _NoteFileEmbedState extends State<_NoteFileEmbed> {
  bool _selected = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_syncSelection);
  }

  @override
  void didUpdateWidget(covariant _NoteFileEmbed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_syncSelection);
      widget.controller.addListener(_syncSelection);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncSelection);
    super.dispose();
  }

  void _syncSelection() {
    if (!mounted) return;
    final selection = widget.controller.selection;
    if (!_selected && (!selection.isValid || selection.isCollapsed)) return;
    final selected = _isEmbedSelected(
      widget.controller,
      NoteQuillDocumentCodec.fileEmbedType,
      widget.block.id,
    );
    if (selected != _selected) setState(() => _selected = selected);
  }

  String _displayFileName() {
    final storedName = widget.block.data['file_name']?.toString().trim() ?? '';
    if (storedName.isNotEmpty) return storedName;
    final localPath = widget.block.data['local_path']?.toString().trim() ?? '';
    if (localPath.isEmpty) return '';
    return localPath.replaceAll('\\', '/').split('/').last;
  }

  IconData _fileIcon(String fileName, String mimeType) {
    final extension = fileName.contains('.')
        ? fileName.split('.').last.toLowerCase()
        : '';
    if (mimeType == 'application/pdf' || extension == 'pdf') {
      return Icons.picture_as_pdf_rounded;
    }
    if (const {'doc', 'docx', 'odt', 'rtf'}.contains(extension)) {
      return Icons.description_rounded;
    }
    if (const {'xls', 'xlsx', 'csv', 'ods'}.contains(extension)) {
      return Icons.table_chart_rounded;
    }
    if (const {'ppt', 'pptx', 'odp'}.contains(extension)) {
      return Icons.slideshow_rounded;
    }
    if (const {'zip', 'rar', '7z', 'tar', 'gz'}.contains(extension)) {
      return Icons.archive_outlined;
    }
    return Icons.attach_file_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final exists = NoteFileStore.existingPath(
          widget.block.data['local_path']?.toString(),
        ) !=
        null;
    final locale = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final fileName = _displayFileName();
    final mimeType = widget.block.data['mime_type']?.toString().trim() ?? '';
    final label = fileName.isEmpty
        ? (locale == 'ar' ? 'مرفق' : 'Attachment')
        : fileName;
    final tooltip = exists
        ? (locale == 'ar' ? 'فتح $label' : 'Open $label')
        : (locale == 'ar' ? 'الملف غير متاح: $label' : 'File unavailable: $label');
    final open = exists && widget.onOpen != null
        ? () {
            _logNoteEmbedEvent(
              'file_attachment_open_requested',
              widget.block,
              metadata: {
                'embed_offset': widget.embedOffset,
                'media_type': mimeType.isEmpty ? 'unknown' : mimeType.split('/').first,
              },
            );
            widget.onOpen!(widget.block, widget.embedOffset);
          }
        : null;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final availableWidth = constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : math.max(160.0, MediaQuery.sizeOf(context).width - 40).toDouble();
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: availableWidth),
              child: Semantics(
                key: ValueKey('note-file-attachment-${widget.block.id}'),
                label: label,
                button: true,
                enabled: open != null,
                onTap: open,
                child: Tooltip(
                  message: tooltip,
                  child: Material(
                    color: exists
                        ? scheme.surfaceContainerLow
                        : scheme.surfaceContainerHighest,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                      side: BorderSide(
                        color: _selected ? scheme.primary : scheme.outlineVariant,
                        width: _selected ? 2 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: open,
                      borderRadius: BorderRadius.circular(11),
                      child: Padding(
                        padding: const EdgeInsetsDirectional.fromSTEB(10, 8, 12, 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              _fileIcon(
                                fileName,
                                widget.block.data['mime_type']?.toString() ?? '',
                              ),
                              size: 20,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              fit: FlexFit.loose,
                              child: Text(
                                label,
                                softWrap: true,
                                maxLines: null,
                                overflow: TextOverflow.visible,
                                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                      color: scheme.onSurface,
                                      fontWeight: FontWeight.w600,
                                    ),
                              ),
                            ),
                            if (open != null) ...[
                              const SizedBox(width: 8),
                              Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                                color: scheme.onSurfaceVariant,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _NoteLinkEmbed extends StatelessWidget {
  const _NoteLinkEmbed({
    required this.block,
    required this.embedOffset,
    required this.readOnly,
    this.onOpen,
    this.onEditSource,
  });

  final NoteBlock block;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onOpen;
  final NoteEmbedSourceAction? onEditSource;

  void _open() {
    if (onOpen == null) return;
    _logNoteEmbedEvent(
      'external_link_open_requested',
      block,
      metadata: {
        'embed_offset': embedOffset,
        'link_available': true,
      },
    );
    onOpen!(block, embedOffset);
  }

  @override
  Widget build(BuildContext context) {
    final title = block.data['text']?.toString().trim() ?? '';
    final url = block.data['url']?.toString().trim() ?? '';
    final label = title.isEmpty ? url : title;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: InkWell(
        key: ValueKey('note-link-${block.id}'),
        onTap: onOpen == null ? null : _open,
        onLongPress: readOnly ? null : () => onEditSource?.call(block),
        child: Text(
          label.isEmpty ? 'رابط' : label,
          style: TextStyle(
            color: colors.primary,
            decoration: TextDecoration.underline,
            decorationColor: colors.primary.withValues(alpha: .65),
          ),
          textDirection: TextDirection.ltr,
        ),
      ),
    );
  }
}

class _NotePageLinkEmbed extends StatelessWidget {
  const _NotePageLinkEmbed({
    required this.block,
    required this.embedOffset,
    required this.readOnly,
    this.onOpen,
    this.onEditSource,
  });

  final NoteBlock block;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onOpen;
  final NoteEmbedSourceAction? onEditSource;

  void _open() {
    if (onOpen == null) return;
    _logNoteEmbedEvent(
      'page_link_open_requested',
      block,
      metadata: {
        'embed_offset': embedOffset,
        if (_privateTargetNoteReference(block) != null)
          'target_note_ref': _privateTargetNoteReference(block),
        'target_missing': (block.data['target_page_id']?.toString().trim() ?? '').isEmpty,
        'heading_present': (block.data['wiki_heading']?.toString().trim() ?? '').isNotEmpty,
      },
    );
    onOpen!(block, embedOffset);
  }

  @override
  Widget build(BuildContext context) {
    final alias = block.data['text']?.toString().trim() ?? '';
    final pageTitle = block.data['target_page_title']?.toString().trim() ?? '';
    final title = alias.isNotEmpty ? alias : pageTitle;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: InkWell(
        key: ValueKey('note-page-link-${block.id}'),
        onTap: onOpen == null ? null : _open,
        onLongPress: readOnly ? null : () => onEditSource?.call(block),
        child: Text(
          title.isEmpty ? 'صفحة مرتبطة' : title,
          style: TextStyle(
            color: colors.primary,
            decoration: TextDecoration.underline,
            decorationColor: colors.primary.withValues(alpha: .65),
          ),
        ),
      ),
    );
  }
}

class _NotePageEmbed extends StatelessWidget {
  const _NotePageEmbed({
    required this.block,
    required this.embedOffset,
    required this.readOnly,
    this.onOpen,
    this.onEditSource,
  });

  final NoteBlock block;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onOpen;
  final NoteEmbedSourceAction? onEditSource;

  void _open() {
    if (onOpen == null) return;
    _logNoteEmbedEvent(
      'note_embed_open_requested',
      block,
      metadata: {
        'embed_offset': embedOffset,
        'target_missing': (block.data['target_page_id']?.toString().trim() ?? '').isEmpty,
        if (_privateTargetNoteReference(block) != null)
          'target_note_ref': _privateTargetNoteReference(block),
      },
    );
    onOpen!(block, embedOffset);
  }

  @override
  Widget build(BuildContext context) {
    final rawAlias = block.data['text']?.toString().trim() ?? '';
    final title = rawAlias.isNotEmpty
        ? rawAlias
        : block.data['target_page_title']?.toString().trim() ?? '';
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: InkWell(
        key: ValueKey('note-embed-link-${block.id}'),
        onTap: onOpen == null ? null : _open,
        onLongPress: readOnly ? null : () => onEditSource?.call(block),
        child: Text(
          title.isEmpty ? 'ملاحظة مضمنة' : title,
          style: TextStyle(
            color: colors.primary,
            decoration: TextDecoration.underline,
            decorationColor: colors.primary.withValues(alpha: .65),
          ),
        ),
      ),
    );
  }
}

class _NoteCalloutEmbed extends StatefulWidget {
  const _NoteCalloutEmbed({
    required this.block,
    required this.controller,
    required this.embedOffset,
    required this.readOnly,
    this.onEditSource,
  });

  final NoteBlock block;
  final QuillController controller;
  final int embedOffset;
  final bool readOnly;
  final NoteEmbedSourceAction? onEditSource;

  @override
  State<_NoteCalloutEmbed> createState() => _NoteCalloutEmbedState();
}

class _NoteCalloutEmbedState extends State<_NoteCalloutEmbed> {
  late bool _collapsed;

  @override
  void initState() {
    super.initState();
    _collapsed = widget.block.data['collapsed'] == true;
  }

  @override
  void didUpdateWidget(covariant _NoteCalloutEmbed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block.data['collapsed'] != widget.block.data['collapsed']) {
      _collapsed = widget.block.data['collapsed'] == true;
    }
  }

  void _toggleCollapsed(bool collapsed) {
    final updated = Map<String, dynamic>.from(widget.block.data)
      ..['collapsed'] = collapsed;
    final replaced = _replaceEmbed(
      controller: widget.controller,
      block: widget.block,
      embedType: NoteQuillDocumentCodec.calloutEmbedType,
      embedOffset: widget.embedOffset,
      data: updated,
    );
    if (!replaced) return;
    _logNoteEmbedEvent(
      'callout_collapse_toggled',
      widget.block,
      metadata: {'collapsed': collapsed},
    );
    if (mounted) setState(() => _collapsed = collapsed);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final locale = Localizations.maybeLocaleOf(context)?.languageCode ?? 'en';
    final block = widget.block;
    final data = block.data;
    final text = data['text']?.toString() ?? '';
    final type = data['callout_type']?.toString().toLowerCase() ?? 'note';
    final iconKey = data['callout_icon']?.toString() ?? _iconKeyForType(type);
    final customTitle = data['callout_title']?.toString().trim() ?? '';
    final title = customTitle.isNotEmpty
        ? customTitle
        : _defaultTitle(type, isArabic: locale == 'ar');
    final foldable = data['callout_foldable'] == true;
    final collapsed = _collapsed;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = _calloutAccent(type, colors, isDark: isDark);

    final heading = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_calloutIcon(iconKey), color: accent, size: 19),
        const SizedBox(width: 7),
        Text(
          title,
          style: TextStyle(
            color: accent,
            fontWeight: FontWeight.w800,
            fontSize: 13,
          ),
        ),
      ],
    );

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4),
      padding: const EdgeInsetsDirectional.fromSTEB(10, 4, 4, 4),
      decoration: BoxDecoration(
        color: Colors.transparent,
        border: BorderDirectional(
          start: BorderSide(color: accent, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  key: ValueKey('note-callout-header-${block.id}'),
                  onTap: widget.readOnly ? null : () => widget.onEditSource?.call(block),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: heading,
                  ),
                ),
              ),
              if (foldable && !widget.readOnly)
                IconButton(
                  tooltip: collapsed ? 'توسيع التنبيه' : 'طي التنبيه',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(width: 32, height: 32),
                  icon: Icon(
                    collapsed ? Icons.chevron_right : Icons.expand_more,
                    color: colors.onSurfaceVariant,
                    size: 19,
                  ),
                  onPressed: () => _toggleCollapsed(!collapsed),
                )
              else if (foldable)
                Icon(
                  collapsed ? Icons.chevron_right : Icons.expand_more,
                  color: colors.onSurfaceVariant,
                  size: 19,
                ),
            ],
          ),
          if (!collapsed) ...[
            const SizedBox(height: 3),
            InkWell(
              key: ValueKey('note-callout-open-${block.id}'),
              onTap: widget.readOnly ? null : () => widget.onEditSource?.call(block),
              borderRadius: BorderRadius.circular(4),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  text.isEmpty ? 'اضغط لإضافة محتوى التنبيه...' : text,
                  style: TextStyle(
                    color: text.isEmpty ? colors.onSurfaceVariant : colors.onSurface,
                    height: 1.6,
                  ),
                  textDirection: RegExp(r'[\u0600-\u06FF]').hasMatch(text)
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Color _calloutAccent(String type, ColorScheme colors, {required bool isDark}) {
    return switch (type) {
      'note' || 'info' => colors.primary,
      'abstract' || 'summary' || 'tldr' => colors.secondary,
      'todo' => colors.tertiary,
      'tip' || 'hint' => isDark ? Colors.teal.shade200 : Colors.teal.shade800,
      'important' => isDark
          ? Colors.deepOrange.shade200
          : Colors.deepOrange.shade800,
      'success' || 'check' || 'done' => isDark
          ? Colors.green.shade200
          : Colors.green.shade800,
      'question' || 'help' || 'faq' => isDark
          ? Colors.deepPurple.shade200
          : Colors.deepPurple.shade800,
      'warning' || 'caution' || 'attention' => isDark
          ? Colors.orange.shade200
          : Colors.orange.shade800,
      'failure' || 'fail' || 'missing' || 'danger' || 'error' || 'bug' =>
        colors.error,
      'example' => isDark ? Colors.indigo.shade200 : Colors.indigo.shade800,
      'quote' || 'cite' => isDark ? Colors.blueGrey.shade200 : Colors.blueGrey.shade800,
      _ => colors.primary,
    };
  }

  String _iconKeyForType(String type) => switch (type) {
        'warning' || 'caution' || 'attention' || 'danger' || 'error' ||
        'failure' || 'fail' || 'bug' => 'warning',
        'tip' || 'hint' => 'tip',
        'success' || 'check' || 'done' => 'success',
        'question' || 'help' || 'faq' => 'question',
        'important' => 'important',
        'example' => 'example',
        _ => 'info',
      };

  String _defaultTitle(String type, {required bool isArabic}) {
    if (!isArabic) return type.toUpperCase();
    return switch (type) {
      'note' || 'info' => 'ملاحظة',
      'abstract' || 'summary' || 'tldr' => 'ملخص',
      'todo' => 'للتنفيذ',
      'tip' || 'hint' => 'نصيحة',
      'important' => 'مهم',
      'success' || 'check' || 'done' => 'نجاح',
      'question' || 'help' || 'faq' => 'سؤال',
      'warning' || 'caution' || 'attention' => 'تحذير',
      'failure' || 'fail' || 'missing' => 'إخفاق',
      'danger' || 'error' || 'bug' => 'خطر',
      'example' => 'مثال',
      'quote' || 'cite' => 'اقتباس',
      _ => type.toUpperCase(),
    };
  }

  IconData _calloutIcon(String value) => switch (value) {
        'warning' => Icons.warning_amber_rounded,
        'tip' => Icons.lightbulb_outline_rounded,
        'success' => Icons.check_circle_outline_rounded,
        'question' => Icons.help_outline_rounded,
        'important' => Icons.priority_high_rounded,
        'example' => Icons.science_outlined,
        _ => Icons.info_outline_rounded,
      };
}

class _UnsupportedEmbedPlaceholder extends StatelessWidget {
  const _UnsupportedEmbedPlaceholder();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.all(12),
        child: Text('عنصر مخصص غير معروف'),
      );
}

class NoteUnknownEmbedBuilder extends EmbedBuilder {
  const NoteUnknownEmbedBuilder({
    this.onDelete,
    this.onEditSource,
  });

  final NoteQuillEmbedAction? onDelete;
  final NoteEmbedSourceAction? onEditSource;

  @override
  String get key => 'observant_unknown_fallback';

  @override
  Widget build(BuildContext context, EmbedContext embedContext) {
    final block = _decode(embedContext);
    if (block == null) return const _UnsupportedEmbedPlaceholder();
    return _NoteUnknownEmbed(
      block: block,
      controller: embedContext.controller,
      embedOffset: embedContext.node.documentOffset,
      readOnly: embedContext.readOnly,
      onDelete: onDelete,
      onEditSource: onEditSource,
    );
  }
}

class _NoteUnknownEmbed extends StatelessWidget {
  const _NoteUnknownEmbed({
    required this.block,
    required this.controller,
    required this.embedOffset,
    required this.readOnly,
    this.onDelete,
    this.onEditSource,
  });

  final NoteBlock block;
  final QuillController controller;
  final int embedOffset;
  final bool readOnly;
  final NoteQuillEmbedAction? onDelete;
  final NoteEmbedSourceAction? onEditSource;

  @override
  Widget build(BuildContext context) {
    if (block.type == 'markdown_source') {
      return _NoteRichDocumentEmbed(
        block: block,
        readOnly: readOnly,
        onEditSource: onEditSource,
      );
    }
    final colors = Theme.of(context).colorScheme;
    final text = block.data['text']?.toString().trim() ?? '';
    final summary = text.isNotEmpty
        ? text
        : block.data.entries
            .where((entry) => !entry.key.startsWith('_'))
            .take(3)
            .map((entry) => '${entry.key}: ${entry.value}')
            .join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Container(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 6, 6, 6),
        decoration: BoxDecoration(
          color: Colors.transparent,
          border: BorderDirectional(
            start: BorderSide(color: colors.outlineVariant, width: 1.5),
          ),
        ),
        child: Row(
          children: [
            Icon(Icons.widgets_outlined, color: colors.onSurfaceVariant),
            const SizedBox(width: 10),
            Expanded(
              child: InkWell(
                key: ValueKey('note-unknown-open-${block.id}'),
                onTap: readOnly ? null : () => onEditSource?.call(block),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        block.type,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (summary.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(
                            summary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
                          ),
                        ),
                      const SizedBox(height: 2),
                      Text(
                        readOnly
                            ? 'يُحفظ هذا العنصر كما هو.'
                            : 'اضغط لتحرير مصدر العنصر داخل المستند.',
                        style: TextStyle(color: colors.onSurfaceVariant, fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!readOnly)
              IconButton(
                tooltip: 'حذف العنصر',
                visualDensity: VisualDensity.compact,
                onPressed: () => _confirmDelete(
                  context,
                  controller: controller,
                  block: block,
                  embedType: 'observant_unknown',
                  embedOffset: embedOffset,
                  onDelete: onDelete,
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 19),
              ),
          ],
        ),
      ),
    );
  }
}

/// Math.tex treats raw source newlines as whitespace. Convert a plain
/// multi-line display formula into a gathered environment so each logical
/// line is retained. Existing LaTeX environments and explicit row breaks are
/// left untouched to avoid changing intentional alignment structures.
String _normalizeDisplayMathSource(String source) {
  final trimmed = source.trim();
  if (trimmed.isEmpty) return trimmed;
  if (RegExp(r'\\begin\s*\{').hasMatch(trimmed) ||
      RegExp(r'\\end\s*\{').hasMatch(trimmed) ||
      trimmed.contains(r'\\')) {
    return trimmed;
  }
  final lines = trimmed
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList(growable: false);
  if (lines.length < 2) return trimmed;
  return r'\begin{gathered}' + lines.join(r'\\') + r'\end{gathered}';
}

