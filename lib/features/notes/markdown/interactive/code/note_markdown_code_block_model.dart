import '../../note_markdown_ast.dart';

/// Immutable, revision-bound projection of a fenced block in canonical source.
///
/// All ranges are half-open UTF-16 offsets; this model is never persisted.
class NoteMarkdownCodeBlockModel {
  const NoteMarkdownCodeBlockModel._({
    required this.revision,
    required this.nodeStableId,
    required this.nodeRange,
    required this.blockRange,
    required this.openingFenceLineRange,
    required this.openingFenceTokenRange,
    required this.infoStringRange,
    required this.languageTokenRange,
    required this.languageInsertionOffset,
    required this.contentRange,
    required this.closingFenceLineRange,
    required this.closingFenceTokenRange,
    required this.fenceCharacter,
    required this.fenceLength,
    required this.openingIndentation,
    required this.rawInfoString,
    required this.language,
    required this.sourceSnapshot,
    required this.contentSnapshot,
    required this.lineEnding,
  });

  final int revision;
  final String nodeStableId;
  final NoteMarkdownSourceRange nodeRange;
  final NoteMarkdownSourceRange blockRange;
  final NoteMarkdownSourceRange openingFenceLineRange;
  final NoteMarkdownSourceRange openingFenceTokenRange;
  final NoteMarkdownSourceRange infoStringRange;
  final NoteMarkdownSourceRange? languageTokenRange;
  final int languageInsertionOffset;
  final NoteMarkdownSourceRange contentRange;
  final NoteMarkdownSourceRange closingFenceLineRange;
  final NoteMarkdownSourceRange closingFenceTokenRange;
  final String fenceCharacter;
  final int fenceLength;
  final String openingIndentation;
  final String rawInfoString;
  final String language;
  final String sourceSnapshot;
  final String contentSnapshot;
  final String lineEnding;

  factory NoteMarkdownCodeBlockModel.fromSourceMap({
    required int revision,
    required String nodeStableId,
    required NoteMarkdownSourceRange nodeRange,
    required NoteMarkdownSourceRange blockRange,
    required NoteMarkdownSourceRange openingFenceLineRange,
    required NoteMarkdownSourceRange openingFenceTokenRange,
    required NoteMarkdownSourceRange infoStringRange,
    required NoteMarkdownSourceRange? languageTokenRange,
    required int languageInsertionOffset,
    required NoteMarkdownSourceRange contentRange,
    required NoteMarkdownSourceRange closingFenceLineRange,
    required NoteMarkdownSourceRange closingFenceTokenRange,
    required String fenceCharacter,
    required int fenceLength,
    required String openingIndentation,
    required String rawInfoString,
    required String language,
    required String sourceSnapshot,
    required String contentSnapshot,
    required String lineEnding,
  }) => NoteMarkdownCodeBlockModel._(
    revision: revision,
    nodeStableId: nodeStableId,
    nodeRange: nodeRange,
    blockRange: blockRange,
    openingFenceLineRange: openingFenceLineRange,
    openingFenceTokenRange: openingFenceTokenRange,
    infoStringRange: infoStringRange,
    languageTokenRange: languageTokenRange,
    languageInsertionOffset: languageInsertionOffset,
    contentRange: contentRange,
    closingFenceLineRange: closingFenceLineRange,
    closingFenceTokenRange: closingFenceTokenRange,
    fenceCharacter: fenceCharacter,
    fenceLength: fenceLength,
    openingIndentation: openingIndentation,
    rawInfoString: rawInfoString,
    language: language,
    sourceSnapshot: sourceSnapshot,
    contentSnapshot: contentSnapshot,
    lineEnding: lineEnding,
  );
}
