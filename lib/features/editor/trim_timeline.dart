import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/util/time_format.dart';

/// Filmstrip timeline with draggable in/out handles and a playhead.
///
/// Contract (test/widgets/trim_timeline_test.dart):
///  * handles never cross: `end - start >= minLength`,
///  * values are clamped to `[0, duration]`,
///  * tapping the strip seeks; dragging a handle reports through
///    [onStartChanged]/[onEndChanged] and also seeks (live preview).
class TrimTimeline extends StatefulWidget {
  const TrimTimeline({
    super.key,
    required this.duration,
    required this.start,
    required this.end,
    required this.position,
    required this.onStartChanged,
    required this.onEndChanged,
    required this.onSeek,
    this.thumbnails = const [],
    this.minLength = const Duration(milliseconds: 100),
    this.height = 64,
  });

  final Duration duration;
  final Duration start;
  final Duration end;
  final Duration position;
  final ValueChanged<Duration> onStartChanged;
  final ValueChanged<Duration> onEndChanged;
  final ValueChanged<Duration> onSeek;
  final List<String?> thumbnails;
  final Duration minLength;
  final double height;

  @override
  State<TrimTimeline> createState() => _TrimTimelineState();
}

enum _Drag { none, start, end, playhead }

class _TrimTimelineState extends State<TrimTimeline> {
  static const handleWidth = 14.0;
  _Drag _drag = _Drag.none;

  Duration _at(double dx, double width) {
    final usable = width - handleWidth * 2;
    if (usable <= 0 || widget.duration <= Duration.zero) return Duration.zero;
    final f = ((dx - handleWidth) / usable).clamp(0.0, 1.0);
    return Duration(microseconds: (widget.duration.inMicroseconds * f).round());
  }

  double _x(Duration d, double width) {
    final usable = width - handleWidth * 2;
    if (widget.duration <= Duration.zero) return handleWidth;
    return handleWidth + usable * (d.inMicroseconds / widget.duration.inMicroseconds).clamp(0.0, 1.0);
  }

  void _apply(double dx, double width) {
    final t = _at(dx, width);
    switch (_drag) {
      case _Drag.start:
        final maxStart = widget.end - widget.minLength;
        final v = clampDuration(t, Duration.zero, maxStart < Duration.zero ? Duration.zero : maxStart);
        widget.onStartChanged(v);
        widget.onSeek(v);
      case _Drag.end:
        final v = clampDuration(t, widget.start + widget.minLength, widget.duration);
        widget.onEndChanged(v);
        widget.onSeek(v);
      case _Drag.playhead:
        widget.onSeek(t);
      case _Drag.none:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final accent = t.colorScheme.primary;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final xs = _x(widget.start, w);
        final xe = _x(widget.end, w);
        final xp = _x(widget.position, w);
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              // Decide which handle is grabbed from the pointer-down position, not
              // from where the drag slop was exceeded.
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: (d) {
                final x = d.localPosition.dx;
                if ((x - xs).abs() <= handleWidth + 4 && x <= (xs + xe) / 2) {
                  _drag = _Drag.start;
                } else if ((x - xe).abs() <= handleWidth + 4) {
                  _drag = _Drag.end;
                } else {
                  _drag = _Drag.playhead;
                }
                _apply(x, w);
              },
              onHorizontalDragUpdate: (d) => _apply(d.localPosition.dx, w),
              onHorizontalDragEnd: (_) => _drag = _Drag.none,
              onTapUp: (d) => widget.onSeek(_at(d.localPosition.dx, w)),
              child: SizedBox(
                key: const ValueKey('timelineStrip'),
                height: widget.height,
                width: w,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Filmstrip
                    Positioned(
                      left: handleWidth,
                      right: handleWidth,
                      top: 4,
                      bottom: 4,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          color: t.colorScheme.surfaceContainerHighest,
                          child: widget.thumbnails.isEmpty
                              ? const SizedBox.expand()
                              : Row(
                                  children: [
                                    for (final p in widget.thumbnails)
                                      Expanded(
                                        child: p == null
                                            ? const SizedBox()
                                            : Image.file(
                                                File(p),
                                                fit: BoxFit.cover,
                                                height: double.infinity,
                                                gaplessPlayback: true,
                                                errorBuilder: (_, _, _) => const SizedBox(),
                                              ),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                    ),
                    // Dim outside the selection
                    Positioned(left: handleWidth, top: 4, bottom: 4, width: (xs - handleWidth).clamp(0, w), child: _Dim(left: true)),
                    Positioned(left: xe, top: 4, bottom: 4, right: handleWidth, child: _Dim(left: false)),
                    // Selection frame
                    Positioned(
                      left: xs,
                      width: (xe - xs).clamp(0, w),
                      top: 0,
                      bottom: 0,
                      child: IgnorePointer(
                        child: Container(
                          key: const ValueKey('trimSelection'),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: .14),
                            border: Border.symmetric(horizontal: BorderSide(color: accent, width: 3)),
                          ),
                        ),
                      ),
                    ),
                    // Handles
                    Positioned(
                      left: xs - handleWidth,
                      top: 0,
                      bottom: 0,
                      width: handleWidth,
                      child: _Handle(color: accent, left: true, key: const ValueKey('trimStartHandle')),
                    ),
                    Positioned(
                      left: xe,
                      top: 0,
                      bottom: 0,
                      width: handleWidth,
                      child: _Handle(color: accent, left: false, key: const ValueKey('trimEndHandle')),
                    ),
                    // Playhead
                    Positioned(
                      left: xp - 1,
                      top: -4,
                      bottom: -4,
                      width: 2,
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 3)],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            _Ruler(duration: widget.duration, inset: handleWidth),
          ],
        );
      },
    );
  }
}

class _Dim extends StatelessWidget {
  const _Dim({required this.left});
  final bool left;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: left ? const BorderRadius.horizontal(left: Radius.circular(6)) : const BorderRadius.horizontal(right: Radius.circular(6)),
      ),
    ),
  );
}

class _Handle extends StatelessWidget {
  const _Handle({super.key, required this.color, required this.left});
  final Color color;
  final bool left;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeLeftRight,
    child: Container(
      decoration: BoxDecoration(
        color: color,
        borderRadius: left ? const BorderRadius.horizontal(left: Radius.circular(6)) : const BorderRadius.horizontal(right: Radius.circular(6)),
      ),
      child: Center(
        child: Container(
          width: 2,
          height: 18,
          decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.9), borderRadius: BorderRadius.circular(1)),
        ),
      ),
    ),
  );
}

class _Ruler extends StatelessWidget {
  const _Ruler({required this.duration, required this.inset});
  final Duration duration;
  final double inset;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: LayoutBuilder(
        builder: (context, box) {
          // Room per label scales with the type size (touch scale is larger;
          // hours make labels wider); at least start/end.
          final fs = t.textTheme.labelSmall?.fontSize ?? 11;
          final perLabel = fs * (duration.inHours > 0 ? 8.5 : 6.5);
          final ticks = (box.maxWidth / perLabel).floor().clamp(1, 6);
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (var i = 0; i <= ticks; i++)
                Text(
                  formatClock(Duration(microseconds: (duration.inMicroseconds * i / ticks).round())),
                  style: t.textTheme.labelSmall?.copyWith(color: t.colorScheme.onSurfaceVariant, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
            ],
          );
        },
      ),
    );
  }
}
