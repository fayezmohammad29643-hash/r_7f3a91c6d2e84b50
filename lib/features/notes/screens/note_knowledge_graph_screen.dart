import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/constants/app_colors.dart';
import '../../settings/providers/settings_provider.dart';
import '../data/notes_repository.dart';
import '../models/note_knowledge_graph.dart';
import '../models/note_page.dart';
import 'note_markdown_editor_screen.dart';
import 'package:observant/features/notes/services/note_log_service.dart';

class NoteKnowledgeGraphScreen extends StatefulWidget {
  const NoteKnowledgeGraphScreen({super.key});

  @override
  State<NoteKnowledgeGraphScreen> createState() => _NoteKnowledgeGraphScreenState();
}

class _NoteKnowledgeGraphScreenState extends State<NoteKnowledgeGraphScreen> {
  final NotesRepository _repository = NotesRepository();
  final TextEditingController _searchController = TextEditingController();
  final TransformationController _graphTransformation = TransformationController();
  bool _hasInitialGraphTransform = false;
  NoteKnowledgeGraphSnapshot? _snapshot;
  bool _loading = true;
  String? _error;
  String _query = '';

  bool get _isArabic => context.read<SettingsProvider>().languageCode == 'ar';

  String _t(String ar, String en) => _isArabic ? ar : en;

