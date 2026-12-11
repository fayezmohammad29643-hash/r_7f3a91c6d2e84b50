import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_page_metadata_codec.dart';

void main() {
  group('NotePageMetadataCodec', () {
    test('normalizes aliases, removes duplicate names and excludes page title', () {
      final aliases = NotePageMetadataCodec.normalizeAliases(
        ['  Project   Plan ', 'project plan', 'Annual Review', 'Main Note'],
        title: 'Main Note',
      );

      expect(aliases, ['Project Plan', 'Annual Review']);
    });

    test('normalizes property keys and ignores empty values and duplicates', () {
      final properties = NotePageMetadataCodec.normalizeProperties({
        ' Status ': ' In Progress ',
        'status': 'Completed',
        'priority': ' High ',
        'empty': '   ',
        '   ': 'ignored',
      });

      expect(properties, {'Status': 'In Progress', 'priority': 'High'});
    });

    test('parses typed values for Properties', () {
      expect(NotePageMetadataCodec.parseEditorValue('text', '  note  '), 'note');
      expect(NotePageMetadataCodec.parseEditorValue('list', 'one, two\nthree'), ['one', 'two', 'three']);
      expect(NotePageMetadataCodec.parseEditorValue('tags', 'study, work'), ['study', 'work']);
      expect(NotePageMetadataCodec.parseEditorValue('number', '12.5'), 12.5);
      expect(NotePageMetadataCodec.parseEditorValue('number', 'NaN'), isNull);
      expect(NotePageMetadataCodec.parseEditorValue('number', 'Infinity'), isNull);
      expect(NotePageMetadataCodec.parseEditorValue('checkbox', 'false'), isFalse);
      expect(NotePageMetadataCodec.parseEditorValue('date', '2026-12-01'), '2026-12-01');
      expect(NotePageMetadataCodec.parseEditorValue('date', '2026-13-40'), isNull);
      expect(NotePageMetadataCodec.parseEditorValue('datetime', 'not-a-date'), isNull);
    });

    test('normalizes typed properties and rejects duplicate or invalid entries', () {
      final values = NotePageMetadataCodec.normalizeTypedProperties([
        const NotePagePropertyValue(key: 'Status', type: 'text', value: ' Active '),
        const NotePagePropertyValue(key: 'status', type: 'text', value: 'Done'),
        const NotePagePropertyValue(key: 'Tags', type: 'tags', value: ['study', ' work ']),
        const NotePagePropertyValue(key: 'Broken', type: 'number', value: 'not numeric'),
      ]);

      expect(values, hasLength(2));
      expect(values.first.value, 'Active');
      expect(values.last.value, ['study', 'work']);
    });

    test('uses normalized identifiers for stable alias and property lookup', () {
      expect(NotePageMetadataCodec.normalizeIdentifier('  Work   Projects '), 'work projects');
      expect(NotePageMetadataCodec.normalizeIdentifier('قراءة'), 'قراءة');
    });
  });
}
