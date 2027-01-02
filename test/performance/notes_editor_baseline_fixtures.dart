import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;

/// Immutable Markdown inputs shared by the TextField baseline and later
/// CodeMirror comparison. The generator is deterministic and contains no
/// locale, clock, random, database, or network-dependent values.
class NotesEditorBaselineFixture {
  const NotesEditorBaselineFixture({
    required this.id,
    required this.label,
    required this.markdown,
    required this.profile,
  });

  final String id;
  final String label;
  final String markdown;
  final String profile;

  String get sha256 => crypto.sha256.convert(utf8.encode(markdown)).toString();

  int get utf8Bytes => utf8.encode(markdown).length;

  /// Dart String.length is the UTF-16 code-unit count used by TextField and
  /// required by the future CodeMirror/Dart editing contract.
  int get utf16CodeUnits => markdown.length;

  int get lineCount => '\n'.allMatches(markdown).length + 1;
}

String _paragraph(int index) {
  final number = index + 1;
  return 'فقرة رقم $number: يحتوي هذا السطر على نص عربي ومختلط English، '
      'وتشكيل اختباري، ورابط [مرجعي](https://example.invalid/notes/$number'
      '?source=baseline&view=markdown)، ورمز 🧭، وقيمة '
      '`inline_code_$number` لقياس تحرير النص كما هو.';
}

String _smallMarkdown() => <String>[
  '# Small note | ملاحظة صغيرة',
  '',
  'هذه عينة قصيرة وثابتة لقياس محرر Markdown الحالي.',
  '',
  'English paragraph with a [local reference](https://example.invalid/small) '
      'and **bold** text.',
  '',
  '- [ ] مراجعة الفقرة الأولى',
  '- [x] Confirm the source remains Markdown.',
  '',
  'مرحبا Observant 🧭 — 12345.',
  '',
  '```text',
  'baseline = "TextField";',
  '```',
].join('\n');

String _mediumMarkdown() => List<String>.generate(32, (index) {
  final number = index + 1;
  return <String>[
    '## Section $number — قسم $number',
    '',
    _paragraph(index),
    '',
    '- [ ] Review item $number',
    '- Keep the original Markdown source.',
    '',
  ].join('\n');
}).join('\n');

String _largeMarkdown() => List<String>.generate(180, (index) {
  final number = index + 1;
  return <String>[
    '## Long document section $number',
    '',
    _paragraph(index),
    '',
    'This paragraph keeps a stable English continuation for long-document '
        'editing and cursor movement near the beginning, middle, and end.',
    '',
    '- [ ] Task $number',
    '- [x] Stable repeated list content',
    '',
  ].join('\n');
}).join('\n');

String _denseMarkdown() => List<String>.generate(48, (index) {
  final number = index + 1;
  return <String>[
    '## Dense block $number — كتلة مركزة',
    '',
    _paragraph(index),
    '',
    '| Field | Value | Status |',
    '|:--|:--|:--|',
    '| `record_id` | `$number` | **ready** |',
    '| اتجاه النص | RTL / LTR | verified |',
    '',
    '```dart',
    'final sample$number = <String>[',
    '  "مرحبا",',
    '  "Observant",',
    '  "emoji 🧭",',
    '];',
    '```',
    '',
    '- [ ] مراجعة العنصر $number',
    '- [x] Check mixed-direction content',
    '',
    '> [!NOTE]',
    '> A callout with Arabic and English content for dense Markdown fixtures.',
    '',
    '[Open reference](https://example.invalid/dense/$number)',
    '',
    r'$',
    'x_{$number} = y^2 + 1',
    r'$',
    '',
    '```mermaid',
    'flowchart TD',
    '  A$number --> B$number',
    '```',
    '',
  ].join('\n');
}).join('\n');

/// This deterministic catalogue is shared by the TextField and follow-on
/// CodeMirror baselines; keep its IDs and source content platform-independent.
/// Keep the fixture IDs stable: they are the comparison keys used by future
/// editor implementations and by the archived baseline reports.
final List<NotesEditorBaselineFixture> notesEditorBaselineFixtures =
    List<NotesEditorBaselineFixture>.unmodifiable(<NotesEditorBaselineFixture>[
      NotesEditorBaselineFixture(
        id: 'small',
        label: 'Small note',
        profile:
            'short paragraphs, mixed Arabic/English, short lists, link, code',
        markdown: _smallMarkdown(),
      ),
      NotesEditorBaselineFixture(
        id: 'medium',
        label: 'Medium note',
        profile: '32 sections with mixed-language paragraphs and task lists',
        markdown: _mediumMarkdown(),
      ),
      NotesEditorBaselineFixture(
        id: 'large',
        label: 'Large note',
        profile: '180 sections with long paragraphs and repeated lists',
        markdown: _largeMarkdown(),
      ),
      NotesEditorBaselineFixture(
        id: 'dense',
        label: 'Dense Markdown note',
        profile:
            'tables, links, code fences, lists, callouts, math and Mermaid',
        markdown: _denseMarkdown(),
      ),
    ]);

int safeUtf16InsertionOffset(String text, int proposedOffset) {
  final offset = proposedOffset.clamp(0, text.length).toInt();
  if (offset > 0 && offset < text.length) {
    final before = text.codeUnitAt(offset - 1);
    final after = text.codeUnitAt(offset);
    final splitsSurrogatePair =
        before >= 0xD800 &&
        before <= 0xDBFF &&
        after >= 0xDC00 &&
        after <= 0xDFFF;
    if (splitsSurrogatePair) return offset - 1;
  }
  return offset;
}
