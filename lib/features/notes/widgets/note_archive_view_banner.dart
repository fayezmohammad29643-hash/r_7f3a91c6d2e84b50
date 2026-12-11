import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';

/// Compact archive-mode indicator that can be dismissed with an upward swipe.
class NoteArchiveViewBanner extends StatefulWidget {
  const NoteArchiveViewBanner({
    super.key,
    required this.isArabic,
    required this.label,
    required this.onClose,
  });

  final bool isArabic;
  final String label;
  final VoidCallback onClose;

  @override
  State<NoteArchiveViewBanner> createState() => _NoteArchiveViewBannerState();
}

class _NoteArchiveViewBannerState extends State<NoteArchiveViewBanner> {
  double _verticalDragDistance = 0;

  void _handleVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (_verticalDragDistance <= -24 || velocity <= -320) {
      widget.onClose();
    }
    _verticalDragDistance = 0;
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) => _verticalDragDistance = 0,
      onVerticalDragUpdate: (details) {
        _verticalDragDistance += details.delta.dy;
      },
      onVerticalDragEnd: _handleVerticalDragEnd,
      onVerticalDragCancel: () => _verticalDragDistance = 0,
      child: Semantics(
        hint: widget.isArabic
            ? 'اسحب للأعلى لإخفاء الأرشيف'
            : 'Swipe up to hide the archive',
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 2, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Icon(
                Icons.keyboard_arrow_up_rounded,
                size: 16,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
