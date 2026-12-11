import 'note_page.dart';

/// A note node displayed in the local knowledge graph.
class NoteKnowledgeGraphNode {
  const NoteKnowledgeGraphNode({
    required this.page,
    required this.categoryName,
    this.categoryColorValue,
    this.connectionCount = 0,
  });

  final NotePage page;
  final String categoryName;
  final int? categoryColorValue;
  final int connectionCount;
}

/// A directed relationship derived from an existing typed note link.
class NoteKnowledgeGraphEdge {
  const NoteKnowledgeGraphEdge({
    required this.sourcePageId,
    required this.targetPageId,
    this.isEmbed = false,
  });

  final String sourcePageId;
  final String targetPageId;
  final bool isEmbed;
}

class NoteKnowledgeGraphSnapshot {
  const NoteKnowledgeGraphSnapshot({
    required this.nodes,
    required this.edges,
  });

  final List<NoteKnowledgeGraphNode> nodes;
  final List<NoteKnowledgeGraphEdge> edges;
}
