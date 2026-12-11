import 'package:flutter/material.dart';

/// An icon-only action displayed as a small floating bubble near a card menu.
class NoteIconMenuAction {
  const NoteIconMenuAction({
    required this.id,
    required this.icon,
    required this.semanticLabel,
    this.destructive = false,
  });

  final String id;
  final IconData icon;
  final String semanticLabel;
  final bool destructive;
}

/// Shows compact circular action buttons anchored to the three-dots button.
/// The actions intentionally have no visible text labels.
class NoteIconActionMenu {
  const NoteIconActionMenu._();

  static Future<String?> show({
    required BuildContext context,
    required GlobalKey anchorKey,
    required List<NoteIconMenuAction> actions,
  }) async {
    if (actions.isEmpty) return null;

    final anchorObject = anchorKey.currentContext?.findRenderObject();
    if (anchorObject is! RenderBox || !anchorObject.hasSize) return null;

    final anchorOrigin = anchorObject.localToGlobal(Offset.zero);
    final anchorRect = anchorOrigin & anchorObject.size;

    return showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss actions',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _NoteIconActionOverlay(
          anchorRect: anchorRect,
          actions: actions,
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        return FadeTransition(
          opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
          child: ScaleTransition(
            scale: Tween<double>(begin: .94, end: 1).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
            ),
            alignment: Alignment.center,
            child: child,
          ),
        );
      },
    );
  }
}

class _NoteIconActionOverlay extends StatelessWidget {
  const _NoteIconActionOverlay({
    required this.anchorRect,
    required this.actions,
  });

  final Rect anchorRect;
  final List<NoteIconMenuAction> actions;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    const bubbleSize = 43.0;
    const gap = 7.0;
    const edgePadding = 9.0;
    final menuHeight = actions.length * bubbleSize +
        (actions.length - 1) * gap;
    final minTop = media.viewPadding.top + edgePadding;
    final maxTop = size.height - media.viewPadding.bottom -
        menuHeight - edgePadding;
    final belowTop = anchorRect.bottom + 6;
    final aboveTop = anchorRect.top - menuHeight - 6;
    final desiredTop = belowTop + menuHeight <= maxTop + menuHeight
        ? belowTop
        : aboveTop;
    final top = maxTop < minTop
        ? minTop
        : desiredTop.clamp(minTop, maxTop).toDouble();
    final left = (anchorRect.center.dx - bubbleSize / 2)
        .clamp(edgePadding, size.width - bubbleSize - edgePadding)
        .toDouble();
    final surface = Theme.of(context).colorScheme.surface;
    final normalColor = Theme.of(context).colorScheme.onSurface;
    final destructiveColor = Theme.of(context).colorScheme.error;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(),
      child: Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var index = 0; index < actions.length; index++) ...[
                  if (index > 0) const SizedBox(height: gap),
                  _ActionBubble(
                    action: actions[index],
                    surface: surface,
                    iconColor: actions[index].destructive
                        ? destructiveColor
                        : normalColor,
                    onPressed: () => Navigator.of(context).pop(actions[index].id),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionBubble extends StatelessWidget {
  const _ActionBubble({
    required this.action,
    required this.surface,
    required this.iconColor,
    required this.onPressed,
  });

  final NoteIconMenuAction action;
  final Color surface;
  final Color iconColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: action.semanticLabel,
      child: Material(
        color: surface,
        shape: const CircleBorder(),
        elevation: 5,
        shadowColor: Colors.black.withValues(alpha: .16),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: 43,
            height: 43,
            child: Icon(action.icon, size: 20, color: iconColor),
          ),
        ),
      ),
    );
  }
}
