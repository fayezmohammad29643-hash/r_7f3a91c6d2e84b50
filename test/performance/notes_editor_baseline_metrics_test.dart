import 'package:flutter_test/flutter_test.dart';

import 'notes_editor_baseline_fixtures.dart';
import 'notes_editor_baseline_metrics.dart';

void main() {
  group('Notes editor baseline fixtures', () {
    test('fixture IDs and generated content are stable and non-empty', () {
      expect(
        notesEditorBaselineFixtures.map((fixture) => fixture.id).toList(),
        <String>['small', 'medium', 'large', 'dense'],
      );
      for (final fixture in notesEditorBaselineFixtures) {
        expect(fixture.markdown, isNotEmpty);
        expect(fixture.utf8Bytes, greaterThan(0));
        expect(fixture.utf16CodeUnits, greaterThan(0));
        expect(fixture.lineCount, greaterThan(1));
        expect(fixture.sha256, hasLength(64));
      }
    });

    test(
      'fixture scale increases and dense input covers rich Markdown syntax',
      () {
        final fixtures = notesEditorBaselineFixtures;
        expect(fixtures[0].utf8Bytes, lessThan(fixtures[1].utf8Bytes));
        expect(fixtures[1].utf8Bytes, lessThan(fixtures[2].utf8Bytes));
        expect(fixtures[3].markdown, contains('| Field | Value | Status |'));
        expect(fixtures[3].markdown, contains('```dart'));
        expect(fixtures[3].markdown, contains('```mermaid'));
        expect(fixtures[3].markdown, contains('> [!NOTE]'));
        expect(
          fixtures[3].markdown,
          contains('https://example.invalid/dense/'),
        );
        expect(fixtures[3].markdown, contains(r'$'));
      },
    );

    test('fixture UTF-16 offsets never split a surrogate pair', () {
      const text = 'A🧭B';
      expect(text.length, 4);
      expect(safeUtf16InsertionOffset(text, 2), 1);
      expect(safeUtf16InsertionOffset(text, 3), 3);
      expect(safeUtf16InsertionOffset(text, -5), 0);
      expect(safeUtf16InsertionOffset(text, 99), 4);
    });
  });

  group('Notes editor baseline percentiles', () {
    test('uses nearest-rank p50 and p95 on sorted samples', () {
      final samples = List<int>.generate(20, (index) => 20 - index);
      expect(percentileNearestRank(samples, 0.50), 10);
      expect(percentileNearestRank(samples, 0.95), 19);
      expect(summarizeMicroseconds(samples), <String, Object>{
        'count': 20,
        'p50_us': 10,
        'p95_us': 19,
        'min_us': 1,
        'max_us': 20,
      });
    });

    test('supports signed RSS deltas without clamping them to zero', () {
      expect(summarizeBytes(<int>[-1024, 0, 1024]), <String, Object>{
        'count': 3,
        'p50_bytes': 0,
        'p95_bytes': 1024,
        'min_bytes': -1024,
        'max_bytes': 1024,
      });
    });

    test('rejects empty samples and invalid percentiles', () {
      expect(() => percentileNearestRank(<int>[], 0.5), throwsArgumentError);
      expect(() => percentileNearestRank(<int>[1], 0), throwsArgumentError);
      expect(() => percentileNearestRank(<int>[1], 1.1), throwsArgumentError);
    });
  });
}