  @override
  void initState() {
    super.initState();
    _load();
    _searchController.addListener(() {
      if (!mounted) return;
      setState(() {
        _query = _searchController.text.trim().toLowerCase();
        _hasInitialGraphTransform = false;
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _graphTransformation.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _hasInitialGraphTransform = false;
    });
    try {
      final value = await _repository.getKnowledgeGraphSnapshot(limit: 36);
      if (!mounted) return;
      setState(() {
        _snapshot = value;
        _loading = false;
      });
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_knowledge_graph_screen',
        error: error,
        stackTrace: stackTrace,
      );
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  List<NoteKnowledgeGraphNode> get _visibleNodes {
    final nodes = _snapshot?.nodes ?? const <NoteKnowledgeGraphNode>[];
    if (_query.isEmpty) return nodes;
    return nodes.where((node) {
      return node.page.title.toLowerCase().contains(_query) ||
          node.categoryName.toLowerCase().contains(_query);
    }).toList(growable: false);
  }

  Future<void> _openPage(NotePage page) async {
    // Graph nodes are a snapshot. Re-read the canonical row before navigating
    // so an archive, move, or deletion made while the graph was open wins.
    final currentPage = await _repository.getPageById(page.id);
    if (!mounted) return;
    if (currentPage == null || currentPage.deletedAt != null || currentPage.isArchived) {
      _showMessage(_t('الصفحة لم تعد متاحة.', 'This note is no longer available.'));
      return;
    }
    final category = await _repository.getCategoryById(currentPage.categoryId);
    if (!mounted) return;
    if (category == null || category.isArchived) {
      _showMessage(_t('القسم المرتبط بالصفحة غير متاح.', 'The note section is no longer available.'));
      return;
    }
    try {
      await _repository.markPageOpened(currentPage.id);
    } catch (error, stackTrace) {
      NoteLogService.instance.recordCaught(
        scope: 'notes.screens.note_knowledge_graph_screen',
        error: error,
        stackTrace: stackTrace,
      );
      // Navigation should not depend on last-opened metadata.
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: '/notes/page/${currentPage.id}'),
        builder: (_) => NoteMarkdownEditorScreen(category: category, page: currentPage),
      ),
    );
    if (mounted) await _load();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final foreground = settings.appBackgroundTextColor;
    final accent = settings.currentPalette.primary;
    final nodes = _visibleNodes;
    final snapshot = _snapshot;
    final visibleIds = nodes.map((node) => node.page.id).toSet();
    final visibleEdges = snapshot == null
        ? const <NoteKnowledgeGraphEdge>[]
        : snapshot.edges.where((edge) =>
            visibleIds.contains(edge.sourcePageId) &&
            visibleIds.contains(edge.targetPageId)
          ).toList(growable: false);
    final visibleConnectionCounts = <String, int>{
      for (final id in visibleIds) id: 0,
    };
    for (final edge in visibleEdges) {
      visibleConnectionCounts[edge.sourcePageId] =
          (visibleConnectionCounts[edge.sourcePageId] ?? 0) + 1;
      visibleConnectionCounts[edge.targetPageId] =
          (visibleConnectionCounts[edge.targetPageId] ?? 0) + 1;
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Text(
          _t('خريطة المعرفة', 'Knowledge graph'),
          style: TextStyle(color: foreground, fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: _t('تحديث الخريطة', 'Refresh graph'),
            onPressed: _loading ? null : _load,
            icon: Icon(Icons.refresh_rounded, color: foreground),
          ),
          const SizedBox(width: 5),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 10),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: _t('ابحث عن ملاحظة في الخريطة...', 'Find a note in the graph...'),
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: _t('مسح', 'Clear'),
                          onPressed: _searchController.clear,
                          icon: const Icon(Icons.close_rounded),
                        ),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: .94),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
                ),
              ),
            ),
            if (snapshot != null)
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 18, 8),
                child: Row(
                  children: [
                    _StatPill(icon: Icons.sticky_note_2_outlined, label: _t('${nodes.length} ملاحظة في الخريطة', '${nodes.length} notes in graph'), accent: accent),
                    const SizedBox(width: 8),
                    _StatPill(icon: Icons.link_rounded, label: _t('${visibleEdges.length} علاقة ظاهرة', '${visibleEdges.length} visible links'), accent: accent),
                    const Spacer(),
                    Text(_t('اضغط على ملاحظة لفتحها', 'Tap a node to open it'), style: const TextStyle(fontSize: 11, color: AppColors.textMuted)),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? Center(child: CircularProgressIndicator(color: accent))
                  : _error != null
                      ? _ErrorState(message: _error!, onRetry: _load, isArabic: _isArabic)
                      : nodes.isEmpty
                          ? _EmptyGraphState(isArabic: _isArabic, hasAnyNodes: snapshot?.nodes.isNotEmpty == true)
                          : _buildGraph(nodes, visibleEdges, visibleConnectionCounts, accent),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGraph(List<NoteKnowledgeGraphNode> nodes, List<NoteKnowledgeGraphEdge> edges, Map<String, int> connectionCounts, Color accent) {
    final count = nodes.length;
    final double canvasExtent = math.max(760.0, count * 46.0).toDouble();
    final center = Offset(canvasExtent / 2, canvasExtent / 2);
    final radius = canvasExtent * .36;
    final positions = <String, Offset>{};
    for (var index = 0; index < count; index++) {
      final angle = -math.pi / 2 + (2 * math.pi * index / count);
      positions[nodes[index].page.id] = Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!_hasInitialGraphTransform &&
            constraints.maxWidth.isFinite &&
            constraints.maxHeight.isFinite &&
            constraints.maxWidth > 0 &&
            constraints.maxHeight > 0) {
          final viewportWidth = constraints.maxWidth;
          final viewportHeight = constraints.maxHeight;
          final initialScale = (viewportWidth / canvasExtent * 1.55)
              .clamp(.42, .78)
              .toDouble();
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _hasInitialGraphTransform) return;
            final transform = _graphTransformation.value.clone()
              ..setIdentity()
              ..translateByDouble(
                viewportWidth / 2 - center.dx * initialScale,
                viewportHeight / 2 - center.dy * initialScale,
                0,
                1,
              )
              ..scaleByDouble(initialScale, initialScale, initialScale, 1);
            _graphTransformation.value = transform;
            _hasInitialGraphTransform = true;
          });
        }
        return InteractiveViewer(
          transformationController: _graphTransformation,
          minScale: .25,
          maxScale: 3.2,
          boundaryMargin: const EdgeInsets.all(240),
          constrained: false,
          child: SizedBox(
            width: canvasExtent,
            height: canvasExtent,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: _KnowledgeGraphPainter(positions: positions, edges: edges),
                  ),
                ),
                for (final node in nodes)
                  if (positions[node.page.id] != null)
                    Positioned(
                      left: positions[node.page.id]!.dx - 47,
                      top: positions[node.page.id]!.dy - 34,
                      width: 94,
                      height: 68,
                      child: _GraphNodeTile(
                        node: node,
                        connectionCount: connectionCounts[node.page.id] ?? 0,
                        accent: accent,
                        isArabic: _isArabic,
                        onTap: () => _openPage(node.page),
                      ),
                    ),
                Positioned(
                  left: center.dx - 72,
                  top: center.dy - 28,
                  width: 144,
                  height: 56,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: accent.withValues(alpha: .28)),
                    ),
                    child: Center(
                      child: Text(
                        _t('مكتبة Observant', 'Observant library'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: accent, fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _GraphNodeTile extends StatelessWidget {
  const _GraphNodeTile({
    required this.node,
    required this.connectionCount,
    required this.accent,
    required this.isArabic,
    required this.onTap,
  });

  final NoteKnowledgeGraphNode node;
  final int connectionCount;
  final Color accent;
  final bool isArabic;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorValue = node.categoryColorValue;
    final nodeColor = colorValue == null ? accent : Color(colorValue);
    final title = node.page.title.trim().isEmpty
        ? (isArabic ? 'بدون عنوان' : 'Untitled')
        : node.page.title;
    return Tooltip(
      message: '$title\n${node.categoryName}',
      child: Material(
        color: Colors.white,
        elevation: 2,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(color: nodeColor.withValues(alpha: .13), shape: BoxShape.circle),
                  child: Icon(Icons.sticky_note_2_outlined, size: 14, color: nodeColor),
                ),
                const SizedBox(height: 3),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                Text('$connectionCount ${isArabic ? 'روابط' : 'links'}',
                    maxLines: 1, style: const TextStyle(fontSize: 8, color: AppColors.textMuted)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _KnowledgeGraphPainter extends CustomPainter {
  const _KnowledgeGraphPainter({required this.positions, required this.edges});

  final Map<String, Offset> positions;
  final List<NoteKnowledgeGraphEdge> edges;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF94A3B8).withValues(alpha: .42)
      ..strokeWidth = 1.35
      ..style = PaintingStyle.stroke;
    final embedPaint = Paint()
      ..color = const Color(0xFF64748B).withValues(alpha: .55)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke;
    for (final edge in edges) {
      final start = positions[edge.sourcePageId];
      final end = positions[edge.targetPageId];
      if (start == null || end == null) continue;
      canvas.drawLine(start, end, edge.isEmbed ? embedPaint : paint);
    }
  }

  @override
  bool shouldRepaint(covariant _KnowledgeGraphPainter oldDelegate) =>
      oldDelegate.positions != positions || oldDelegate.edges != edges;
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.icon, required this.label, required this.accent});

  final IconData icon;
  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(color: accent.withValues(alpha: .08), borderRadius: BorderRadius.circular(30)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(color: accent, fontSize: 10.5, fontWeight: FontWeight.w700)),
        ]),
      );
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.message, required this.onRetry, required this.isArabic});
  final String message;
  final VoidCallback onRetry;
  final bool isArabic;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.error_outline_rounded, size: 40, color: AppColors.textMuted),
            const SizedBox(height: 10),
            Text(isArabic ? 'تعذر تحميل خريطة المعرفة' : 'Could not load the knowledge graph', textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(message, style: const TextStyle(fontSize: 11, color: AppColors.textMuted), textAlign: TextAlign.center),
            TextButton(onPressed: onRetry, child: Text(isArabic ? 'إعادة المحاولة' : 'Retry')),
          ]),
        ),
      );
}

class _EmptyGraphState extends StatelessWidget {
  const _EmptyGraphState({required this.isArabic, required this.hasAnyNodes});
  final bool isArabic;
  final bool hasAnyNodes;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.hub_outlined, size: 52, color: AppColors.textMuted),
            const SizedBox(height: 12),
            Text(
              hasAnyNodes
                  ? (isArabic ? 'لا توجد نتائج مطابقة.' : 'No matching notes.')
                  : (isArabic ? 'ستظهر العلاقات هنا عندما تربط الملاحظات ببعضها.' : 'Links between notes will appear here as you connect them.'),
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.5),
            ),
          ]),
        ),
      );
}
