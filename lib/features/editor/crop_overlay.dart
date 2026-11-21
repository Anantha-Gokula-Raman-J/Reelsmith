import 'package:flutter/material.dart';

import '../../core/models/edit_spec.dart';

/// Draggable crop rectangle drawn over the preview. Coordinates are in
/// source (display) pixels; the overlay is laid out in a box with the same
/// aspect ratio as the video, so mapping is a single scale factor.
class CropOverlay extends StatefulWidget {
  const CropOverlay({super.key, required this.srcWidth, required this.srcHeight, required this.rect, required this.onChanged, this.aspect});
  final int srcWidth;
  final int srcHeight;
  final CropRect rect;
  final double? aspect; // locked w/h, null = free
  final ValueChanged<CropRect> onChanged;

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

enum _Grip { move, tl, tr, bl, br }

class _CropOverlayState extends State<CropOverlay> {
  _Grip? _grip;
  late Rect _startRect;
  late Offset _startPos;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final scale = box.maxWidth / widget.srcWidth;
        final r = Rect.fromLTWH(widget.rect.x * scale, widget.rect.y * scale, widget.rect.width * scale, widget.rect.height * scale);
        const g = 16.0;

        Widget grip(_Grip which, Alignment align) => Positioned(
          left: (align.x < 0 ? r.left : r.right) - g / 2,
          top: (align.y < 0 ? r.top : r.bottom) - g / 2,
          width: g,
          height: g,
          child: MouseRegion(
            cursor: (which == _Grip.tl || which == _Grip.br) ? SystemMouseCursors.resizeUpLeftDownRight : SystemMouseCursors.resizeUpRightDownLeft,
            child: GestureDetector(
              onPanStart: (d) => _begin(which, d.globalPosition, r),
              onPanUpdate: (d) => _update(d.globalPosition, scale),
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: Colors.black54),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
          ),
        );

        return Stack(
          children: [
            // Shade outside the crop.
            Positioned.fill(
              child: IgnorePointer(child: CustomPaint(painter: _ShadePainter(r))),
            ),
            Positioned.fromRect(
              rect: r,
              child: MouseRegion(
                cursor: SystemMouseCursors.move,
                child: GestureDetector(
                  onPanStart: (d) => _begin(_Grip.move, d.globalPosition, r),
                  onPanUpdate: (d) => _update(d.globalPosition, scale),
                  child: Container(
                    decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 1.5)),
                    child: CustomPaint(painter: _ThirdsPainter()),
                  ),
                ),
              ),
            ),
            grip(_Grip.tl, Alignment.topLeft),
            grip(_Grip.tr, Alignment.topRight),
            grip(_Grip.bl, Alignment.bottomLeft),
            grip(_Grip.br, Alignment.bottomRight),
            Positioned(
              left: r.left + 6,
              top: r.top + 6,
              child: IgnorePointer(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(4)),
                  child: Text('${widget.rect.width}×${widget.rect.height}', style: const TextStyle(color: Colors.white, fontSize: 11)),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _begin(_Grip which, Offset pos, Rect r) {
    _grip = which;
    _startRect = r;
    _startPos = pos;
  }

  void _update(Offset pos, double scale) {
    final grip = _grip;
    if (grip == null || scale <= 0) return;
    final d = (pos - _startPos) / scale;
    final s = Rect.fromLTWH(_startRect.left / scale, _startRect.top / scale, _startRect.width / scale, _startRect.height / scale);
    final maxW = widget.srcWidth.toDouble(), maxH = widget.srcHeight.toDouble();
    const minSize = 16.0;
    double l = s.left, t = s.top, r = s.right, b = s.bottom;
    switch (grip) {
      case _Grip.move:
        final w = s.width, h = s.height;
        l = (s.left + d.dx).clamp(0, maxW - w);
        t = (s.top + d.dy).clamp(0, maxH - h);
        r = l + w;
        b = t + h;
      case _Grip.tl:
        l = (s.left + d.dx).clamp(0, r - minSize);
        t = (s.top + d.dy).clamp(0, b - minSize);
      case _Grip.tr:
        r = (s.right + d.dx).clamp(l + minSize, maxW);
        t = (s.top + d.dy).clamp(0, b - minSize);
      case _Grip.bl:
        l = (s.left + d.dx).clamp(0, r - minSize);
        b = (s.bottom + d.dy).clamp(t + minSize, maxH);
      case _Grip.br:
        r = (s.right + d.dx).clamp(l + minSize, maxW);
        b = (s.bottom + d.dy).clamp(t + minSize, maxH);
    }
    final a = widget.aspect;
    if (a != null && grip != _Grip.move) {
      // Keep aspect: height follows width, anchored at the opposite edge.
      var w = r - l;
      var h = w / a;
      final topAnchored = grip == _Grip.bl || grip == _Grip.br;
      final room = topAnchored ? maxH - t : b;
      if (h > room) {
        h = room;
        w = h * a;
        if (grip == _Grip.tl || grip == _Grip.bl) {
          l = r - w;
        } else {
          r = l + w;
        }
      }
      if (topAnchored) {
        b = t + h;
      } else {
        t = b - h;
      }
    }
    widget.onChanged(CropRect(x: l.round(), y: t.round(), width: (r - l).round(), height: (b - t).round()).evenAligned());
  }
}

class _ShadePainter extends CustomPainter {
  _ShadePainter(this.hole);
  final Rect hole;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(hole);
    canvas.drawPath(path, Paint()..color = Colors.black.withValues(alpha: 0.55));
  }

  @override
  bool shouldRepaint(_ShadePainter old) => old.hole != hole;
}

class _ThirdsPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(_ThirdsPainter old) => false;
}
