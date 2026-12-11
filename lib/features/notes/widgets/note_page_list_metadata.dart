import 'package:flutter/material.dart';

import '../../../core/constants/app_colors.dart';

/// Pinned indicator and last-modified label positioned for both RTL and LTR.
class NotePageListMetadata extends StatelessWidget {
  const NotePageListMetadata({
    super.key,
    required this.isPinned,
    required this.dateLabel,
    required this.isArabic,
  });

  final bool isPinned;
  final String dateLabel;
  final bool isArabic;

  @override
  Widget build(BuildContext context) {
    final direction = isArabic ? TextDirection.rtl : TextDirection.ltr;

    return Directionality(
      textDirection: direction,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isPinned)
            PositionedDirectional(
              top: 1,
              end: 1,
              child: Tooltip(
                message: isArabic ? 'ملاحظة مثبتة' : 'Pinned note',
                child: const Icon(
                  Icons.push_pin_rounded,
                  size: 10,
                  color: AppColors.textMuted,
                ),
              ),
            ),
          PositionedDirectional(
            end: 0,
            bottom: 0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 132),
              child: Text(
                dateLabel,
                textDirection: direction,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 9,
                  height: 1,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
