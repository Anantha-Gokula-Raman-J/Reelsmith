// Generates the Reelsmith app icon procedurally (no binary design sources):
//   dart run tool/generate_icon.dart
// Outputs:
//   windows/runner/resources/app_icon.ico  (16..256 px, multi-resolution)
//   assets/branding/reelsmith_icon.png     (512 px, used in-app)
//
// Design: ember→magenta squircle, a white film reel whose tape runs out to
// the right (the "smith" shaping footage), and a small spark top-right.
import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

const _ss = 4; // supersampling factor per axis

void main() {
  const master = 1024;
  final icon = _render(master);
  Directory('assets/branding').createSync(recursive: true);
  File(
    'assets/branding/reelsmith_icon.png',
  ).writeAsBytesSync(img.encodePng(img.copyResize(icon, width: 512, height: 512, interpolation: img.Interpolation.cubic)));

  final sizes = [256, 128, 64, 48, 32, 24, 16];
  final frames = sizes.map((s) => img.copyResize(icon, width: s, height: s, interpolation: img.Interpolation.average)).toList();
  File('windows/runner/resources/app_icon.ico').writeAsBytesSync(img.encodeIco(img.Image.from(frames.first)..frames.addAll(frames.skip(1))));

  // Android launcher icons (legacy mipmaps; the squircle already has margins).
  const android = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
  android.forEach((density, px) {
    final dir = Directory('android/app/src/main/res/mipmap-$density');
    if (!dir.existsSync()) return;
    File('${dir.path}/ic_launcher.png').writeAsBytesSync(img.encodePng(img.copyResize(icon, width: px, height: px, interpolation: img.Interpolation.average)));
  });
  stdout.writeln('Icons written: Windows (${sizes.join(', ')} px), Android mipmaps, in-app PNG.');
}

img.Image _render(int size) {
  final out = img.Image(width: size, height: size, numChannels: 4);
  for (var py = 0; py < size; py++) {
    for (var px = 0; px < size; px++) {
      double r = 0, g = 0, b = 0, a = 0;
      for (var sy = 0; sy < _ss; sy++) {
        for (var sx = 0; sx < _ss; sx++) {
          final x = (px + (sx + 0.5) / _ss) / size;
          final y = (py + (sy + 0.5) / _ss) / size;
          final c = _shade(x, y);
          r += c[0] * c[3];
          g += c[1] * c[3];
          b += c[2] * c[3];
          a += c[3];
        }
      }
      final n = (_ss * _ss).toDouble();
      final alpha = a / n;
      if (alpha <= 0) {
        out.setPixelRgba(px, py, 0, 0, 0, 0);
      } else {
        out.setPixelRgba(px, py, (r / a).round(), (g / a).round(), (b / a).round(), (alpha * 255).round());
      }
    }
  }
  return out;
}

/// Returns [r, g, b, alpha(0..1)] for a point in unit space.
List<double> _shade(double x, double y) {
  // Squircle background (superellipse, n = 5) with 4% margin.
  final cx = (x - 0.5) / 0.46, cy = (y - 0.5) / 0.46;
  if (math.pow(cx.abs(), 5) + math.pow(cy.abs(), 5) > 1) return [0, 0, 0, 0];

  // Diagonal gradient ember (#FF6A3D) -> magenta (#E5337A), with a soft top light.
  final t = ((x + y) / 2).clamp(0.0, 1.0);
  var r = _lerp(255, 229, t), g = _lerp(106, 51, t), b = _lerp(61, 122, t);
  final light = (1 - y) * 0.10;
  r = r + (255 - r) * light;
  g = g + (255 - g) * light;
  b = b + (255 - b) * light;
  final bg = [r, g, b, 1.0];
  const white = [255.0, 255.0, 255.0, 1.0];

  // Reel
  const rx = 0.42, ry = 0.45, rr = 0.255;
  final dx = x - rx, dy = y - ry;
  final d = math.sqrt(dx * dx + dy * dy);

  // Tape: leaves the reel's bottom tangentially and runs right.
  const tapeTop = ry + rr - 0.075, tapeBottom = ry + rr;
  if (y >= tapeTop && y <= tapeBottom && x >= rx && x <= 0.80) {
    // sprocket holes along the tape
    final local = (x - rx) / 0.06;
    final inHole =
        (local - local.floorToDouble()) > 0.35 && (local - local.floorToDouble()) < 0.65 && y > tapeTop + 0.022 && y < tapeBottom - 0.022 && x > rx + rr * 0.6;
    return inHole ? bg : white;
  }
  // Tape end cut at an angle (looks like a trimmed strip).
  if (y >= tapeTop && y <= tapeBottom && x > 0.80 && x < 0.80 + (y - tapeTop) * 0.6) return white;

  if (d <= rr) {
    // Hub hole
    if (d <= 0.032) return bg;
    // Five spoke holes
    for (var i = 0; i < 5; i++) {
      final ang = -math.pi / 2 + i * 2 * math.pi / 5;
      final hx = rx + math.cos(ang) * 0.135, hy = ry + math.sin(ang) * 0.135;
      final hd = math.sqrt((x - hx) * (x - hx) + (y - hy) * (y - hy));
      if (hd <= 0.062) return bg;
    }
    return white;
  }

  // Spark (four-point star) top-right.
  const sx = 0.755, sy = 0.235;
  final ax = (x - sx).abs(), ay = (y - sy).abs();
  if (math.sqrt(ax) + math.sqrt(ay) <= math.sqrt(0.085)) return white;
  // Small companion spark.
  const s2x = 0.84, s2y = 0.36;
  final bx = (x - s2x).abs(), by = (y - s2y).abs();
  if (math.sqrt(bx) + math.sqrt(by) <= math.sqrt(0.035)) return [255, 255, 255, 0.85];

  return bg;
}

double _lerp(double a, double b, double t) => a + (b - a) * t;
