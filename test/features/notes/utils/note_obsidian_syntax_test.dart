import 'package:flutter_test/flutter_test.dart';
import 'package:observant/features/notes/utils/note_obsidian_syntax.dart';

void main() {
  group('NoteObsidianSyntax', () {
    test('parses wiki links with aliases, headings and embeds', () {
      final links = NoteObsidianSyntax.extractWikiLinks(
        'See [[Project Plan|the plan]] and ![[Research#Sources]].',
      );

      expect(links, hasLength(2));
      expect(links[0].target, 'Project Plan');
      expect(links[0].alias, 'the plan');
      expect(links[0].isEmbed, isFalse);
      expect(links[1].target, 'Research');
      expect(links[1].heading, 'Sources');
      expect(links[1].isEmbed, isTrue);
    });

    test('parses block references and links to a block in the current note', () {
      final links = NoteObsidianSyntax.extractWikiLinks(
        'See [[Research#^method]] and [[#^local-block]].',
      );
      expect(links, hasLength(2));
      expect(links[0].target, 'Research');
      expect(links[0].blockId, 'method');
      expect(links[0].isSelfReference, isFalse);
      expect(links[1].target, isEmpty);
      expect(links[1].blockId, 'local-block');
      expect(links[1].isSelfReference, isTrue);
    });

    test('only promotes a complete wiki-link line to a page card', () {
      final parsed = NoteObsidianSyntax.parseStandaloneWikiLink('  [[مراجعة الأسبوع|الأسبوع]]  ');
      expect(parsed, isNotNull);
      expect(parsed!.target, 'مراجعة الأسبوع');
      expect(parsed.alias, 'الأسبوع');
      expect(NoteObsidianSyntax.parseStandaloneWikiLink('Read [[a note]] now'), isNull);
      expect(NoteObsidianSyntax.parseStandaloneWikiLink('[[One]] [[Two]]'), isNull);
    });

    test('extracts unique Latin, nested and Arabic tags', () {
      final tags = NoteObsidianSyntax.extractTags(
        'Use #Ideas and #ideas, then #work/projects with #قراءة.\n# Heading is not a tag.',
      );

      expect(tags, ['Ideas', 'work/projects', 'قراءة']);
    });

    test('ignores wiki links and tags inside inline code or escaped syntax', () {
      final links = NoteObsidianSyntax.extractWikiLinks(
        r'Use `[[not a link]]` but [[real link]] and \[[escaped link]].',
      );
      expect(links, hasLength(1));
      expect(links.single.target, 'real link');

      final tags = NoteObsidianSyntax.extractTags(
        r'Use `#not-a-tag` and #real-tag with \#escaped-tag.',
      );
      expect(tags, ['real-tag']);
    });

    test('ignores wiki links and tags inside fenced code blocks', () {
      const source = '```md\n[[hidden page]] #hidden-tag\n```\n[[visible page]] #visible-tag';
      expect(NoteObsidianSyntax.extractWikiLinks(source).map((link) => link.target), ['visible page']);
      expect(NoteObsidianSyntax.extractTags(source), ['visible-tag']);
    });

    test('ignores wiki links, tags and completion triggers inside comments', () {
      const source = 'visible %% [[hidden page]] #hidden-tag %% [[real page]] #real-tag';
      expect(NoteObsidianSyntax.extractWikiLinks(source).map((link) => link.target), ['real page']);
      expect(NoteObsidianSyntax.extractTags(source), ['real-tag']);
      expect(
        NoteObsidianSyntax.findSuggestionToken('%% [[hidden', '%% [[hidden'.length),
        isNull,
      );
    });

    test('finds active wiki-link and tag completion tokens at the caret', () {
      const wikiText = 'Read [[Study notes';
      final wiki = NoteObsidianSyntax.findSuggestionToken(wikiText, wikiText.length);
      expect(wiki, isNotNull);
      expect(wiki!.kind, NoteSuggestionKind.wikiLink);
      expect(wiki.start, 5);
      expect(wiki.query, 'Study notes');

      const tagText = 'Review topic #قر';
      final tag = NoteObsidianSyntax.findSuggestionToken(tagText, tagText.length);
      expect(tag, isNotNull);
      expect(tag!.kind, NoteSuggestionKind.tag);
      expect(tag.start, 13);
      expect(tag.query, 'قر');
    });

    test('completes the entire wiki token when the caret is in the middle', () {
      const text = 'Type [[Project Plan]] now';
      final caret = text.indexOf('Project') + 'Project'.length;
      final token = NoteObsidianSyntax.findSuggestionToken(text, caret);
      expect(token, isNotNull);
      expect(token!.kind, NoteSuggestionKind.wikiLink);
      expect(token.start, text.indexOf('[['));
      expect(token.end, text.indexOf(']]') + 2);
      expect(token.query, 'Project');
    });

    test('does not suggest heading fragments as tags inside unfinished wiki links', () {
      const text = 'Open [[Study page#Intro';
      final token = NoteObsidianSyntax.findSuggestionToken(text, text.length);
      expect(token, isNotNull);
      expect(token!.kind, NoteSuggestionKind.wikiLink);
      expect(token.query, 'Study page#Intro');
    });

    test('ignores completion triggers in inline code, escaped text and invalid tag fragments', () {
      expect(
        NoteObsidianSyntax.findSuggestionToken(r'`[[hidden`', 9),
        isNull,
      );
      expect(
        NoteObsidianSyntax.findSuggestionToken(r'\#escaped', 9),
        isNull,
      );
      expect(
        NoteObsidianSyntax.findSuggestionToken(
          'See [[Page#Heading]]',
          'See [[Page#Heading]]'.length,
        ),
        isNull,
      );
    });

    test('does not treat hashtags inside urls or words as tags', () {
      final tags = NoteObsidianSyntax.extractTags(
        'https://example.com/page#section and word#fragment plus #valid-tag',
      );
      expect(tags, ['valid-tag']);
    });

    test('does not extract heading fragments from wiki links as tags', () {
      final tags = NoteObsidianSyntax.extractTagTokens(
        '[[Project#Execution]] and #projects',
      );

      expect(tags, hasLength(1));
      expect(tags.single.query, 'projects');
      expect(tags.single.start, '[[Project#Execution]] and '.length);
    });
  });
}
