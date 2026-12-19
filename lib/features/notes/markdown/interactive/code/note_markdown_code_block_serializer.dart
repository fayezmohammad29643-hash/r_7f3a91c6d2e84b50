import '../../note_markdown_ast.dart';
import 'note_markdown_code_block_model.dart';

enum NoteMarkdownCodeBlockSerializationErrorCode {
  staleModel,
  sourceMismatch,
  invalidLanguage,
  fenceCollision,
}

class NoteMarkdownCodeBlockSerializationException implements Exception {
  const NoteMarkdownCodeBlockSerializationException(this.code, this.message);

  final NoteMarkdownCodeBlockSerializationErrorCode code;
  final String message;
}

class NoteMarkdownCodeBlockReplacement {
  const NoteMarkdownCodeBlockReplacement({
    required this.range,
    required this.expectedSource,
    required this.replacement,
  });

  final NoteMarkdownSourceRange range;
  final String expectedSource;
  final String replacement;
}

/// Produces a narrowly scoped source replacement; it never mutates a document.
abstract final class NoteMarkdownCodeBlockSerializer {
  static NoteMarkdownCodeBlockReplacement body({
    required NoteMarkdownCodeBlockModel model,
    required String currentSource,
    required int currentRevision,
    required String newContent,
  }) {
    _validate(model, currentSource, currentRevision);
    final normalized = newContent.replaceAll(
      RegExp(r'\r\n|\r|\n'),
      model.lineEnding,
    );
    final replacement =
        normalized.isEmpty || normalized.endsWith(model.lineEnding)
        ? normalized
        : normalized + model.lineEnding;
    final pattern = RegExp(
      r'^[ \t]{0,3}' +
          RegExp.escape(model.fenceCharacter) +
          '{' +
          model.fenceLength.toString() +
          r',}[ \t]*$',
    );
    final collisionText = replacement.replaceAll('\r\n', '\n');
    if (collisionText.split('\n').any(pattern.hasMatch)) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.fenceCollision,
        'The replacement contains a line that would close the active fence.',
      );
    }
    return NoteMarkdownCodeBlockReplacement(
      range: model.contentRange,
      expectedSource: model.contentSnapshot,
      replacement: replacement,
    );
  }

  static NoteMarkdownCodeBlockReplacement language({
    required NoteMarkdownCodeBlockModel model,
    required String currentSource,
    required int currentRevision,
    required String newLanguage,
  }) {
    _validate(model, currentSource, currentRevision);
    final value = newLanguage.trim();
    const specializedLanguages = {
      'math',
      'latex',
      'tex',
      'katex',
      'mermaid',
      'mmd',
      'diagram',
      'chart',
      'flowchart',
      'mindmap',
      'gantt',
      'erd',
      'erdiagram',
      'sequencediagram',
      'classdiagram',
      'statediagram',
    };
    if (specializedLanguages.contains(value.toLowerCase())) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.invalidLanguage,
        'Math and Mermaid language aliases belong to their dedicated editors.',
      );
    }
    final hasControlCharacters = value.codeUnits.any(
      (unit) => unit < 0x20 || unit == 0x7f,
    );
    final containsBacktick =
        model.fenceCharacter == String.fromCharCode(96) &&
        value.contains(String.fromCharCode(96));
    if (value.isNotEmpty &&
        (value.contains(RegExp(r'\s')) ||
            hasControlCharacters ||
            containsBacktick)) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.invalidLanguage,
        'The language identifier contains unsupported characters.',
      );
    }
    final range =
        model.languageTokenRange ??
        NoteMarkdownSourceRange(
          model.languageInsertionOffset,
          model.languageInsertionOffset,
        );
    return NoteMarkdownCodeBlockReplacement(
      range: range,
      expectedSource: model.languageTokenRange == null
          ? ''
          : currentSource.substring(range.start, range.end),
      replacement: value,
    );
  }

  static void _validate(
    NoteMarkdownCodeBlockModel model,
    String source,
    int revision,
  ) {
    if (revision != model.revision) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.staleModel,
        'The model belongs to an older document revision.',
      );
    }
    final range = model.blockRange;
    if (range.start < 0 ||
        range.end < range.start ||
        range.end > source.length ||
        source.substring(range.start, range.end) != model.sourceSnapshot ||
        model.contentRange.start < range.start ||
        model.contentRange.end > range.end ||
        model.contentRange.end < model.contentRange.start) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.sourceMismatch,
        'The current source no longer matches the mapped block.',
      );
    }
  }
}
