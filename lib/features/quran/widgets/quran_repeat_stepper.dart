import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_colors.dart';
import '../../../core/services/number_formatter_service.dart';

/// Numeric repeat control used by both the inline recitation range and the
/// full range dialog. The value remains editable from the platform keyboard.
class QuranRepeatStepper extends StatefulWidget {
  final String label;
  final int value;
  final bool isArabicDigits;
  final bool compact;
  final bool labelAbove;
  final bool labelOnDarkBackground;
  final AppPalette? palette;
  final ValueChanged<int> onChanged;

  const QuranRepeatStepper({
    super.key,
    required this.label,
    required this.value,
    required this.isArabicDigits,
    required this.onChanged,
    this.compact = false,
    this.labelAbove = false,
    this.labelOnDarkBackground = false,
    this.palette,
  });

  @override
  State<QuranRepeatStepper> createState() => _QuranRepeatStepperState();
}

class _QuranRepeatStepperState extends State<QuranRepeatStepper> {
  static const int _minimum = 1;
  static const int _maximum = 20;

  late final TextEditingController _controller;
  late final FocusNode _focusNode;

  String _format(int value) => NumberFormatterService.format(
        value.toString(),
        isArabicDigits: widget.isArabicDigits,
      );

  int? _parse(String value) {
    final westernDigits = NumberFormatterService.format(
      value.trim(),
      isArabicDigits: false,
    );
    return int.tryParse(westernDigits);
  }

  int _clamp(int value) => value.clamp(_minimum, _maximum).toInt();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: _format(widget.value));
    _focusNode = FocusNode()..addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant QuranRepeatStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_focusNode.hasFocus &&
        (oldWidget.value != widget.value ||
            oldWidget.isArabicDigits != widget.isArabicDigits)) {
      _setControllerValue(widget.value);
    }
  }

  void _handleFocusChanged() {
    if (_focusNode.hasFocus) {
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    } else {
      _commitDraft();
    }
  }

  void _setControllerValue(int value) {
    final text = _format(_clamp(value));
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _commitDraft() {
    final parsed = _parse(_controller.text);
    final next = _clamp(parsed ?? widget.value);
    _setControllerValue(next);
    if (next != widget.value) widget.onChanged(next);
  }

  void _handleTextChanged(String rawValue) {
    if (rawValue.trim().isEmpty) return;
    final parsed = _parse(rawValue);
    if (parsed == null) return;

    final next = _clamp(parsed);
    if (next != parsed) _setControllerValue(next);
    if (next != widget.value) widget.onChanged(next);
  }

  void _changeBy(int delta) {
    HapticFeedback.selectionClick();
    final current = _clamp(_parse(_controller.text) ?? widget.value);
    final next = _clamp(current + delta);
    FocusScope.of(context).unfocus();
    _setControllerValue(next);
    if (next != widget.value) widget.onChanged(next);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controlSize = widget.compact ? 22.0 : 28.0;
    const controlHitTargetSize = 40.0;
    final fieldWidth = widget.compact ? 34.0 : 42.0;
    final fieldHeight = widget.compact ? 27.0 : 32.0;
    final accentColor = widget.labelOnDarkBackground
        ? Colors.white
        : (widget.palette?.primary ?? AppColors.textPrimary);
    final labelColor = widget.labelOnDarkBackground
        ? Colors.white
        : (widget.palette?.dark ?? AppColors.textSecondary);
    final labelStyle = TextStyle(
      color: labelColor,
      fontSize: widget.compact ? 12.0 : 13.0,
      fontWeight: FontWeight.w600,
    );

    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!widget.labelAbove) ...[
          Text(widget.label, style: labelStyle),
          SizedBox(width: widget.compact ? 6 : 8),
        ],
        IconButton(
          tooltip: 'Decrease repeat',
          onPressed: widget.value > _minimum ? () => _changeBy(-1) : null,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(
            width: controlHitTargetSize,
            height: controlHitTargetSize,
          ),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(controlHitTargetSize, controlHitTargetSize),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.standard,
          ),
          visualDensity: VisualDensity.standard,
          icon: Icon(
            Icons.remove_rounded,
            size: widget.compact ? 15 : 18,
            color: widget.value > _minimum
                ? accentColor
                : AppColors.textMuted,
          ),
        ),
        Container(
          width: fieldWidth,
          height: fieldHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.labelAbove
                ? (widget.palette?.lightContainer ?? AppColors.cardSurface)
                : AppColors.cardSurface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: _focusNode.hasFocus
                  ? (widget.palette?.primary ?? AppColors.textSecondary)
                  : (widget.labelOnDarkBackground
                      ? Colors.white.withValues(alpha: 0.35)
                      : AppColors.borderLight),
            ),
          ),
          child: TextField(
            controller: _controller,
            focusNode: _focusNode,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.center,
            maxLength: 2,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9٠-٩]')),
              LengthLimitingTextInputFormatter(2),
            ],
            style: TextStyle(
              color: widget.labelAbove
                  ? (widget.palette?.dark ?? AppColors.textPrimary)
                  : AppColors.textPrimary,
              fontSize: widget.compact ? 13 : 14,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
            ),
            decoration: const InputDecoration(
              counterText: '',
              border: InputBorder.none,
              isDense: true,
              contentPadding: EdgeInsets.zero,
            ),
            onChanged: _handleTextChanged,
            onSubmitted: (_) => _commitDraft(),
          ),
        ),
        IconButton(
          tooltip: 'Increase repeat',
          onPressed: widget.value < _maximum ? () => _changeBy(1) : null,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(
            width: controlHitTargetSize,
            height: controlHitTargetSize,
          ),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(controlHitTargetSize, controlHitTargetSize),
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
          ),
          visualDensity: VisualDensity.compact,
          icon: Icon(
            Icons.add_rounded,
            size: widget.compact ? 15 : 18,
            color: widget.value < _maximum
                ? accentColor
                : AppColors.textMuted,
          ),
        ),
      ],
    );

    if (!widget.labelAbove) return controls;

    // Keep the label out of the horizontal control row. Each stepper gets
    // its own compact control box, with the label centered directly above it.
    return SizedBox(
      width: 124,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Text(
              widget.label,
              style: labelStyle.copyWith(fontSize: 10.5),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 2),
            decoration: BoxDecoration(
              color: widget.labelOnDarkBackground
                  ? Colors.white.withValues(alpha: 0.12)
                  : (widget.palette?.lightContainer ?? AppColors.cardSurface),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: widget.labelOnDarkBackground
                    ? Colors.white.withValues(alpha: 0.22)
                    : AppColors.borderLight,
              ),
            ),
            child: Center(child: controls),
          ),
        ],
      ),
    );
  }
}
