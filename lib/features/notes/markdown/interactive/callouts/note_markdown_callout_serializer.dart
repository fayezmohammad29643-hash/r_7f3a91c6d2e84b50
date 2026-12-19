import 'note_markdown_callout_model.dart';

/// Serializes callout edits while retaining syntax not being edited.
abstract final class NoteMarkdownCalloutSerializer {
  static final RegExp _validType = RegExp(r'^[A-Za-z][A-Za-z0-9_-]*$');

  static String serialize(
    NoteMarkdownCalloutModel model, {
    String? calloutType,
    String? title,
    String? body,
  }) {
    final nextType = calloutType ?? model.calloutType;
    final nextTitle = title ?? model.title;
    final nextBody = body ?? model.body;
    if (!_validType.hasMatch(nextType)) {
      throw const FormatException('Callout type must be a valid identifier.');
    }
    if (nextTitle.contains('\n') || nextTitle.contains('\r')) {
      throw const FormatException('Callout title must be a single line.');
    }
    if (nextType == model.calloutType &&
        nextTitle == model.title &&
        (body == null || nextBody == model.body)) {
      return model.rawSource;
    }

    final fold = model.isCollapsible
        ? (model.initiallyExpanded ? '+' : '-')
        : '';
    final separator = nextTitle.isEmpty
        ? ''
        : (model.titleSeparator.isEmpty ? ' ' : model.titleSeparator);
    // The parsed display title is trimmed, but the original source may contain
    // intentional leading/trailing title whitespace. Preserve it whenever the
    // title itself was not edited (for example, during a body-only update).
    final titleSource = title == null || nextTitle == model.title
        ? model.rawSource.substring(
            model.titleRange.start - model.sourceRange.start,
            model.titleRange.end - model.sourceRange.start,
          )
        : nextTitle;
    final header =
        '${model.headerPrefix}[!$nextType]$fold$separator$titleSource';
    final bodySource = body == null || nextBody == model.body
        ? model.bodyRaw
        : _serializeBody(model, nextBody);
    if (bodySource.isEmpty) return header + model.headerLineEnding;
    return header +
        (model.headerLineEnding.isEmpty
            ? model.lineEnding
            : model.headerLineEnding) +
        bodySource;
  }

  static String _serializeBody(NoteMarkdownCalloutModel model, String body) {
    if (body.isEmpty) return '';
    final endsWithNewline = body.endsWith('\n');
    final lines = body.split('\n');
    if (endsWithNewline) lines.removeLast();
    final preferredPrefix = model.bodyLines.isNotEmpty
        ? model.bodyLines.first.prefix
        : model.headerPrefix;
    final output = StringBuffer();
    for (var index = 0; index < lines.length; index++) {
      final prefix = index < model.bodyLines.length
          ? model.bodyLines[index].prefix
          : preferredPrefix;
      output
        ..write(prefix)
        ..write(lines[index]);
      final isLast = index == lines.length - 1;
      final oldEnding = index < model.bodyLines.length
          ? model.bodyLines[index].lineEnding
          : '';
      final shouldEnd = !isLast || endsWithNewline || model.hasFinalLineEnding;
      if (shouldEnd) {
        output.write(oldEnding.isNotEmpty ? oldEnding : model.lineEnding);
      }
    }
    return output.toString();
  }
}
