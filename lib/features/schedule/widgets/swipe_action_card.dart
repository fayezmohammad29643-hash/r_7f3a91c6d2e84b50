// ============================================================================
// FILE: lib/features/schedule/widgets/swipe_action_card.dart
// Description: بطاقة قابلة للسحب أفقيًا بأسلوب تليجرام.
//  - البطاقة تتبع الإصبع، ويظهر خلفها إجراء (تعديل / حذف / أرشفة / استعادة).
//  - عند تجاوز العتبة تهتز الأيقونة اهتزازة خفيفة ويكبر شكلها؛ وعند الإفلات:
//      * حذف: تنزلق البطاقة خارج الشاشة ثم يُنفَّذ الحذف (مع تراجع في الأعلى).
//      * تعديل: تعود البطاقة بنابض ويُفتح المحرر فورًا.
//  - الإفلات قبل العتبة (بدون نترة سريعة) يُرجع البطاقة بنابض دون أي إجراء.
//  - يحجز السحب الأفقي مبكرًا (بعد ٨ بكسل) فلا تأخذه أي إيماءة منافسة،
//    ولا يتعارض مع التمرير العمودي لأنه لا يحجز إلا حين يغلب الاتجاه الأفقي.
// الاتجاهات فيزيائية (يمين/يسار الشاشة) وليست مرتبطة بلغة الواجهة.
// ============================================================================

import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart' as semantics;
import 'package:flutter/services.dart';

/// يطلب الفوز بالإيماءة بمجرد أن يصبح الحراك أفقيًا بوضوح (٨ بكسل).
class _EagerHorizontalDragRecognizer extends HorizontalDragGestureRecognizer {
  final Map<int, Offset> _downPositions = <int, Offset>{};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _downPositions[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    final start = _downPositions[event.pointer];
    if (event is PointerMoveEvent && start != null) {
      final delta = event.position - start;
      if (delta.dx.abs() > 8 && delta.dx.abs() > delta.dy.abs() * 1.3) {
        _downPositions.remove(event.pointer);
        resolve(GestureDisposition.accepted);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _downPositions.remove(event.pointer);
    }
    super.handleEvent(event);
  }

  @override
  void dispose() {
    _downPositions.clear();
    super.dispose();
  }
}

class SwipeActionCard extends StatefulWidget {
  const SwipeActionCard({
    super.key,
    required this.child,
    required this.rightAction,
    required this.leftAction,
    required this.onAction,
    required this.isArabic,
    this.borderRadius = 12,
    this.enabled = true,
  });

  final Widget child;

  /// الإجراء عند سحب البطاقة نحو يمين الشاشة: 'edit' أو 'delete' أو 'archive' أو 'restore'.
  final String rightAction;

  /// الإجراء عند سحب البطاقة نحو يسار الشاشة: 'edit' أو 'delete' أو 'archive' أو 'restore'.
  final String leftAction;

  /// يُستدعى عند اختيار إجراء. يُرجع true إن أُزيلت البطاقة فعلًا (حذف)،
  /// وfalse لإعادتها إلى مكانها.
  final Future<bool> Function(String action) onAction;

  final bool isArabic;
  final double borderRadius;
  final bool enabled;

  @override
  State<SwipeActionCard> createState() => _SwipeActionCardState();
}

class _SwipeActionCardState extends State<SwipeActionCard> with SingleTickerProviderStateMixin {
  // قيمة المتحكم = إزاحة البطاقة بالبكسل (موجبة نحو اليمين).
  late final AnimationController _anim = AnimationController.unbounded(vsync: this)..addListener(_onTick);

  double _dx = 0;
  double _raw = 0;
  double _width = 0;
  bool _armed = false;
  bool _dragging = false;
  bool _busy = false;

  double get _threshold => (_width * .25).clamp(72.0, 110.0).toDouble();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final armed = _anim.value.abs() >= _threshold;
    if (_dragging && armed != _armed) HapticFeedback.selectionClick();
    setState(() {
      _dx = _anim.value;
      _armed = armed;
    });
  }

  double _resist(double x) {
    final a = x.abs();
    final t = _threshold;
    final effective = a <= t ? a : t + (a - t) * .4;
    return x.sign * math.min(effective, _width * .85);
  }

  void _onStart(DragStartDetails d) {
    if (_busy) return;
    _anim.stop();
    _dragging = true;
    _raw = _dx;
  }

  void _onUpdate(DragUpdateDetails d) {
    if (_busy || !_dragging) return;
    _raw += d.delta.dx;
    _anim.value = _resist(_raw);
  }

