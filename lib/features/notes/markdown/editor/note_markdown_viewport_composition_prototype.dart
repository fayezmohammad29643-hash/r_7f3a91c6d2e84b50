import 'package:flutter/material.dart';

import 'note_markdown_viewport_composition_plan.dart';

typedef NoteMarkdownViewportSlotBuilder = Widget Function(
  BuildContext context,
  NoteMarkdownViewportCompositionEntry entry,
  String sourceSlice,
);

/// Isolated, non-editing source-order harness. Never wired into Live Editor.
class NoteMarkdownViewportCompositionPrototype extends StatelessWidget {
  const NoteMarkdownViewportCompositionPrototype({
    required this.plan,
    required this.slotBuilder,
    super.key,
  });

  final NoteMarkdownViewportCompositionPlan plan;
  final NoteMarkdownViewportSlotBuilder slotBuilder;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final entry in plan.entries)
        if (entry.isInteractive)
          slotBuilder(
            context,
            entry,
            plan.source.substring(
              entry.sourceRange.start,
              entry.sourceRange.end,
            ),
          )
        else
          Text(
            plan.source.substring(
              entry.sourceRange.start,
              entry.sourceRange.end,
            ),
            key: ValueKey('viewport-text-${entry.sourceRange.start}'),
          ),
    ],
  );
}
