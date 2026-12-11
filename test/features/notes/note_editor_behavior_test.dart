import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_editor_behavior.dart';

void main() {
  group('findSlashCommandToken', () {
    test('finds a command at the beginning of a block', () {
      final token = findSlashCommandToken('/todo', 5);
      expect(token, isNotNull);
      expect(token!.start, 0);
      expect(token.end, 5);
      expect(token.query, 'todo');
    });

    test('finds a command after whitespace and preserves earlier text', () {
      final token = findSlashCommandToken('Write this /head', 16);
      expect(token, isNotNull);
      expect(token!.start, 11);
      expect(token.query, 'head');
    });

    test('supports localized command queries', () {
      final token = findSlashCommandToken('نص /قائمة', 9);
      expect(token, isNotNull);
      expect(token!.query, 'قائمة');
      expect(token.start, 3);
    });

    test('does not treat URL or word slashes as commands', () {
      expect(findSlashCommandToken('https://example.com', 19), isNull);
      expect(findSlashCommandToken('word/path', 9), isNull);
    });

    test('rejects invalid caret offsets', () {
      expect(findSlashCommandToken('/todo', -1), isNull);
      expect(findSlashCommandToken('/todo', 6), isNull);
    });
  });

  group('detectNoteMarkdownShortcut', () {
    test('recognizes bullet, numbered and quote prefixes', () {
      expect(detectNoteMarkdownShortcut('- item')?.blockType, 'bullet');
      expect(detectNoteMarkdownShortcut('* item')?.blockType, 'bullet');
      expect(detectNoteMarkdownShortcut('+ item')?.blockType, 'bullet');
      expect(detectNoteMarkdownShortcut('1. item')?.blockType, 'numbered');
      expect(detectNoteMarkdownShortcut('2) item')?.blockType, 'numbered');
      expect(detectNoteMarkdownShortcut('> quote')?.blockType, 'quote');
    });

    test('recognizes unchecked and checked task prefixes', () {
      expect(detectNoteMarkdownShortcut('- [ ] task')?.blockType, 'checklist');
      expect(detectNoteMarkdownShortcut('- [ ] task')?.checked, isFalse);
      expect(detectNoteMarkdownShortcut('- [x] task')?.checked, isTrue);
      expect(detectNoteMarkdownShortcut('* [X] task')?.checked, isTrue);
      expect(detectNoteMarkdownShortcut('[ ] task')?.blockType, 'checklist');
      expect(detectNoteMarkdownShortcut('[x] task')?.checked, isTrue);
      expect(detectNoteMarkdownShortcut('[] task')?.blockType, 'checklist');
    });

    test('recognizes all six heading levels', () {
      for (var level = 1; level <= 6; level++) {
        final shortcut = detectNoteMarkdownShortcut('${'#' * level} Heading');
        expect(shortcut?.blockType, 'heading');
        expect(shortcut?.headingLevel, level);
      }
    });

    test('supports escaped prefixes and leaves ordinary content unchanged', () {
      expect(detectNoteMarkdownShortcut(r'\# Literal')?.blockType, 'escaped');
      expect(detectNoteMarkdownShortcut(r'\+ Literal')?.blockType, 'escaped');
      expect(detectNoteMarkdownShortcut('not a shortcut'), isNull);
      expect(detectNoteMarkdownShortcut('ordinary - item'), isNull);
    });

    test('recognizes nested and mixed list prefixes with the right depth', () {
      final nestedBullet = detectNoteMarkdownShortcut('  - nested bullet');
      expect(nestedBullet?.blockType, 'bullet');
      expect(nestedBullet?.indentLevel, 1);
      expect(nestedBullet?.removeLength, 4);

      final nestedNumber = detectNoteMarkdownShortcut('    12) nested step');
      expect(nestedNumber?.blockType, 'numbered');
      expect(nestedNumber?.indentLevel, 2);
      expect(nestedNumber?.removeLength, 8);

      final nestedTask = detectNoteMarkdownShortcut('\t+ [X] nested task');
      expect(nestedTask?.blockType, 'checklist');
      expect(nestedTask?.checked, isTrue);
      expect(nestedTask?.indentLevel, 1);

      final nestedQuote = detectNoteMarkdownShortcut('> > quoted detail');
      expect(nestedQuote?.blockType, 'quote');
      expect(nestedQuote?.indentLevel, 1);
    });
  });

  group('Obsidian callout headers', () {
    test('recognizes callout type, optional title, and fold direction', () {
      final normal = detectNoteCalloutMarkdownShortcut('[!NOTE] ملاحظة');
      expect(normal?.type, 'note');
      expect(normal?.title, 'ملاحظة');
      expect(normal?.foldable, isFalse);
      expect(normal?.collapsed, isFalse);

      final collapsed = detectNoteCalloutMarkdownShortcut('> [!WARNING]- تنبيه');
      expect(collapsed?.type, 'warning');
      expect(collapsed?.title, 'تنبيه');
      expect(collapsed?.foldable, isTrue);
      expect(collapsed?.collapsed, isTrue);

      final expanded = detectNoteCalloutMarkdownShortcut('[!CUSTOM]+ Details');
      expect(expanded?.type, 'custom');
      expect(expanded?.foldable, isTrue);
      expect(expanded?.collapsed, isFalse);
    });

    test('rejects incomplete or malformed callout headers', () {
      expect(detectNoteCalloutMarkdownShortcut('[!note'), isNull);
      expect(detectNoteCalloutMarkdownShortcut('[!] title'), isNull);
      expect(detectNoteCalloutMarkdownShortcut('prefix [!note]'), isNull);
    });
  });

  group('detectNoteInlineMarkdownShortcut', () {
    test('recognizes highlight markers without consuming adjacent text', () {
      final shortcut = detectNoteInlineMarkdownShortcut('قبل ==مهم==', 11);
      expect(shortcut, isNotNull);
      expect(shortcut!.kind, 'highlight');
      expect(shortcut.text, 'مهم');
      expect(shortcut.start, 4);
    });

    test('recognizes links and preserves the target URL', () {
      final value = '[موقع](https://example.com)';
      final shortcut = detectNoteInlineMarkdownShortcut(value, value.length);
      expect(shortcut, isNotNull);
      expect(shortcut!.kind, 'link');
      expect(shortcut.text, 'موقع');
      expect(shortcut.url, 'https://example.com');
    });

    test('recognizes bold using asterisks and underscores', () {
      for (final value in ['**عريض**', '__عريض__']) {
        final shortcut = detectNoteInlineMarkdownShortcut(value, value.length);
        expect(shortcut?.kind, 'bold', reason: value);
        expect(shortcut?.text, 'عريض', reason: value);
      }
    });

    test('recognizes combined bold and italic before shorter wrappers', () {
      for (final value in ['***عريض ومائل***', '___عريض ومائل___']) {
        final shortcut = detectNoteInlineMarkdownShortcut(value, value.length);
        expect(shortcut?.kind, 'bold_italic', reason: value);
        expect(shortcut?.text, 'عريض ومائل', reason: value);
      }
    });

    test('recognizes italic using asterisks and underscores', () {
      for (final value in ['*مائل*', '_مائل_']) {
        final shortcut = detectNoteInlineMarkdownShortcut(value, value.length);
        expect(shortcut?.kind, 'italic', reason: value);
        expect(shortcut?.text, 'مائل', reason: value);
      }
    });

    test('does not treat underscore identifiers as italic or bold', () {
      expect(detectNoteInlineMarkdownShortcut('variable_name_', 14), isNull);
      expect(detectNoteInlineMarkdownShortcut('variable__name__', 16), isNull);
      expect(detectNoteInlineMarkdownShortcut('نص_اسم_', 7), isNull);
    });

    test('recognizes strikethrough and inline code', () {
      final strike = '~~نص مشطوب~~';
      final code = '`print(1)`';
      expect(
        detectNoteInlineMarkdownShortcut(strike, strike.length)?.kind,
        'strikethrough',
      );
      expect(
        detectNoteInlineMarkdownShortcut(code, code.length)?.kind,
        'inline_code',
      );
    });

    test('recognizes underline, superscript, and subscript HTML forms', () {
      for (final entry in <String, String>{
        '<u>تحته خط</u>': 'underline',
        'X<sup>2</sup>': 'superscript',
        'H<sub>2</sub>': 'subscript',
      }.entries) {
        final shortcut = detectNoteInlineMarkdownShortcut(entry.key, entry.key.length);
        expect(shortcut?.kind, entry.value, reason: entry.key);
      }
    });

    test('recognizes Obsidian caret and tilde script syntax', () {
      final superscript = detectNoteInlineMarkdownShortcut('x^2^', 4);
      final subscript = detectNoteInlineMarkdownShortcut('H~2~', 4);

      expect(superscript?.kind, 'superscript');
      expect(superscript?.text, '2');
      expect(subscript?.kind, 'subscript');
      expect(subscript?.text, '2');
    });

    test('commits terminal exponents without moving the caret before whitespace', () {
      final shortcut = detectNoteInlineMarkdownShortcut('mc^2 ', 5);

      expect(shortcut?.kind, 'superscript');
      expect(shortcut?.start, 2);
      expect(shortcut?.end, 5);
      expect(shortcut?.text, '2 ');
      expect(shortcut?.formatLength, 1);
    });

    test('does not convert unclosed, escaped, or whitespace-wrapped Markdown', () {
      expect(detectNoteInlineMarkdownShortcut('==غير مكتمل', 11), isNull);
      expect(detectNoteInlineMarkdownShortcut(r'\==literal==', 12), isNull);
      expect(detectNoteInlineMarkdownShortcut('[label](url', 11), isNull);
      expect(detectNoteInlineMarkdownShortcut('** نص **', 8), isNull);
      expect(detectNoteInlineMarkdownShortcut('_ مائل_', 7), isNull);
    });
  });

  group('fenced code and horizontal rules', () {
    test('recognizes backtick and tilde fences with optional language', () {
      expect(detectNoteCodeFenceShortcut('```')?.language, '');
      expect(detectNoteCodeFenceShortcut('```dart')?.language, 'dart');
      expect(detectNoteCodeFenceShortcut('````c++')?.language, 'c++');
      expect(detectNoteCodeFenceShortcut('```c#')?.language, 'c#');
      expect(detectNoteCodeFenceShortcut('~~~python')?.marker, '~~~');
      expect(detectNoteCodeFenceShortcut('~~~python')?.length, 3);
      expect(detectNoteCodeFenceShortcut('```not valid'), isNull);
    });

    test('recognizes horizontal-rule variants with optional internal spaces', () {
      expect(isNoteMarkdownHorizontalRule('---'), isTrue);
      expect(isNoteMarkdownHorizontalRule('***'), isTrue);
      expect(isNoteMarkdownHorizontalRule('___'), isTrue);
      expect(isNoteMarkdownHorizontalRule('- - -'), isTrue);
      expect(isNoteMarkdownHorizontalRule('* * *'), isTrue);
      expect(isNoteMarkdownHorizontalRule('--'), isFalse);
      expect(isNoteMarkdownHorizontalRule('--- text'), isFalse);
    });
  });
}