  void _onEnd(DragEndDetails d) {
    if (_busy) return;
    _dragging = false;
    final velocity = d.velocity.pixelsPerSecond.dx;
    final dir = _dx.sign;
    final flung = dir != 0 && velocity.sign == dir && velocity.abs() > 900 && _dx.abs() > 28;
    final trigger = dir != 0 && (_dx.abs() >= _threshold || flung);
    if (!trigger) {
      _springBack(velocity);
      return;
    }
    _trigger(dir > 0 ? widget.rightAction : widget.leftAction, dir);
  }

  void _onCancel() {
    if (_busy) return;
    _dragging = false;
    _springBack(0);
  }

  void _springBack(double velocity) {
    _anim.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 380, damping: 28),
        _dx,
        0,
        velocity,
      ),
    );
  }

  Future<void> _trigger(String action, double dir) async {
    HapticFeedback.mediumImpact();
    if (action == 'delete') {
      _busy = true;
      await _anim.animateTo(
        dir * (_width + 24),
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeIn,
      );
      if (!mounted) return;
      final removed = await widget.onAction(action);
      if (!mounted) return;
      if (!removed) {
        _busy = false;
        _springBack(0);
      }
    } else {
      _springBack(0);
      widget.onAction(action);
    }
  }

  String _label(String action) {
    if (action == 'delete') return widget.isArabic ? 'حذف' : 'Delete';
    if (action == 'archive') return widget.isArabic ? 'أرشفة' : 'Archive';
    if (action == 'restore') return widget.isArabic ? 'استعادة' : 'Restore';
    return widget.isArabic ? 'تعديل' : 'Edit';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _width = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(context).width;
        final action = _dx > 0 ? widget.rightAction : widget.leftAction;

        final gestures = widget.enabled
            ? <Type, GestureRecognizerFactory>{
                _EagerHorizontalDragRecognizer:
                    GestureRecognizerFactoryWithHandlers<_EagerHorizontalDragRecognizer>(
                  () => _EagerHorizontalDragRecognizer(),
                  (recognizer) {
                    recognizer
                      ..dragStartBehavior = DragStartBehavior.down
                      ..onStart = _onStart
                      ..onUpdate = _onUpdate
                      ..onEnd = _onEnd
                      ..onCancel = _onCancel;
                  },
                ),
              }
            : const <Type, GestureRecognizerFactory>{};

        return Semantics(
          customSemanticsActions: {
            semantics.CustomSemanticsAction(label: _label(widget.rightAction)): () {
              widget.onAction(widget.rightAction);
            },
            semantics.CustomSemanticsAction(label: _label(widget.leftAction)): () {
              widget.onAction(widget.leftAction);
            },
          },
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: gestures,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              child: Stack(
                children: [
                  if (_dx.abs() > .5)
                    Positioned.fill(
                      child: _SwipeBackground(
                        action: action,
                        label: _label(action),
                        dx: _dx,
                        threshold: _threshold,
                        armed: _armed,
                      ),
                    ),
                  Transform.translate(offset: Offset(_dx, 0), child: widget.child),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SwipeBackground extends StatelessWidget {
  const _SwipeBackground({
    required this.action,
    required this.label,
    required this.dx,
    required this.threshold,
    required this.armed,
  });

  final String action;
  final String label;
  final double dx;
  final double threshold;
  final bool armed;

  @override
  Widget build(BuildContext context) {
    final isDelete = action == 'delete';
    final isArchive = action == 'archive';
    final isRestore = action == 'restore';
    final base = isDelete
        ? const Color(0xFFC94B4B)
        : isArchive
            ? const Color(0xFF53766A)
            : isRestore
                ? const Color(0xFF668A9A)
                : const Color(0xFF2B6F9B);
    final icon = isDelete
        ? Icons.delete_outline_rounded
        : isArchive
            ? Icons.archive_outlined
            : isRestore
                ? Icons.unarchive_outlined
                : Icons.edit_outlined;
    final progress = (dx.abs() / threshold).clamp(0.0, 1.0).toDouble();

    return Container(
      color: Color.lerp(base.withValues(alpha: .55), base, progress),
      // الاتجاه فيزيائي: عند سحب البطاقة يمينًا ينكشف الجانب الأيسر.
      alignment: dx > 0 ? Alignment.centerLeft : Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Opacity(
        opacity: (dx.abs() / 48).clamp(0.0, 1.0).toDouble(),
        child: AnimatedScale(
          scale: armed ? 1.15 : .8 + .2 * progress,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutBack,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: Colors.white, size: 24),
              const SizedBox(height: 3),
              Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }
}
