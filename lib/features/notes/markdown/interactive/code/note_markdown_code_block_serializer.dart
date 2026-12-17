import '../../note_markdown_ast.dart';
import 'note_markdown_code_block_model.dart';

enum NoteMarkdownCodeBlockSerializationErrorCode {
  staleModel, sourceMismatch, invalidLanguage, fenceCollision,
}

class NoteMarkdownCodeBlockSerializationException implements Exception {
  const NoteMarkdownCodeBlockSerializationException(this.code, this.message);
  final NoteMarkdownCodeBlockSerializationErrorCode code;
  final String message;
}

class NoteMarkdownCodeBlockReplacement {
  const NoteMarkdownCodeBlockReplacement({
    required this.range, required this.expectedSource, required this.replacement,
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
      RegExp(r'\r\n|\r|\n'), model.lineEnding);
    final replacement = normalized.isEmpty || normalized.endsWith(model.lineEnding)
        ? normalized : normalized + model.lineEnding;
    final pattern = RegExp(
      r'^[ \t]{0,3}' + RegExp.escape(model.fenceCharacter) +
      '{' + model.fenceLength.toString() + r',}[ \t]*$');
    if (replacement.split('\n').any(pattern.hasMatch)) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.fenceCollision,
        'The replacement contains a line that would close the active fence.',
      );
    }
    return NoteMarkdownCodeBlockReplacement(
      range: model.contentRange, expectedSource: model.contentSnapshot,
      replacement: replacement);
  }

  static NoteMarkdownCodeBlockReplacement language({
    required NoteMarkdownCodeBlockModel model,
    required String currentSource,
    required int currentRevision,
    required String newLanguage,
  }) {
    _validate(model, currentSource, currentRevision);
    final value = newLanguage.trim();
    if (model.languageTokenRange == null && model.languageInsertionOffset < 0) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.invalidLanguage,
        'The existing info string is metadata, not a proven language slot.',
      );
    }
    if (value.isNotEmpty && !RegExp(r'^[A-Za-z0-9_+.-]+
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.invalidLanguage,
        'The language identifier contains unsupported characters.',
      );
    }
    final range = model.languageTokenRange ?? NoteMarkdownSourceRange(
      model.languageInsertionOffset, model.languageInsertionOffset);
    return NoteMarkdownCodeBlockReplacement(
      range: range,
      expectedSource: model.languageTokenRange == null
          ? '' : currentSource.substring(range.start, range.end),
      replacement: value);
  }

  static void _validate(
    NoteMarkdownCodeBlockModel model, String source, int revision) {
    if (revision != model.revision) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.staleModel,
        'The model belongs to an older document revision.');
    }
    final r = model.blockRange;
    if (r.start < 0 || r.end < r.start || r.end > source.length ||
        source.substring(r.start, r.end) != model.sourceSnapshot ||
        model.contentRange.start < r.start ||
        model.contentRange.end > r.end ||
        model.contentRange.end < model.contentRange.start) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.sourceMismatch,
        'The current source no longer matches the mapped block.');
    }
  }
}
).hasMatch(value)) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.invalidLanguage,
        'The language identifier contains unsupported characters.',
      );
    }
    final range = model.languageTokenRange ?? NoteMarkdownSourceRange(
      model.languageInsertionOffset, model.languageInsertionOffset);
    return NoteMarkdownCodeBlockReplacement(
      range: range,
      expectedSource: model.languageTokenRange == null
          ? '' : currentSource.substring(range.start, range.end),
      replacement: value);
  }

  static void _validate(
    NoteMarkdownCodeBlockModel model, String source, int revision) {
    if (revision != model.revision) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.staleModel,
        'The model belongs to an older document revision.');
    }
    final r = model.blockRange;
    if (r.start < 0 || r.end < r.start || r.end > source.length ||
        source.substring(r.start, r.end) != model.sourceSnapshot ||
        model.contentRange.start < r.start ||
        model.contentRange.end > r.end ||
        model.contentRange.end < model.contentRange.start) {
      throw const NoteMarkdownCodeBlockSerializationException(
        NoteMarkdownCodeBlockSerializationErrorCode.sourceMismatch,
        'The current source no longer matches the mapped block.');
    }
  }
}
