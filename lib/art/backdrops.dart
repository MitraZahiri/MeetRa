// Painted parallax backdrops: a sky and four layers of scenery for every realm, plus the
// underground, which fades in as Ra goes down into the rooms below the surface.
// Unlike the pixel-art level they are drawn with smooth shapes, gradients, glows and mist
// at twice the world resolution, so they read as soft painted scenery behind the play.
// Every layer is 480 x 270 world pixels and wraps left to right without a seam.
// A realm can also bring things to life on a layer: they are drawn every frame on top of
// that layer, in its own coordinates, so they scroll with it (leaves sway, a caravan walks).

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui';

import '../world/world.dart';
import 'pixel.dart';
import 'sun_eye.dart';

const backdropW = 480.0;
const backdropH = 270.0;
const backdropScale = 2.0; // image pixels per world pixel

// How far each layer moves with the camera: sky, clouds, far, middle, near
const backdropParallax = [0.0, 0.05, 0.15, 0.32, 0.55];

// Draws the moving things of one layer at time [t] (seconds), in layer coordinates.
// Anything placed within 0..backdropW is repeated a tile width apart by the renderer.
typedef BackdropLive = void Function(Canvas c, double t);

class Backdrop {
  Backdrop(this.layers, [this.live = const {}]);
  final List<ui.Image> layers;
  final Map<int, BackdropLive> live; // layer index -> its moving things

  void dispose() {
    for (final l in layers) {
      l.dispose();
    }
  }
}

typedef _Painter = void Function(Canvas c, math.Random r);

// [theme] null paints the underground
Backdrop paintBackdrop(RealmTheme? theme) {
  final painters = theme == null ? _underground : _realms[theme]!;
  return Backdrop([
    for (final (i, p) in painters.indexed)
      () {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec)..scale(backdropScale);
        final seed = theme == null ? 900 + i : theme.index * 10 + i;
        p(c, math.Random(seed));
        _grain(c, math.Random(seed + 5000));
        return rec.endRecording().toImageSync((backdropW * backdropScale).toInt(), (backdropH * backdropScale).toInt());
      }(),
  ], theme == null ? _undergroundLive : _live[theme] ?? const {});
}

// ---------- Helpers ----------

const W = backdropW;
const H = backdropH;

Paint _fill(String c, [double a = 1]) => Paint()..color = hex(c).withValues(alpha: a);

// A fine grain of light and dark specks, like ink on rough paper. It lands only where the
// layer is already painted, so a layer's open sky stays clear for the layers behind it.
void _grain(Canvas c, math.Random r, {int n = 4000, double a = 0.07}) {
  Float32List specks() => Float32List.fromList([for (var i = 0; i < n; i++) ...[r.nextDouble() * W, r.nextDouble() * H]]);
  for (final color in ['#ffffff', '#000000']) {
    c.drawRawPoints(
        PointMode.points,
        specks(),
        Paint()
          ..color = hex(color).withValues(alpha: a)
          ..strokeWidth = 0.7
          ..blendMode = BlendMode.srcATop);
  }
}

// Colors spread evenly from top to bottom unless [stops] place them
Paint _vgrad(double top, double bottom, List<String> colors, [List<double>? stops]) => Paint()
  ..shader = Gradient.linear(Offset(0, top), Offset(0, bottom), colors.map(hex).toList(),
      stops ?? [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)]);

// Draws [f] three times, a tile width apart, so shapes crossing an edge wrap round
void _wrap(void Function(double dx) f) {
  for (final dx in [-W, 0.0, W]) {
    f(dx);
  }
}

void _sky(Canvas c, List<String> colors, [List<double>? stops]) => c.drawRect(const Rect.fromLTWH(0, 0, W, H), _vgrad(0, H, colors, stops));

// A soft horizontal band of mist
void _mist(Canvas c, double y, double h, String color, double a) => c.drawRect(
      Rect.fromLTWH(0, y - h, W, h * 2),
      Paint()
        ..shader = Gradient.linear(Offset(0, y - h), Offset(0, y + h),
            [hex(color).withValues(alpha: 0), hex(color).withValues(alpha: a), hex(color).withValues(alpha: 0)], const [0, 0.5, 1]),
    );

void _glow(Canvas c, Offset o, double r, String color, double a) => c.drawCircle(
      o,
      r,
      Paint()..shader = Gradient.radial(o, r, [hex(color).withValues(alpha: a), hex(color).withValues(alpha: 0)]),
    );

// A ridge across the whole tile: [n] random heights joined smoothly (or as sharp peaks),
// closed down to the bottom. Point n is point 0 again, so the ridge wraps.
Path _ridge(math.Random r, double base, double amp, int n, {bool sharp = false, double bottom = H}) {
  final hs = List.generate(n, (_) => r.nextDouble());
  double y(int i) => base - hs[i % n] * amp;
  final step = W / n;
  final p = Path()
    ..moveTo(-step, bottom)
    ..lineTo(-step, y(n - 1));
  for (var i = 0; i <= n + 1; i++) {
    final x = i * step;
    if (sharp) {
      p.lineTo(x - step / 2, y(i) + amp * 0.35 + (i.isEven ? 4 : -2));
      p.lineTo(x, y(i));
    } else {
      p.quadraticBezierTo(x - step / 2, y(i - 1 < 0 ? n - 1 : i - 1), x, y(i));
    }
  }
  return p
    ..lineTo(W + step, bottom)
    ..close();
}

// A shape filled with a vertical gradient, with a lit rim on its upper-left edge
void _shape(Canvas c, Path p, Rect box, List<String> colors, {String? rim, double rimA = 0.6}) {
  c.drawPath(p, _vgrad(box.top, box.bottom, colors));
  if (rim == null) return;
  c.save();
  c.clipPath(p);
  c.drawPath(
      p.shift(const Offset(1.5, 1.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = hex(rim).withValues(alpha: rimA));
  c.restore();
}

// Soft painted clouds: overlapping puffs, lit on top, shadowed below
void _clouds(Canvas c, math.Random r, int n, String light, String shade, double a, {double yMin = 20, double yMax = 110}) {
  for (var i = 0; i < n; i++) {
    final x = i * W / n + r.nextDouble() * 40;
    final y = yMin + r.nextDouble() * (yMax - yMin);
    final s = 0.7 + r.nextDouble() * 0.7;
    final puffs = [for (var k = 0; k < 6; k++) (k * 9.0 * s - 22 * s, -math.sin(k / 5 * math.pi) * 9 * s + r.nextDouble() * 3, (7 + r.nextDouble() * 6) * s)];
    _wrap((dx) {
      for (final (px, py, pr) in puffs) {
        c.drawCircle(Offset(x + dx + px, y + py + 2), pr, _fill(shade, a));
      }
      for (final (px, py, pr) in puffs) {
        c.drawCircle(
            Offset(x + dx + px, y + py),
            pr * 0.92,
            Paint()
              ..shader = Gradient.linear(Offset(0, y + py - pr), Offset(0, y + py + pr), [hex(light).withValues(alpha: a), hex(shade).withValues(alpha: a)]));
      }
    });
  }
}

// A round tree crown made of puffs, darker underneath
// [seed] fixes its shape, so the copies drawn by _wrap match across the seam
void _crown(Canvas c, int seed, Offset at, double size, String dark, String mid, String light) {
  final r = math.Random(seed);
  final puffs = [for (var k = 0; k < 7; k++) (Offset((r.nextDouble() - 0.5) * size * 1.4, (r.nextDouble() - 0.6) * size * 0.9), size * (0.45 + r.nextDouble() * 0.3))];
  for (final (o, rr) in puffs) {
    c.drawCircle(at + o + const Offset(0, 3), rr, _fill(dark));
  }
  for (final (o, rr) in puffs) {
    c.drawCircle(at + o, rr * 0.9, Paint()..shader = Gradient.radial(at + o - Offset(rr * 0.3, rr * 0.4), rr * 1.2, [hex(light), hex(mid)]));
  }
}

/// ---------- Flat painted plants, shared by the green realms ----------

Offset _dir(double a) => Offset(math.cos(a), math.sin(a));

// A fan palm like a paper parasol: a round crown of leaf spokes on a slim ringed trunk.
// [tilt] squashes the crown, as if seen a little from below.
void _fanPalm(Canvas c, Offset top, double radius, double trunkH, String trunk, String crown, String spoke, {double tilt = 1, double turn = 0}) {
  final tw = math.max(2.0, radius * 0.14);
  c.drawRect(Rect.fromLTWH(top.dx - tw / 2, top.dy, tw, trunkH), _fill(trunk));
  for (var y = top.dy + radius * 0.6; y < top.dy + trunkH; y += 4) {
    c.drawRect(Rect.fromLTWH(top.dx - tw / 2, y, tw, 0.8), _fill('#000000', 0.18));
  }
  c.save();
  c.translate(top.dx, top.dy);
  c.scale(1, tilt);
  // The crown's rim is notched where the leaves split
  const n = 18;
  final rim = Path();
  for (var k = 0; k <= n * 2; k++) {
    final p = _dir(turn + k / (n * 2) * math.pi * 2) * radius * (k.isEven ? 1 : 0.9);
    k == 0 ? rim.moveTo(p.dx, p.dy) : rim.lineTo(p.dx, p.dy);
  }
  c.drawPath(rim..close(), _fill(crown));
  final ink = Paint()
    ..color = hex(spoke)
    ..strokeWidth = math.max(0.7, radius * 0.05)
    ..strokeCap = StrokeCap.round;
  for (var k = 0; k < n; k++) {
    final a = turn + (k + 0.5) / n * math.pi * 2;
    c.drawLine(_dir(a) * radius * 0.1, _dir(a) * radius * 0.88, ink);
  }
  c.drawCircle(Offset.zero, radius * 0.1, _fill(spoke));
  c.restore();
}

// A long leaf from [base] along [angle], with a midrib and slashes down its sides
void _leaf(Canvas c, Offset base, double angle, double len, double width, String fill, {String? vein, int slits = 0}) {
  c.save();
  c.translate(base.dx, base.dy);
  c.rotate(angle);
  c.drawPath(
      Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(len * 0.35, -width, len, 0)
        ..quadraticBezierTo(len * 0.35, width, 0, 0)
        ..close(),
      _fill(fill));
  if (vein != null) {
    final v = Paint()
      ..color = hex(vein)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, width * 0.09)
      ..strokeCap = StrokeCap.round;
    c.drawLine(Offset.zero, Offset(len * 0.92, 0), v);
    for (var k = 1; k <= slits; k++) {
      final x = len * k / (slits + 1);
      final w = width * 0.75 * math.sin(math.pi * (0.25 + 0.75 * x / len));
      for (final s in [-1.0, 1.0]) {
        c.drawLine(Offset(x, 0), Offset(x + len * 0.12, s * w), v);
      }
    }
  }
  c.restore();
}

// A star flower of five slim petals round a dark eye
void _flower(Canvas c, Offset at, double size, String petal, String eye, double turn) {
  for (var k = 0; k < 5; k++) {
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(turn + k * math.pi * 2 / 5);
    c.drawOval(Rect.fromLTWH(size * 0.1, -size * 0.17, size, size * 0.34), _fill(petal));
    c.restore();
  }
  c.drawCircle(at, size * 0.16, _fill(eye));
}

// A fan of narrow upright blades, like a clump of sword plants
void _blades(Canvas c, math.Random r, Offset base, double h, int n, String color) {
  for (var k = 0; k < n; k++) {
    final a = -math.pi / 2 + (k / (n - 1) - 0.5) * 1.1 + (r.nextDouble() - 0.5) * 0.15;
    _leaf(c, base, a, h * (0.6 + r.nextDouble() * 0.4), h * 0.07, color);
  }
}

// A round bush covered in rows of small oval leaves
void _scaleBush(Canvas c, math.Random r, Offset base, double w, double h, String body, String leaf) {
  final dome = Path()
    ..moveTo(base.dx - w, base.dy)
    ..cubicTo(base.dx - w, base.dy - h * 1.3, base.dx + w, base.dy - h * 1.3, base.dx + w, base.dy)
    ..close();
  c.drawPath(dome, _fill(body));
  c.save();
  c.clipPath(dome);
  var row = 0;
  for (var y = base.dy - h; y < base.dy; y += 5, row++) {
    for (var x = base.dx - w + (row.isEven ? 0 : 3); x < base.dx + w; x += 6) {
      c.save();
      c.translate(x + r.nextDouble() * 2, y + r.nextDouble() * 2);
      c.rotate(-0.5 + r.nextDouble() * 0.3);
      c.drawOval(const Rect.fromLTWH(-2.6, -1.3, 5.2, 2.6), _fill(leaf));
      c.restore();
    }
  }
  c.restore();
}

// ---------- Hearthvale: a deep green jungle round a sunny clearing ----------

final List<_Painter> _vale = [
  (c, r) {
    _sky(c, ['#2e5a48', '#5f9474', '#b8d49a', '#e8eebc'], [0, 0.35, 0.72, 1]);
    _glow(c, const Offset(240, 200), 170, '#fff4c0', 0.5);
    _glow(c, const Offset(360, 80), 90, '#fff8d8', 0.45);
    paintSunDisc(c, const Offset(360, 80), 1);
  },
  (c, r) => _clouds(c, r, 4, '#f4f8e0', '#b4d0a8', 0.55, yMax: 90),
  (c, r) {
    // Far fan palms fading into the green haze
    for (var i = 0; i < 9; i++) {
      final x = i * W / 9 + r.nextDouble() * 20;
      final y = 95 + r.nextDouble() * 55;
      final rad = 14 + r.nextDouble() * 10;
      final turn = r.nextDouble();
      _wrap((dx) => _fanPalm(c, Offset(x + dx, y), rad, 240 - y, '#6a8a6a', '#7fa88a', '#a4c8a4', tilt: 0.8, turn: turn));
    }
    c.drawPath(_ridge(r, 205, 26, 10), _vgrad(170, 240, ['#5e8c6c', '#7aa47c']));
    _mist(c, 200, 34, '#dcecc0', 0.6);
  },
  (c, r) {
    // Tall fan palms, flowering trees, dark sword plants and leafy bushes
    for (var i = 0; i < 4; i++) {
      final x = i * 120.0 + r.nextDouble() * 40;
      final y = 45 + r.nextDouble() * 40;
      final rad = 26 + r.nextDouble() * 10;
      final turn = r.nextDouble();
      final (crown, spoke) = i.isEven ? ('#4f8a60', '#2f5e40') : ('#2a5a3c', '#5a9a68');
      _wrap((dx) => _fanPalm(c, Offset(x + dx, y), rad, 250 - y, '#b08a48', crown, spoke, tilt: 0.85, turn: turn));
    }
    for (var i = 0; i < 2; i++) {
      final x = i * 240.0 + 60 + r.nextDouble() * 60;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        final rr = math.Random(seed);
        c.drawPath(
            Path()
              ..moveTo(x + dx - 7, 250)
              ..quadraticBezierTo(x + dx - 2, 200, x + dx - 3, 160)
              ..lineTo(x + dx + 3, 160)
              ..quadraticBezierTo(x + dx + 2, 200, x + dx + 9, 250)
              ..close(),
            _fill('#3a2a22'));
        c.drawCircle(Offset(x + dx, 140), 34, _fill('#8a9a3a'));
        c.drawCircle(Offset(x + dx - 12, 132), 20, _fill('#9aaa44'));
        for (var k = 0; k < 9; k++) {
          final a = rr.nextDouble() * math.pi * 2;
          final d = rr.nextDouble() * 30;
          _flower(c, Offset(x + dx, 140) + _dir(a) * d, 5 + rr.nextDouble() * 3, '#f0a890', '#3a2a22', rr.nextDouble());
        }
      });
    }
    for (var i = 0; i < 5; i++) {
      final x = i * 96.0 + r.nextDouble() * 40;
      final seed = r.nextInt(1 << 20);
      final color = r.nextBool() ? '#6aa8a0' : '#1e3a2a';
      _wrap((dx) => _blades(c, math.Random(seed), Offset(x + dx, 252), 60.0 + seed % 30, 9, color));
    }
    for (var i = 0; i < 2; i++) {
      final x = i * 240.0 + 170 + r.nextDouble() * 40;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) => _scaleBush(c, math.Random(seed), Offset(x + dx, 252), 38, 46, '#1e4a2c', '#4a8a4a'));
    }
    // The sunny clearing floor
    c.drawRect(const Rect.fromLTWH(0, 248, W, 22), _vgrad(248, 270, ['#a8a83a', '#8a8a2e']));
    for (var i = 0; i < 60; i++) {
      c.drawOval(Rect.fromLTWH(r.nextDouble() * W, 250 + r.nextDouble() * 18, 3 + r.nextDouble() * 3, 1.4), _fill('#c8c058', 0.7));
    }
  },
  (c, r) {
    // Grass tufts and dark red star flowers at the bottom edge
    final grass = Paint()
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 70; i++) {
      final x = r.nextDouble() * W;
      final h = 5 + r.nextDouble() * 9;
      final lean = (r.nextDouble() - 0.5) * 5;
      grass.color = hex(r.nextBool() ? '#3e5a2a' : '#6a7a34');
      _wrap((dx) => c.drawLine(Offset(x + dx, 270), Offset(x + dx + lean, 270 - h), grass));
    }
    for (var i = 0; i < 4; i++) {
      final x = i * 120.0 + r.nextDouble() * 60;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        final rr = math.Random(seed);
        c.drawOval(Rect.fromCenter(center: Offset(x + dx, 272), width: 60, height: 26), _fill('#1e3a26'));
        for (var k = 0; k < 4; k++) {
          _flower(c, Offset(x + dx - 20 + k * 13 + rr.nextDouble() * 4, 258 + rr.nextDouble() * 8), 9 + rr.nextDouble() * 4, '#8a4a40', '#1a1014', rr.nextDouble());
        }
      });
    }
  },
];

// ---------- Storybook pieces: castles, round trees, curled clouds and stars ----------

// A slim four-pointed star, like those stitched into an old tapestry
void _star4(Canvas c, Offset at, double size, Paint paint) {
  final n = size * 0.22;
  c.drawPath(
      Path()
        ..moveTo(at.dx, at.dy - size)
        ..lineTo(at.dx + n, at.dy - n)
        ..lineTo(at.dx + size, at.dy)
        ..lineTo(at.dx + n, at.dy + n)
        ..lineTo(at.dx, at.dy + size)
        ..lineTo(at.dx - n, at.dy + n)
        ..lineTo(at.dx - size, at.dy)
        ..lineTo(at.dx - n, at.dy - n)
        ..close(),
      paint);
}

// Scatters [n] four-pointed stars over the top [depth] of the sky
void _starField(Canvas c, math.Random r, int n, double depth, String color) {
  for (var i = 0; i < n; i++) {
    final at = Offset(r.nextDouble() * W, 6 + r.nextDouble() * depth);
    final size = 1.2 + r.nextDouble() * r.nextDouble() * 3.5;
    final a = 0.45 + r.nextDouble() * 0.5;
    _wrap((dx) => _star4(c, at + Offset(dx, 0), size, _fill(color, a)));
  }
}

// A flat cloud like a painted ribbon, with a spiral curled into its biggest puff
void _curlCloud(Canvas c, Offset at, double w, String body, String curl) {
  final h = w * 0.16;
  final big = at + Offset(w * 0.3, -h * 0.5);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(at.dx, at.dy - h / 2, w, h), Radius.circular(h / 2)), _fill(body));
  c.drawCircle(big, h * 0.95, _fill(body));
  c.drawCircle(at + Offset(w * 0.56, -h * 0.3), h * 0.7, _fill(body));
  final spiral = Path();
  for (var k = 0; k <= 48; k++) {
    final p = big + _dir(math.pi + k / 48 * math.pi * 3.4) * h * 0.78 * (1 - k / 56);
    k == 0 ? spiral.moveTo(p.dx, p.dy) : spiral.lineTo(p.dx, p.dy);
  }
  c.drawPath(
      spiral,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(0.7, h * 0.09)
        ..strokeCap = StrokeCap.round
        ..color = hex(curl));
}

enum _Roof { cone, onion, battlements }

// A round tower standing on [base], [w] wide and [h] tall up to its roof: lit on the
// left, in shade on the right, with a column of lit slits if [window] is given.
// Returns the tip of its roof, where a banner can fly.
Offset _tower(Canvas c, double x, double base, double w, double h, _Roof roof, String wall, String shade, String top, {String? window}) {
  final y = base - h;
  c.drawRect(Rect.fromLTRB(x - w / 2, y, x + w / 2, base), _fill(wall));
  c.drawRect(Rect.fromLTRB(x + w * 0.12, y, x + w / 2, base), _fill(shade));
  if (window != null) {
    for (var wy = y + 5; wy < base - 10; wy += 13) {
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x - 1.1, wy, 2.2, 4.2), const Radius.circular(1.1)), _fill(window));
    }
  }
  switch (roof) {
    case _Roof.cone:
      final tip = Offset(x, y - w * 1.6);
      c.drawPath(
          Path()
            ..moveTo(x - w * 0.64, y + 1)
            ..lineTo(tip.dx, tip.dy)
            ..lineTo(x + w * 0.64, y + 1)
            ..close(),
          _fill(top));
      return tip;
    case _Roof.onion:
      final tip = Offset(x, y - w * 1.5);
      c.drawPath(
          Path()
            ..moveTo(x - w * 0.42, y + 1)
            ..cubicTo(x - w * 0.95, y - w * 0.5, x - w * 0.12, y - w * 0.85, tip.dx, tip.dy)
            ..cubicTo(x + w * 0.12, y - w * 0.85, x + w * 0.95, y - w * 0.5, x + w * 0.42, y + 1)
            ..close(),
          _fill(top));
      return tip;
    case _Roof.battlements:
      final m = w * 0.22;
      for (var k = 0; k < 3; k++) {
        c.drawRect(Rect.fromLTWH(x - w / 2 + k * (w - m) / 2, y - 3, m, 3), _fill(wall));
      }
      return Offset(x, y - 3);
  }
}

// A round tree on a thin trunk, its crown lit on the upper left like a cut-paper disc
void _roundTree(Canvas c, Offset base, double h, double radius, String trunk, String crown, String light) {
  final o = base - Offset(0, h);
  c.drawRect(Rect.fromLTWH(base.dx - radius * 0.08, o.dy, radius * 0.16, h), _fill(trunk));
  c.drawCircle(o, radius, _fill(crown));
  c.save();
  c.clipPath(Path()..addOval(Rect.fromCircle(center: o, radius: radius)));
  c.drawCircle(o - Offset(radius * 0.5, radius * 0.5), radius * 0.95, _fill(light));
  c.restore();
}

// A cypress like a tall dark flame
void _cypress(Canvas c, Offset base, double h, double w, String color) {
  c.drawPath(
      Path()
        ..moveTo(base.dx, base.dy - h)
        ..quadraticBezierTo(base.dx + w, base.dy - h * 0.4, base.dx + w * 0.3, base.dy)
        ..lineTo(base.dx - w * 0.3, base.dy)
        ..quadraticBezierTo(base.dx - w, base.dy - h * 0.4, base.dx, base.dy - h)
        ..close(),
      _fill(color));
}

// ---------- Crownhold: a storybook citadel on its hill at dusk, over a town of lit windows ----------

// The citadel's towers: offset from its middle, width, height, roof
const _citadelX = 150.0;
const _citadelBase = 188.0;
const _citadel = [
  (-56.0, 11.0, 34.0, _Roof.cone),
  (-38.0, 14.0, 52.0, _Roof.onion),
  (-18.0, 10.0, 70.0, _Roof.cone),
  (0.0, 20.0, 58.0, _Roof.onion),
  (20.0, 10.0, 82.0, _Roof.cone),
  (38.0, 14.0, 46.0, _Roof.battlements),
  (56.0, 11.0, 30.0, _Roof.cone),
];

Offset _citadelTip(int k) {
  final (ox, w, h, roof) = _citadel[k];
  final y = _citadelBase - h;
  return Offset(_citadelX + ox, roof == _Roof.cone ? y - w * 1.6 : y - w * 1.5);
}

// The town's hill, whole waves across the tile so it wraps
double _townHill(double x) => 238 - 7 * math.sin(x / W * math.pi * 4 + 0.5) - 4 * math.sin(x / W * math.pi * 10 + 1.3);

final List<_Painter> _city = [
  (c, r) {
    _sky(c, ['#141c4a', '#2c4690', '#7484bc', '#e4ae88', '#f6d6a2'], [0, 0.32, 0.58, 0.84, 1]);
    _starField(c, r, 34, 120, '#fff2cc');
    _glow(c, const Offset(150, 230), 190, '#ffd8a0', 0.45);
    paintSunDisc(c, const Offset(360, 80), 1);
  },
  (c, r) {
    for (var i = 0; i < 5; i++) {
      final at = Offset(i * W / 5 + r.nextDouble() * 50, 30 + r.nextDouble() * 90);
      final w = 60 + r.nextDouble() * 50;
      final light = at.dy > 80;
      _wrap((dx) => _curlCloud(c, at + Offset(dx, 0), w, light ? '#f2c8a8' : '#8a8cc4', light ? '#c88a78' : '#5a5c98'));
    }
  },
  (c, r) {
    // Pale far hills, and the citadel on the highest of them
    c.drawPath(_ridge(r, 222, 26, 7), _vgrad(190, 250, ['#7a7cb4', '#9890c0']));
    _wrap((dx) {
      final x = _citadelX + dx;
      c.drawPath(
          Path()
            ..moveTo(x - 130, 240)
            ..cubicTo(x - 80, 200, x - 60, 184, x, 182)
            ..cubicTo(x + 60, 184, x + 80, 200, x + 130, 240)
            ..close(),
          _fill('#6e6aa6'));
      // The curtain wall between the towers
      c.drawRect(Rect.fromLTRB(x - 58, _citadelBase - 16, x + 58, _citadelBase + 4), _fill('#9c98cc'));
      for (var mx = x - 58; mx < x + 56; mx += 6) {
        c.drawRect(Rect.fromLTWH(mx, _citadelBase - 19, 3.5, 3), _fill('#9c98cc'));
      }
      c.drawPath(
          Path()
            ..moveTo(x - 6, _citadelBase + 4)
            ..lineTo(x - 6, _citadelBase - 6)
            ..quadraticBezierTo(x, _citadelBase - 13, x + 6, _citadelBase - 6)
            ..lineTo(x + 6, _citadelBase + 4)
            ..close(),
          _fill('#3a2e5a'));
      for (final (ox, w, h, roof) in _citadel) {
        _tower(c, x + ox, _citadelBase, w, h, roof, '#b4b0dc', '#9490c4', roof == _Roof.onion ? '#d8a868' : '#5a4e96', window: '#ffe2a0');
      }
    });
    _mist(c, 226, 26, '#f2c8b0', 0.55);
  },
  (c, r) {
    // The town on its hill: gabled houses with lit windows among round trees and cypresses
    c.drawPath(_dune(_townHill), _vgrad(220, 270, ['#46507e', '#2a3058']));
    var x = 4.0;
    while (x < W - 14) {
      final w = 12 + r.nextDouble() * 10;
      final h = 10 + r.nextDouble() * 10;
      final kind = r.nextDouble();
      final cx = x + w / 2;
      final base = _townHill(cx) + 4;
      if (kind < 0.18) {
        _cypress(c, Offset(cx, base), 26 + r.nextDouble() * 12, 5, '#1e2a48');
      } else if (kind < 0.32) {
        _roundTree(c, Offset(cx, base), 14 + r.nextDouble() * 6, 7 + r.nextDouble() * 3, '#1e2238', '#2e4a5a', '#466a6e');
      } else {
        final wall = r.nextBool() ? '#8a84b0' : '#a08aa4';
        c.drawRect(Rect.fromLTWH(x, base - h, w, h + 6), _fill(wall));
        c.drawRect(Rect.fromLTWH(x + w * 0.55, base - h, w * 0.45, h + 6), _fill('#000000', 0.12));
        c.drawPath(
            Path()
              ..moveTo(x - 2, base - h + 0.5)
              ..lineTo(cx, base - h - w * 0.6)
              ..lineTo(x + w + 2, base - h + 0.5)
              ..close(),
            _fill(r.nextBool() ? '#5a3a5e' : '#7a4048'));
        for (var k = 0; k < (w > 17 ? 2 : 1); k++) {
          final wx = w > 17 ? x + w * (0.3 + k * 0.4) : cx;
          final lit = r.nextDouble() < 0.75;
          c.drawRect(Rect.fromLTWH(wx - 1.5, base - h + 4, 3, 4), _fill(lit ? '#ffcc70' : '#2a2640'));
          if (lit) _glow(c, Offset(wx, base - h + 6), 6, '#ffc060', 0.3);
        }
      }
      x += w + 1 + r.nextDouble() * 6;
    }
  },
  (c, r) {
    // A dark hedge in front, with cypresses and lanterns on posts
    c.drawPath(_dune((x) => 258 - 4 * math.sin(x / W * math.pi * 6 + 0.2) - 2 * math.sin(x / W * math.pi * 14)), _fill('#10142a'));
    for (var i = 0; i < 5; i++) {
      final x = i * 96.0 + r.nextDouble() * 40;
      final h = 50 + r.nextDouble() * 30;
      _wrap((dx) {
        _cypress(c, Offset(x + dx, 272), h, 9, '#0c1024');
        _cypress(c, Offset(x + dx + 12, 272), h * 0.7, 7, '#10162e');
      });
    }
    for (var i = 0; i < 3; i++) {
      final x = i * 160.0 + 60 + r.nextDouble() * 40;
      _wrap((dx) {
        c.drawRect(Rect.fromLTWH(x + dx - 0.8, 238, 1.6, 34), _fill('#0c1024'));
        c.drawRect(Rect.fromLTWH(x + dx - 3, 232, 6, 7), _fill('#0c1024'));
        c.drawRect(Rect.fromLTWH(x + dx - 2, 233.5, 4, 4), _fill('#ffd080'));
        _glow(c, Offset(x + dx, 235.5), 16, '#ffc060', 0.4);
      });
    }
  },
];

// ---------- The Serpent Sands: layered dunes under a burning evening sky ----------

// The crest of the middle dune, where the caravan walks. Whole waves across the tile, so it wraps.
double _duneCrest(double x) => 214 - 9 * math.sin(x / W * math.pi * 4 + 0.7) - 5 * math.sin(x / W * math.pi * 6 + 1.9);

// A dune ridge filled down to the bottom, following [y] across the tile
Path _dune(double Function(double x) y) {
  final p = Path()..moveTo(0, H);
  for (var x = 0.0; x <= W; x += 4) {
    p.lineTo(x, y(x));
  }
  return p
    ..lineTo(W, H)
    ..close();
}

// A date palm: a curved trunk and a burst of drooping fronds
void _datePalm(Canvas c, Offset base, double h, String color) {
  final top = base + Offset(h * 0.12, -h);
  c.drawPath(
      Path()
        ..moveTo(base.dx - 1.6, base.dy)
        ..quadraticBezierTo(base.dx + h * 0.02, base.dy - h * 0.5, top.dx - 0.8, top.dy)
        ..lineTo(top.dx + 0.8, top.dy)
        ..quadraticBezierTo(base.dx + h * 0.06, base.dy - h * 0.5, base.dx + 1.6, base.dy)
        ..close(),
      _fill(color));
  for (var k = 0; k < 9; k++) {
    final a = -math.pi + k / 8 * math.pi;
    final droop = math.cos(a).abs();
    _leaf(c, top, a + droop * 0.5 * math.cos(a).sign, h * (0.3 + 0.12 * droop), h * 0.05, color);
  }
}

final List<_Painter> _desert = [
  (c, r) {
    _sky(c, ['#e8742a', '#f08c34', '#f6a848', '#f8bc5c'], [0, 0.35, 0.7, 1]);
    // A great pale sun behind the golden one
    c.drawCircle(const Offset(360, 80), 62, _fill('#f8d478', 0.9));
    _glow(c, const Offset(360, 80), 120, '#ffe0a0', 0.35);
    paintSunDisc(c, const Offset(360, 80), 1);
  },
  (c, r) {
    // Long flat streaks of evening cloud
    for (var i = 0; i < 9; i++) {
      final x = r.nextDouble() * W;
      final y = 20 + r.nextDouble() * 120;
      final w = 60 + r.nextDouble() * 120;
      final h = 3 + r.nextDouble() * 5;
      final color = r.nextBool() ? '#f8b860' : '#e0762e';
      _wrap((dx) => c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x + dx, y, w, h), Radius.circular(h / 2)), _fill(color, 0.55)));
    }
  },
  (c, r) {
    // Far dunes, two rows fading into the glare
    double wave(double x, double base, double amp, double ph, int n) => base - amp * (0.5 + 0.5 * math.sin(x / W * math.pi * 2 * n + ph));
    c.drawPath(_dune((x) => wave(x, 190, 30, 0.4, 3) - 6 * math.sin(x / W * math.pi * 10)), _fill('#f2a050'));
    c.drawPath(_dune((x) => wave(x, 205, 24, 2.2, 4)), _fill('#ec8c40'));
    _mist(c, 205, 22, '#f8c070', 0.45);
  },
  (c, r) {
    // The caravan's dune, shaded on its far slopes, with a pair of date palms
    final dune = _dune(_duneCrest);
    c.drawPath(dune, _vgrad(195, 270, ['#d8682a', '#c45a24']));
    c.save();
    c.clipPath(dune);
    // The same crest a little lower and to the right leaves a lit band along the sunny slopes
    c.drawPath(_dune((x) => _duneCrest(x - 18) + 7), _fill('#b44e20', 0.8));
    c.restore();
    for (var i = 0; i < 2; i++) {
      final x = 70 + i * 22 + r.nextDouble() * 6;
      _datePalm(c, Offset(x, _duneCrest(x) + 2), 30 + r.nextDouble() * 10, '#8a3a1a');
    }
  },
  (c, r) {
    // A dark dune sweeping across the front, with dry tufts and stones
    c.drawPath(_dune((x) => 252 - 10 * math.sin(x / W * math.pi * 2 + 0.3) - 4 * math.sin(x / W * math.pi * 6)), _vgrad(238, 270, ['#7a3418', '#4a1e10']));
    final tuft = Paint()
      ..color = hex('#3a160c')
      ..strokeWidth = 1
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final x = r.nextDouble() * W;
      final y = 268.0 - r.nextDouble() * 6;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        final rr = math.Random(seed);
        for (var k = 0; k < 6; k++) {
          c.drawLine(Offset(x + dx, y), Offset(x + dx + (k - 2.5) * 2.5, y - 6 - rr.nextDouble() * 7), tuft);
        }
      });
    }
  },
];

// ---------- Sky Spine & Frostwood: snowy firs under jagged peaks, and a demon carved in the rock ----------

// A fir of stacked tiers, each tier capped with snow along its upper slopes
void _fir(Canvas c, Offset base, double h, double w, String color, String snow, {int tiers = 4}) {
  c.drawRect(Rect.fromLTWH(base.dx - w * 0.06, base.dy - h * 0.2, w * 0.12, h * 0.2), _fill(color));
  for (var k = 0; k < tiers; k++) {
    final top = base.dy - h + k * h * 0.2;
    final bottom = top + h * 0.36;
    final half = w / 2 * (0.45 + 0.55 * (k + 1) / tiers);
    c.drawPath(
        Path()
          ..moveTo(base.dx, top)
          ..lineTo(base.dx + half, bottom)
          ..lineTo(base.dx - half, bottom)
          ..close(),
        _fill(color));
    // The snow lies thickest near the top of each tier and ends in a scalloped hem
    final sb = top + (bottom - top) * 0.45;
    final sh = half * 0.55;
    final cap = Path()
      ..moveTo(base.dx, top)
      ..lineTo(base.dx + sh, sb);
    for (var s = 3; s >= 0; s--) {
      final x = base.dx - sh + s * sh / 2;
      cap.quadraticBezierTo(x + sh / 4, sb + 2.2, x, sb);
    }
    c.drawPath(cap..close(), _fill(snow));
  }
}

final List<_Painter> _mountain = [
  (c, r) {
    _sky(c, ['#24406a', '#4a74a0', '#a8c8d8', '#e8f0ec'], [0, 0.38, 0.75, 1]);
    _starField(c, r, 18, 70, '#ffffff');
    paintSunDisc(c, const Offset(360, 80), 1);
  },
  (c, r) {
    for (var i = 0; i < 4; i++) {
      final at = Offset(i * W / 4 + r.nextDouble() * 50, 40 + r.nextDouble() * 80);
      final w = 70 + r.nextDouble() * 50;
      _wrap((dx) => _curlCloud(c, at + Offset(dx, 0), w, '#eef4f6', '#a8c0d0'));
    }
  },
  (c, r) {
    // Two rows of sharp peaks, the far one paler, each capped with flat bands of snow
    for (final (base, amp, n, rock, snowLine) in [(185.0, 105.0, 11, '#8aa4c0', 135.0), (210.0, 80.0, 9, '#6a86a8', 168.0)]) {
      final p = _ridge(r, base, amp, n, sharp: true);
      c.drawPath(p, _fill(rock));
      c.save();
      c.clipPath(p);
      c.drawPath(_ridge(math.Random(n), snowLine, 14, n * 3, sharp: true, bottom: 0), _fill('#f4f8fa'));
      // The shaded right-hand faces, as long diagonal stripes
      for (var x = -40.0; x < W; x += 22) {
        c.drawPath(
            Path()
              ..moveTo(x, 60)
              ..lineTo(x + 8, 60)
              ..lineTo(x + 58, H)
              ..lineTo(x + 50, H)
              ..close(),
            _fill('#1a3050', 0.12));
      }
      c.restore();
    }
    _mist(c, 214, 30, '#eef4f4', 0.8);
  },
  (c, r) {
    final p = _ridge(r, 232, 60, 8, sharp: true);
    _shape(c, p, const Rect.fromLTWH(0, 160, 0, 110), ['#4e6a84', '#2e4458'], rim: '#e4f0f4', rimA: 0.8);
    // The demon's face, hewn into the mountain long ago, its eyes still glowing
    const fx = 330.0, fy = 200.0;
    final face = Path()
      ..moveTo(fx - 42, 270)
      ..lineTo(fx - 46, fy - 10)
      ..lineTo(fx - 30, fy - 46)
      ..lineTo(fx - 18, fy - 40)
      ..lineTo(fx, fy - 58)
      ..lineTo(fx + 18, fy - 40)
      ..lineTo(fx + 30, fy - 46)
      ..lineTo(fx + 46, fy - 10)
      ..lineTo(fx + 42, 270)
      ..close();
    _shape(c, face, const Rect.fromLTWH(0, fy - 58, 0, 128), ['#4a5a6a', '#26323e'], rim: '#b8c8d4', rimA: 0.5);
    // Snow settled on the brow
    c.drawPath(
        Path()
          ..moveTo(fx - 30, fy - 46)
          ..lineTo(fx - 18, fy - 40)
          ..lineTo(fx, fy - 58)
          ..lineTo(fx + 18, fy - 40)
          ..lineTo(fx + 30, fy - 46)
          ..lineTo(fx + 34, fy - 38)
          ..lineTo(fx, fy - 48)
          ..lineTo(fx - 34, fy - 38)
          ..close(),
        _fill('#f4f8fa'));
    for (final s in [-1.0, 1.0]) {
      final eye = Path()
        ..moveTo(fx + s * 8, fy - 22)
        ..lineTo(fx + s * 24, fy - 28)
        ..lineTo(fx + s * 20, fy - 18)
        ..close();
      c.drawPath(eye, _fill('#1a1416'));
      _glow(c, Offset(fx + s * 17, fy - 22), 12, '#ff5020', 0.6);
      c.drawCircle(Offset(fx + s * 17, fy - 22), 2.5, _fill('#ff8a3a'));
    }
    // The open mouth, a cave lined with fangs
    final mouth = Path()
      ..moveTo(fx - 26, 270)
      ..lineTo(fx - 26, fy + 8)
      ..quadraticBezierTo(fx, fy - 6, fx + 26, fy + 8)
      ..lineTo(fx + 26, 270)
      ..close();
    c.drawPath(mouth, _vgrad(fy, 270, ['#0e0c10', '#2a2a30']));
    for (var k = 0; k < 6; k++) {
      final tx = fx - 22 + k * 8.8;
      c.drawPath(
          Path()
            ..moveTo(tx - 3, fy + 4 - (k == 0 || k == 5 ? -4 : 0))
            ..lineTo(tx, fy + 14)
            ..lineTo(tx + 3, fy + 4 - (k == 0 || k == 5 ? -4 : 0))
            ..close(),
          _fill('#5a6468'));
    }
    // A wood of snowy firs on the slopes, kept clear of the face
    for (var i = 0; i < 26; i++) {
      final x = r.nextDouble() * W;
      if ((x - fx).abs() < 52) continue;
      final y = 232 + r.nextDouble() * 34;
      final h = 22 + (y - 232) * 0.9 + r.nextDouble() * 8;
      _wrap((dx) => _fir(c, Offset(x + dx, y), h, h * 0.55, '#24405a', '#e8f2f6'));
    }
    _mist(c, 258, 18, '#e0eef0', 0.5);
  },
  (c, r) {
    // Tall dark firs at the edge of the wood and a bank of snow in front
    for (var i = 0; i < 4; i++) {
      final x = i * 120.0 + r.nextDouble() * 60;
      final h = 90 + r.nextDouble() * 40;
      _wrap((dx) {
        _fir(c, Offset(x + dx, 266), h, h * 0.5, '#0e2032', '#dce8f0', tiers: 5);
        _fir(c, Offset(x + dx + 22, 268), h * 0.6, h * 0.32, '#14283c', '#dce8f0');
      });
    }
    c.drawPath(_dune((x) => 262 - 3 * math.sin(x / W * math.pi * 8 + 0.4) - 2 * math.sin(x / W * math.pi * 18)), _vgrad(255, 270, ['#f4f8fa', '#c8d8e4']));
  },
];

// ---------- The Duskland: banded hills of grass under a red evening, and the Khan's tents ----------

// The hill the tents stand on, whole waves across the tile so it wraps
double _steppeHill(double x) => 236 - 8 * math.sin(x / W * math.pi * 2 + 0.6) - 3 * math.sin(x / W * math.pi * 8 + 2.1);

// Where the felt tents stand, and how wide each is
const _tents = [(70.0, 17.0), (104.0, 12.0), (250.0, 19.0), (392.0, 15.0)];

// The top of a tent's smoke hole
Offset _tentTop(int k) {
  final (x, w) = _tents[k];
  return Offset(x, _steppeHill(x) - w * 1.45);
}

final List<_Painter> _steppe = [
  (c, r) {
    _sky(c, ['#24183e', '#5e3266', '#c45a5e', '#f0a060', '#f8cc80'], [0, 0.3, 0.6, 0.85, 1]);
    _starField(c, r, 22, 80, '#ffe8c8');
    _glow(c, const Offset(150, 225), 170, '#ffd080', 0.5);
    paintSunDisc(c, const Offset(360, 80), 1);
  },
  (c, r) {
    for (var i = 0; i < 5; i++) {
      final at = Offset(i * W / 5 + r.nextDouble() * 50, 40 + r.nextDouble() * 100);
      final w = 60 + r.nextDouble() * 60;
      final low = at.dy > 95;
      _wrap((dx) => _curlCloud(c, at + Offset(dx, 0), w, low ? '#f4a07a' : '#7a4478', low ? '#c86450' : '#4e2a5a'));
    }
  },
  (c, r) {
    // Long bands of hills fading into the evening, each a little warmer than the last
    for (final (base, amp, n, color) in [(200.0, 16.0, 3, '#8a4a72'), (214.0, 14.0, 4, '#a85a6a'), (226.0, 10.0, 5, '#c47466')]) {
      c.drawPath(_dune((x) => base - amp * math.sin(x / W * math.pi * 2 * n + base)), _fill(color));
    }
    _mist(c, 224, 18, '#f8b884', 0.5);
  },
  (c, r) {
    // The grassy hill, striped like a woven field, with felt tents and tall poplars
    final hill = _dune(_steppeHill);
    c.drawPath(hill, _vgrad(215, 270, ['#b07a3a', '#7a4a26']));
    c.save();
    c.clipPath(hill);
    for (var k = 0; k < 5; k++) {
      c.drawPath(_dune((x) => _steppeHill(x) + 8 + k * 7 + 2 * math.sin(x / W * math.pi * 6 + k)), _fill(k.isEven ? '#000000' : '#ffe0a0', 0.07));
    }
    c.restore();
    for (var i = 0; i < 7; i++) {
      final x = r.nextDouble() * W;
      if (_tents.any((t) => (t.$1 - x).abs() < t.$2 + 6)) continue;
      final h = 34 + r.nextDouble() * 22;
      final color = r.nextBool() ? '#4a3a2a' : '#5a4a26';
      _wrap((dx) => _cypress(c, Offset(x + dx, _steppeHill(x) + 3), h, 6, color));
    }
    for (final (x, w) in _tents) {
      final y = _steppeHill(x) + 2;
      final tent = Path()
        ..moveTo(x - w, y)
        ..lineTo(x - w, y - w * 0.7)
        ..quadraticBezierTo(x - w * 0.5, y - w * 1.45, x, y - w * 1.45)
        ..quadraticBezierTo(x + w * 0.5, y - w * 1.45, x + w, y - w * 0.7)
        ..lineTo(x + w, y)
        ..close();
      c.drawPath(tent, _vgrad(y - w * 1.45, y, ['#f4e0bc', '#c8a478']));
      // Shade on the right, and a red band round the wall with a zigzag woven into it
      c.save();
      c.clipPath(tent);
      c.drawRect(Rect.fromLTWH(x + w * 0.2, y - w * 1.5, w * 0.8, w * 1.5), _fill('#5a2a20', 0.12));
      final band = y - w * 0.72;
      c.drawRect(Rect.fromLTWH(x - w, band, w * 2, 4), _fill('#b8342e'));
      final zig = Path()..moveTo(x - w, band + 3);
      for (var zx = x - w; zx <= x + w; zx += 3) {
        zig.lineTo(zx + 1.5, band + 1);
        zig.lineTo(zx + 3, band + 3);
      }
      c.drawPath(
          zig,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.7
            ..color = hex('#f8d070'));
      c.restore();
      c.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(x - w * 0.22, y - w * 0.6, w * 0.44, w * 0.6), topLeft: const Radius.circular(2), topRight: const Radius.circular(2)),
          _fill('#3a1a14'));
      _glow(c, Offset(x, y - w * 0.3), w * 0.7, '#ffb050', 0.35);
    }
  },
  (c, r) {
    // A dark bank of grass in front
    c.drawPath(_dune((x) => 262 - 3 * math.sin(x / W * math.pi * 4 + 1) - 2 * math.sin(x / W * math.pi * 14)), _vgrad(255, 270, ['#4a3018', '#2a1a10']));
  },
];

// ---------- The Marble West: a sea of curling waves, white cliffs and olive trees ----------

const _seaTop = 200.0;

final List<_Painter> _coast = [
  (c, r) {
    _sky(c, ['#2a6ab0', '#6aaad8', '#c8e6ee', '#f2f6ec'], [0, 0.42, 0.8, 1]);
    paintSunDisc(c, const Offset(360, 80), 1);
  },
  (c, r) {
    for (var i = 0; i < 5; i++) {
      final at = Offset(i * W / 5 + r.nextDouble() * 50, 30 + r.nextDouble() * 100);
      final w = 60 + r.nextDouble() * 60;
      _wrap((dx) => _curlCloud(c, at + Offset(dx, 0), w, '#ffffff', '#a8cce0'));
    }
  },
  (c, r) {
    // The sea, rows of curling waves like an old map, and a far white town on a headland
    c.drawRect(const Rect.fromLTWH(0, _seaTop, W, H - _seaTop), _vgrad(_seaTop, H, ['#7ad0d0', '#2ba8a8', '#14708a']));
    final curl = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var row = 0; row < 7; row++) {
      final y = _seaTop + 6 + row * row * 1.3 + row * 5;
      final size = 2.5 + row * 1.1;
      curl
        ..strokeWidth = 0.6 + row * 0.15
        ..color = hex('#ffffff').withValues(alpha: 0.35 + row * 0.04);
      final step = size * 4;
      final shift = (row * 7.0) % step;
      for (var x = shift - step; x < W; x += step) {
        c.drawArc(Rect.fromCircle(center: Offset(x, y), radius: size), math.pi, math.pi * 0.9, false, curl);
        c.drawArc(Rect.fromCircle(center: Offset(x + size * 0.6, y - size * 0.1), radius: size * 0.45), math.pi * 0.2, math.pi * 1.4, false, curl);
      }
    }
    final x = 140 + r.nextDouble() * 160;
    _wrap((dx) {
      final hx = x + dx;
      c.drawPath(
          Path()
            ..moveTo(hx - 80, _seaTop + 1)
            ..quadraticBezierTo(hx - 40, 172, hx + 4, 172)
            ..quadraticBezierTo(hx + 50, 174, hx + 84, _seaTop + 1)
            ..close(),
          _fill('#d8d0c0'));
      for (var k = 0; k < 8; k++) {
        final bx = hx - 34 + k * 9;
        final by = 168 - (k % 3) * 4.0;
        c.drawRect(Rect.fromLTWH(bx, by, 8, 8), _fill('#fafaf4'));
        c.drawRect(Rect.fromLTWH(bx + 5, by, 3, 8), _fill('#c8d4dc'));
        if (k == 3) {
          c.drawPath(
              Path()
                ..moveTo(bx, by)
                ..quadraticBezierTo(bx + 4, by - 9, bx + 8, by)
                ..close(),
              _fill('#2a6ab0'));
        }
      }
      // A slim lighthouse at the tip of the headland
      _tower(c, hx + 62, 190, 5, 22, _Roof.cone, '#fafaf4', '#d0d8dc', '#c8443a');
      c.drawRect(Rect.fromLTWH(hx + 59.5, 177, 5, 2.4), _fill('#c8443a'));
    });
    _mist(c, _seaTop, 6, '#ffffff', 0.6);
  },
  (c, r) {
    // White cliffs banded with shade, little blue-domed houses on top
    for (var i = 0; i < 2; i++) {
      final x = i * 240.0 + r.nextDouble() * 60;
      _wrap((dx) {
        final cx = x + dx;
        final cliff = Path()
          ..moveTo(cx - 70, 272)
          ..lineTo(cx - 62, 214)
          ..quadraticBezierTo(cx - 20, 198, cx + 30, 202)
          ..lineTo(cx + 56, 226)
          ..lineTo(cx + 70, 272)
          ..close();
        c.drawPath(cliff, _vgrad(198, 272, ['#f8f4ea', '#d8ccb8']));
        c.save();
        c.clipPath(cliff);
        for (var k = 0; k < 6; k++) {
          c.drawPath(
              Path()
                ..moveTo(cx - 70 + k * 26, 272)
                ..lineTo(cx - 50 + k * 26, 205)
                ..lineTo(cx - 42 + k * 26, 205)
                ..lineTo(cx - 58 + k * 26, 272)
                ..close(),
              _fill('#8a7a68', 0.12));
        }
        c.restore();
        for (var k = 0; k < 4; k++) {
          final hx = cx - 42 + k * 17;
          final hy = 192.0 - (k % 2) * 3;
          c.drawRect(Rect.fromLTWH(hx, hy, 13, 11), _fill('#fefcf6'));
          c.drawRect(Rect.fromLTWH(hx + 9, hy, 4, 11), _fill('#d8dce0'));
          c.drawRRect(RRect.fromRectAndCorners(Rect.fromLTWH(hx + 4, hy + 4, 3.5, 7), topLeft: const Radius.circular(1.7), topRight: const Radius.circular(1.7)),
              _fill('#2a5aa8'));
          if (k.isOdd) {
            c.drawPath(
                Path()
                  ..moveTo(hx + 1, hy)
                  ..quadraticBezierTo(hx + 6.5, hy - 10, hx + 12, hy)
                  ..close(),
                _fill('#2a5aa8'));
          }
        }
      });
    }
  },
  (c, r) {
    // Silver-green olive trees on a bank of dry grass, their crowns speckled with leaves
    c.drawPath(_dune((x) => 264 - 3 * math.sin(x / W * math.pi * 6 + 0.8)), _vgrad(258, 270, ['#a89a5a', '#7a6a3a']));
    for (var i = 0; i < 4; i++) {
      final x = i * 120.0 + r.nextDouble() * 50;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        final rr = math.Random(seed);
        c.drawPath(
            Path()
              ..moveTo(x + dx - 4, 270)
              ..quadraticBezierTo(x + dx + 6, 250, x + dx - 2, 230)
              ..lineTo(x + dx + 3, 230)
              ..quadraticBezierTo(x + dx + 12, 250, x + dx + 5, 270)
              ..close(),
            _fill('#4a3a2a'));
        _crown(c, seed, Offset(x + dx, 222), 22, '#3a4a30', '#6a7a4a', '#a8b880');
        for (var k = 0; k < 26; k++) {
          final at = Offset(x + dx + (rr.nextDouble() - 0.5) * 36, 222 + (rr.nextDouble() - 0.6) * 22);
          c.drawOval(Rect.fromCenter(center: at, width: 3.4, height: 1.4), _fill(rr.nextBool() ? '#d8e0b8' : '#2e3a26', 0.8));
        }
      });
    }
  },
];

// ---------- The Lightless Land: a misty moonlit wood before the pale keep of the dead ----------

// A twisted branch that ends in a curl
void _branch(Canvas c, math.Random r, Offset from, double angle, double len, double width, int depth, Paint paint) {
  final bend = (r.nextDouble() - 0.5) * 0.9;
  final to = from + Offset(math.cos(angle), math.sin(angle)) * len;
  final ctrl = from + Offset(math.cos(angle + bend), math.sin(angle + bend)) * len * 0.6;
  paint.strokeWidth = width;
  c.drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(ctrl.dx, ctrl.dy, to.dx, to.dy),
      paint);
  if (depth == 0) {
    // the curl at the tip
    paint.strokeWidth = math.max(0.8, width * 0.7);
    final dir = r.nextBool() ? 1.0 : -1.0;
    c.drawArc(Rect.fromCircle(center: to + Offset(math.cos(angle + dir * 1.57), math.sin(angle + dir * 1.57)) * 3, radius: 3), angle + dir * 1.57 + math.pi,
        dir * 4.5, false, paint);
    return;
  }
  final n = 2 + (r.nextDouble() < 0.3 ? 1 : 0);
  for (var k = 0; k < n; k++) {
    _branch(c, r, to, angle + (r.nextDouble() - 0.5) * 1.6, len * (0.55 + r.nextDouble() * 0.2), width * 0.6, depth - 1, paint);
  }
}

// The pale castle of the dead on its far hill: tower offsets, widths, heights; broken ones lean
const _deadKeepX = 130.0;
const _deadKeep = [(-34.0, 12.0, 30.0, 0.0), (-16.0, 14.0, 52.0, 0.0), (4.0, 18.0, 40.0, 0.0), (24.0, 10.0, 64.0, 0.0), (40.0, 12.0, 26.0, 0.12)];

final List<_Painter> _dark = [
  (c, r) {
    _sky(c, ['#06141c', '#123038', '#2e5a5c', '#8aa49a'], [0, 0.4, 0.78, 1]);
    _starField(c, r, 40, 130, '#d8fff0');
    // No sun here: a pale moon hangs where the sun would be
    _glow(c, const Offset(360, 80), 80, '#c8fff0', 0.35);
    c.drawCircle(const Offset(360, 80), 20, Paint()..shader = Gradient.radial(const Offset(354, 74), 24, [hex('#ffffff'), hex('#c8f0e8')]));
  },
  (c, r) {
    for (var i = 0; i < 4; i++) {
      final at = Offset(i * W / 4 + r.nextDouble() * 50, 40 + r.nextDouble() * 90);
      final w = 70 + r.nextDouble() * 50;
      _wrap((dx) => _curlCloud(c, at + Offset(dx, 0), w, '#1e4a4e', '#4a8a84'));
    }
  },
  (c, r) {
    // Misty far hills and the pale keep of the dead, half its towers broken
    c.drawPath(_dune((x) => 214 - 10 * math.sin(x / W * math.pi * 4 + 0.3)), _fill('#2e5a5a'));
    _wrap((dx) {
      final x = _deadKeepX + dx;
      c.drawPath(
          Path()
            ..moveTo(x - 90, 230)
            ..cubicTo(x - 50, 196, x - 30, 186, x, 186)
            ..cubicTo(x + 30, 186, x + 50, 196, x + 90, 230)
            ..close(),
          _fill('#3e6a68'));
      c.drawRect(Rect.fromLTRB(x - 36, 176, x + 40, 190), _fill('#7a9c98'));
      for (final (ox, w, h, lean) in _deadKeep) {
        c.save();
        c.translate(x + ox, 190);
        c.rotate(lean);
        _tower(c, 0, 0, w, h, _Roof.battlements, '#8aaca6', '#6a8e8a', '#8aaca6', window: h > 45 ? '#c8fff0' : null);
        c.restore();
      }
      // A breach torn through the curtain wall
      c.drawPath(
          Path()
            ..moveTo(x + 12, 176)
            ..lineTo(x + 15, 182)
            ..lineTo(x + 19, 179)
            ..lineTo(x + 22, 176)
            ..close(),
          _fill('#2e5a5a'));
    });
    _mist(c, 214, 30, '#8ac8c0', 0.5);
  },
  (c, r) {
    // A dim wood of slender trunks, and dead trees with curling branches before it
    for (var i = 0; i < 14; i++) {
      final x = r.nextDouble() * W;
      final w = 3 + r.nextDouble() * 4;
      _wrap((dx) => c.drawRect(Rect.fromLTWH(x + dx - w / 2, 120, w, 150), _vgrad(120, 270, ['#163c40', '#0e2a2e'])));
    }
    _mist(c, 230, 40, '#4aa098', 0.45);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = hex('#081e22');
    for (var i = 0; i < 3; i++) {
      final x = i * 160.0 + r.nextDouble() * 80;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        final rr = math.Random(seed);
        final trunk = Path()
          ..moveTo(x + dx - 12, 270)
          ..quadraticBezierTo(x + dx - 2, 220, x + dx - 6, 170)
          ..lineTo(x + dx + 4, 170)
          ..quadraticBezierTo(x + dx + 4, 220, x + dx + 14, 270)
          ..close();
        c.drawPath(trunk, _fill('#081e22'));
        for (var k = 0; k < 4; k++) {
          _branch(c, rr, Offset(x + dx - 1, 172 + k * 8), -math.pi / 2 + (k - 1.5) * 0.7, 26 + rr.nextDouble() * 10, 4, 3, paint);
        }
      });
    }
    _mist(c, 258, 16, '#3a8a80', 0.45);
  },
  (c, r) {
    // Great dark trunks framing the view, tall leaves at their feet, and old stones with skulls
    for (var i = 0; i < 2; i++) {
      final x = i * 240.0 + 30 + r.nextDouble() * 60;
      final w = 14 + r.nextDouble() * 6;
      _wrap((dx) {
        final tx = x + dx;
        c.drawPath(
            Path()
              ..moveTo(tx - w * 1.6, 272)
              ..quadraticBezierTo(tx - w * 0.6, 262, tx - w / 2, 230)
              ..lineTo(tx - w / 2 + 3, -2)
              ..lineTo(tx + w / 2 - 3, -2)
              ..lineTo(tx + w / 2, 230)
              ..quadraticBezierTo(tx + w * 0.6, 262, tx + w * 1.7, 272)
              ..close(),
            _fill('#0e262c'));
        // Bark in long grooves
        for (var k = -1; k <= 1; k++) {
          c.drawLine(Offset(tx + k * w * 0.22, 10), Offset(tx + k * w * 0.26, 250), _fill('#1e4046')..strokeWidth = 0.8);
        }
        c.drawPath(
            Path()
              ..moveTo(tx + w / 2 - 2, 60)
              ..quadraticBezierTo(tx + w * 2.2, 50, tx + w * 3, 18)
              ..lineTo(tx + w * 3, 22)
              ..quadraticBezierTo(tx + w * 2.2, 58, tx + w / 2 - 2, 70)
              ..close(),
            _fill('#0e262c'));
      });
    }
    // Mist swallows the trunks where Ra walks, so they never hide the play
    _mist(c, 200, 60, '#3a8a80', 0.35);
    for (var i = 0; i < 6; i++) {
      final x = r.nextDouble() * W;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        final rr = math.Random(seed);
        for (var k = 0; k < 4; k++) {
          _leaf(c, Offset(x + dx + k * 4, 274), -math.pi / 2 + (k - 1.5) * 0.35 + (rr.nextDouble() - 0.5) * 0.2, 30 + rr.nextDouble() * 18, 6, '#0a2228', vein: '#1e4a4c');
        }
      });
    }
    for (var i = 0; i < 4; i++) {
      final x = i * 120.0 + 60 + r.nextDouble() * 40;
      final h = 14 + r.nextDouble() * 12;
      final lean = (r.nextDouble() - 0.5) * 0.3;
      _wrap((dx) {
        c.save();
        c.translate(x + dx, 270);
        c.rotate(lean);
        final stone = Path()..addRRect(RRect.fromRectAndCorners(Rect.fromLTWH(-7, -h, 14, h + 4), topLeft: const Radius.circular(7), topRight: const Radius.circular(7)));
        _shape(c, stone, Rect.fromLTWH(0, -h, 0, h), ['#5a7a78', '#2a3e40'], rim: '#a8d8d0', rimA: 0.5);
        c.restore();
        final sx = x + dx + 14;
        c.drawCircle(Offset(sx, 266), 3.2, _fill('#c8d8d0'));
        c.drawCircle(Offset(sx - 1.2, 265.5), 0.9, _fill('#0a1a1c'));
        c.drawCircle(Offset(sx + 1.2, 265.5), 0.9, _fill('#0a1a1c'));
      });
    }
  },
];

// ---------- Underground: a cavern of banded stone, glowing crystals and a still pool ----------

// A cluster of faceted crystals standing on [base], each with a lit face and a shaded one
void _crystals(Canvas c, math.Random r, Offset base, double size) {
  _glow(c, base - Offset(0, size * 0.5), size * 2.4, '#2bb3a8', 0.35);
  for (var k = 0; k < 5; k++) {
    final a = -math.pi / 2 + (k - 2) * 0.32 + (r.nextDouble() - 0.5) * 0.15;
    final len = size * (k == 2 ? 1.5 : 0.7 + r.nextDouble() * 0.5);
    final w = size * 0.2;
    final tip = base + _dir(a) * len;
    final side = _dir(a + math.pi / 2) * w;
    final shoulder = base + _dir(a) * len * 0.75;
    c.drawPath(Path()..addPolygon([base + side, shoulder + side, tip, shoulder, base], true), _fill('#a8fff0'));
    c.drawPath(Path()..addPolygon([base, shoulder, tip, shoulder - side, base - side], true), _fill('#1a8a8a'));
  }
}

// Stalactites ending at [tips]: the points water drips from
const _dripTips = [(52.0, 70.0), (138.0, 58.0), (226.0, 76.0), (310.0, 62.0), (402.0, 72.0)];

final List<_Painter> _underground = [
  (c, r) {
    _sky(c, ['#0e0a0e', '#1e1620', '#2a1e24', '#140e12'], [0, 0.4, 0.7, 1]);
    // A shaft of pale light from a crack far above
    c.drawPath(
        Path()
          ..moveTo(200, 0)
          ..lineTo(230, 0)
          ..lineTo(300, 270)
          ..lineTo(220, 270)
          ..close(),
        _vgrad(0, 270, ['#fff0c8', '#fff0c8'])..color = const Color(0x18ffffff));
    _glow(c, const Offset(250, 140), 120, '#ffe8b0', 0.08);
  },
  (c, r) {
    // The far wall in bands of stone, like layers of an old cake
    for (final (base, amp, n, color) in [(150.0, 30.0, 5, '#1c141a'), (185.0, 24.0, 7, '#22181e'), (215.0, 18.0, 9, '#2a1e24')]) {
      c.drawPath(_dune((x) => base - amp * (0.5 + 0.5 * math.sin(x / W * math.pi * 2 * n + base))), _fill(color));
    }
    _mist(c, 210, 30, '#6a4a4a', 0.2);
  },
  (c, r) {
    // A row of rock arches, banded, with a still pool below that mirrors the crystals' glow
    for (var i = 0; i < 3; i++) {
      final x = i * 160.0 + 80;
      _wrap((dx) {
        final ax = x + dx;
        final arch = Path()
          ..moveTo(ax - 80, 0)
          ..lineTo(ax + 80, 0)
          ..lineTo(ax + 80, 240)
          ..lineTo(ax + 62, 240)
          ..cubicTo(ax + 58, 40, ax - 58, 40, ax - 62, 240)
          ..lineTo(ax - 80, 240)
          ..close();
        c.drawPath(arch, _fill('#3a2830'));
        c.save();
        c.clipPath(arch);
        for (var k = 0; k < 8; k++) {
          c.drawPath(_ridge(math.Random(i * 10 + k), 30.0 + k * 28, 6, 8, bottom: 30.0 + k * 28 + 10), _fill(k.isEven ? '#4a3438' : '#2e2028', 0.6));
        }
        c.restore();
      });
    }
    c.drawRect(const Rect.fromLTWH(0, 240, W, 30), _vgrad(240, 270, ['#1a3a40', '#0c1a20']));
    for (var i = 0; i < 30; i++) {
      c.drawRect(Rect.fromLTWH(r.nextDouble() * W, 244 + r.nextDouble() * 22, 4 + r.nextDouble() * 8, 0.6), _fill('#6ad8d0', 0.35));
    }
  },
  (c, r) {
    // Stalactites hanging from the roof, glowing crystals and pale mushrooms on the ledges
    c.drawPath(_ridge(r, 30, -14, 10, bottom: 0), _fill('#2a1c24'));
    for (final (x, tip) in _dripTips) {
      _wrap((dx) {
        final p = Path()
          ..moveTo(x + dx - 11, 20)
          ..quadraticBezierTo(x + dx - 3, tip * 0.7, x + dx, tip)
          ..quadraticBezierTo(x + dx + 3, tip * 0.7, x + dx + 11, 20)
          ..close();
        c.drawPath(p, _vgrad(20, tip, ['#2a1c24', '#6a4c50']));
        for (var y = 30.0; y < tip - 8; y += 9) {
          c.drawLine(Offset(x + dx - 6 * (1 - (y - 20) / (tip - 20)), y), Offset(x + dx + 6 * (1 - (y - 20) / (tip - 20)), y), _fill('#1a1018', 0.5)..strokeWidth = 1);
        }
      });
    }
    for (var i = 0; i < 4; i++) {
      final x = i * 120.0 + 40 + r.nextDouble() * 40;
      final y = 242.0 + r.nextDouble() * 6;
      final seed = r.nextInt(1 << 20);
      _wrap((dx) {
        c.drawOval(Rect.fromCenter(center: Offset(x + dx, y + 3), width: 44, height: 12), _fill('#1e141a'));
        _crystals(c, math.Random(seed), Offset(x + dx, y), 13);
        for (var k = 0; k < 3; k++) {
          final mx = x + dx + 16 + k * 5.0;
          final mh = 4.0 + (k == 1 ? 3 : 0);
          c.drawRect(Rect.fromLTWH(mx - 0.6, y - mh, 1.2, mh + 2), _fill('#e8d8c8'));
          c.drawArc(Rect.fromCenter(center: Offset(mx, y - mh), width: 6, height: 5), math.pi, math.pi, true, _fill('#f0b8c8'));
        }
      });
    }
  },
  (c, r) {
    // Dark rocks hanging into the view and heaped below
    c.drawPath(_ridge(r, 22, -26, 8, sharp: true, bottom: 0), _fill('#100a0c'));
    c.drawPath(_ridge(r, 262, 22, 7), _fill('#100a0c'));
  },
];

final Map<RealmTheme, List<_Painter>> _realms = {
  RealmTheme.vale: _vale,
  RealmTheme.city: _city,
  RealmTheme.desert: _desert,
  RealmTheme.mountain: _mountain,
  RealmTheme.steppe: _steppe,
  RealmTheme.coast: _coast,
  RealmTheme.dark: _dark,
};

// ---------- Moving things ----------

// Big jungle leaves rising from the bottom edge, swaying in a slow breeze
void _valeLeaves(Canvas c, double t) {
  const leaves = [
    // x, lean, length, width, fill, vein
    (24.0, -0.5, 62.0, 28.0, '#2e6a44', '#173a26'),
    (44.0, -0.15, 48.0, 22.0, '#d8c890', '#6a7a40'),
    (210.0, 0.35, 56.0, 25.0, '#3a7a50', '#1a4228'),
    (330.0, -0.3, 44.0, 20.0, '#2e6a44', '#173a26'),
    (452.0, 0.45, 60.0, 27.0, '#d8c890', '#6a7a40'),
  ];
  for (final (k, (x, lean, len, w, fill, vein)) in leaves.indexed) {
    final sway = math.sin(t * 1.1 + k * 1.7) * 0.07 + math.sin(t * 2.3 + k) * 0.02;
    _leaf(c, Offset(x, 274), -math.pi / 2 + lean + sway, len, w, fill, vein: vein, slits: 5);
  }
}

// Butterflies flitting across the clearing, wings beating
void _valeButterflies(Canvas c, double t) {
  const colors = [('#f0a890', '#c86a5a'), ('#f8d870', '#c89a30'), ('#f0a890', '#c86a5a'), ('#ffffff', '#b8c8a8')];
  for (final (k, (wing, edge)) in colors.indexed) {
    final x = (k * 120 + 40 + t * (9 + k * 2) + math.sin(t * 0.8 + k) * 20) % W;
    final y = 170 + math.sin(t * 0.6 + k * 2.1) * 35 + math.sin(t * 5 + k) * 3;
    final beat = 0.25 + 0.75 * math.sin(t * 16 + k * 2).abs();
    c.save();
    c.translate(x, y);
    c.scale(beat, 1);
    for (final s in [-1.0, 1.0]) {
      c.drawOval(Rect.fromCenter(center: Offset(s * 3, -1.5), width: 6, height: 5), _fill(edge));
      c.drawOval(Rect.fromCenter(center: Offset(s * 3, -1.5), width: 4.4, height: 3.6), _fill(wing));
      c.drawOval(Rect.fromCenter(center: Offset(s * 2.2, 2), width: 3.6, height: 3), _fill(wing));
    }
    c.restore();
    c.drawLine(Offset(x, y - 2.5), Offset(x, y + 2.5), _fill('#2a1a14')..strokeWidth = 0.8);
  }
}

// A camel in silhouette facing right, its feet on the origin, legs at [step] of the gait
void _camel(Canvas c, double step, bool rider, Paint ink, Paint leg) {
  for (final (x, ph) in [(-5.0, 0.0), (-3.6, math.pi), (4.0, math.pi), (5.4, 0.0)]) {
    final swing = math.sin(step + ph);
    c.drawLine(Offset(x, -8.5), Offset(x + swing * 1.8, -math.max(0.0, -math.cos(step + ph)) * 1.2), leg);
  }
  c.drawPath(
      Path()
        ..moveTo(-7, -8)
        ..cubicTo(-7.5, -13, -3, -17.5, 0, -14)
        ..cubicTo(2, -12.5, 4.5, -12.5, 6.5, -10.5)
        ..lineTo(6.5, -8)
        ..quadraticBezierTo(0, -6.5, -7, -8)
        ..close(),
      ink);
  // Neck and head reaching forward
  c.drawPath(
      Path()
        ..moveTo(5, -11)
        ..quadraticBezierTo(9.5, -10.5, 10, -16.5)
        ..lineTo(13.5, -16.8)
        ..lineTo(13.6, -15.2)
        ..lineTo(11.6, -14.6)
        ..quadraticBezierTo(10.5, -8.5, 6, -8.4)
        ..close(),
      ink);
  c.drawLine(const Offset(-7, -10), Offset(-8.2, -6 + math.sin(step) * 0.6), leg);
  if (rider) {
    c.drawPath(
        Path()
          ..moveTo(-3.4, -14.5)
          ..lineTo(-1.2, -21)
          ..lineTo(1.2, -14.5)
          ..close(),
        ink);
    c.drawCircle(const Offset(-1.2, -21.8), 1.5, ink);
  }
}

const _camelSize = 1.4;

// A caravan of camels and riders plodding along the crest of the middle dune
void _desertCaravan(Canvas c, double t) {
  final ink = _fill('#3a160e');
  final leg = Paint()
    ..color = ink.color
    ..strokeWidth = 1.3
    ..strokeCap = StrokeCap.round;
  final rope = Paint()
    ..color = ink.color
    ..strokeWidth = 0.5;
  Offset? lastTail;
  for (var k = 0; k < 5; k++) {
    final x = (180 + t * 4 - k * 29) % W;
    final step = t * 3.2 + k * 0.9;
    final y = _duneCrest(x) + 1 + math.sin(step * 2) * 0.3;
    final tilt = math.atan2(_duneCrest(x + 4) - _duneCrest(x - 4), 8);
    c.save();
    c.translate(x, y);
    c.rotate(tilt);
    c.scale(_camelSize, _camelSize);
    _camel(c, step, k != 2, ink, leg);
    c.restore();
    // Each camel is led by a rope from the one ahead, unless they stand at opposite edges of the tile
    final head = Offset(x, y) + Offset(12 * math.cos(tilt), 12 * math.sin(tilt) - 15) * _camelSize;
    if (lastTail != null && (lastTail - head).distance < 28) c.drawLine(head, lastTail, rope);
    lastTail = Offset(x, y) + Offset(-7 * math.cos(tilt), -7 * math.sin(tilt) - 9) * _camelSize;
  }
}

// Long pennants streaming from the citadel's spires
void _cityBanners(Canvas c, double t) {
  final pole = Paint()
    ..color = hex('#3a2e5a')
    ..strokeWidth = 0.8;
  for (var k = 0; k < _citadel.length; k++) {
    if (_citadel[k].$4 == _Roof.battlements) continue;
    final tip = _citadelTip(k);
    final top = tip - const Offset(0, 7);
    c.drawLine(tip, top, pole);
    // The cloth ripples more the further it is from the pole
    const len = 11.0;
    final upper = <Offset>[], lower = <Offset>[];
    for (var i = 0; i <= 8; i++) {
      final f = i / 8;
      final wave = math.sin(t * 4.2 - f * 5 + k * 1.3) * 1.4 * f;
      final half = 1.5 * (1 - f) + 0.2;
      upper.add(top + Offset(f * len, wave - half + 1.5));
      lower.add(top + Offset(f * len, wave + half + 1.5));
    }
    c.drawPath(Path()..addPolygon([...upper, ...lower.reversed], true), _fill(k.isEven ? '#c8343a' : '#f0c060'));
  }
}

// A flock of birds rowing slowly home across the evening sky
void _cityBirds(Canvas c, double t) {
  final ink = Paint()
    ..color = hex('#2a2850')
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.9
    ..strokeCap = StrokeCap.round;
  const flock = [(0.0, 0.0), (-7.0, -4.0), (-7.0, 5.0), (-14.0, -8.0), (-15.0, 9.0), (-22.0, 2.0)];
  final lead = Offset((t * 7) % W, 70 + math.sin(t * 0.25) * 12);
  for (final (k, (fx, fy)) in flock.indexed) {
    final at = lead + Offset(fx, fy + math.sin(t * 1.3 + k) * 1.2);
    final flap = math.sin(t * 7 + k * 0.8) * 2.2;
    c.drawPath(
        Path()
          ..moveTo(at.dx - 3.5, at.dy - flap)
          ..quadraticBezierTo(at.dx - 1.5, at.dy - 1, at.dx, at.dy)
          ..quadraticBezierTo(at.dx + 1.5, at.dy - 1, at.dx + 3.5, at.dy - flap),
        ink);
  }
}

// Snow drifting down, each flake swaying on its own; [n] flakes of [size] falling at [speed]
void _snowfall(Canvas c, double t, int n, double size, double speed, int seed) {
  final r = math.Random(seed);
  final paint = _fill('#ffffff', 0.85);
  for (var i = 0; i < n; i++) {
    final x0 = r.nextDouble() * W;
    final y0 = r.nextDouble() * (H + 20);
    final v = speed * (0.7 + r.nextDouble() * 0.6);
    final ph = r.nextDouble() * math.pi * 2;
    final y = (y0 + t * v) % (H + 20) - 10;
    final x = (x0 + math.sin(t * 0.9 + ph) * 6 + t * v * 0.25) % W;
    c.drawCircle(Offset(x, y), size * (0.7 + r.nextDouble() * 0.5), paint);
  }
}

void _mountainSnowFar(Canvas c, double t) => _snowfall(c, t, 70, 0.8, 14, 71);
void _mountainSnowNear(Canvas c, double t) => _snowfall(c, t, 40, 1.5, 26, 72);

// Smoke rising from each tent's roof in soft puffs that curl away on the wind
void _steppeSmoke(Canvas c, double t) {
  for (var k = 0; k < _tents.length; k++) {
    final top = _tentTop(k);
    for (var i = 0; i < 6; i++) {
      final age = (t * 0.35 + i / 6 + k * 0.37) % 1.0;
      final at = top + Offset(age * 16 + math.sin(age * 5 + t + k) * 2.5, -age * 34);
      c.drawCircle(at, 1.5 + age * 4, _fill('#e8d0c8', 0.45 * (1 - age)));
    }
  }
}

// Tall grass along the bottom edge, bending in waves of wind
void _steppeGrass(Canvas c, double t) {
  final r = math.Random(55);
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;
  for (var i = 0; i < 90; i++) {
    final x = r.nextDouble() * W;
    final h = 14 + r.nextDouble() * 26;
    final lean = (r.nextDouble() - 0.3) * 8;
    final gust = math.sin(t * 1.6 - x / W * math.pi * 6) * 0.5 + 0.5;
    final tip = Offset(x + lean + gust * h * 0.3, 270 - h + gust * 2);
    paint
      ..strokeWidth = 1 + r.nextDouble() * 1.5
      ..color = hex(r.nextBool() ? '#5a3a1c' : '#8a6a30');
    c.drawPath(
        Path()
          ..moveTo(x, 271)
          ..quadraticBezierTo(x, 270 - h * 0.6, tip.dx, tip.dy),
        paint);
  }
}

// Little sailing boats crossing the bay, rocking on the swell
void _coastBoats(Canvas c, double t) {
  const boats = [(0.0, 214.0, 1.0, 3.0), (170.0, 224.0, 1.3, -2.2), (320.0, 208.0, 0.8, 2.0)];
  for (final (k, (x0, y, size, speed)) in boats.indexed) {
    final x = (x0 + t * speed) % W;
    final rock = math.sin(t * 1.4 + k * 2) * 0.08;
    c.save();
    c.translate(x, y + math.sin(t * 1.1 + k) * 0.8);
    c.rotate(rock);
    c.scale(speed < 0 ? -size : size, size);
    c.drawPath(
        Path()
          ..moveTo(-8, -2)
          ..lineTo(8, -2)
          ..quadraticBezierTo(6, 2.5, 0, 2.5)
          ..quadraticBezierTo(-6, 2.5, -8, -2)
          ..close(),
        _fill('#5a3420'));
    c.drawLine(const Offset(0, -2), const Offset(0, -17), _fill('#3a2416')..strokeWidth = 0.8);
    final sail = Path()
      ..moveTo(0.8, -16.5)
      ..quadraticBezierTo(7, -9, 7.5, -3.5)
      ..lineTo(0.8, -3.5)
      ..close();
    c.drawPath(sail, _fill('#fbf6ea'));
    c.save();
    c.clipPath(sail);
    c.drawRect(const Rect.fromLTWH(0, -11, 9, 2.4), _fill('#c8443a'));
    c.restore();
    c.drawPath(
        Path()
          ..moveTo(-0.8, -14)
          ..lineTo(-0.8, -3.5)
          ..lineTo(-5.5, -3.5)
          ..close(),
        _fill('#efe6d2'));
    c.restore();
  }
}

// Gulls gliding over the sea, now and then beating their wings
void _coastGulls(Canvas c, double t) {
  final ink = Paint()
    ..color = hex('#ffffff')
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.1
    ..strokeCap = StrokeCap.round;
  for (var k = 0; k < 4; k++) {
    final x = (k * 130 + t * (10 + k * 3)) % W;
    final y = 120 + k * 18 + math.sin(t * 0.5 + k * 1.7) * 14;
    // Glide most of the time, flap in short bursts
    final flapping = math.sin(t * 0.7 + k * 2.3) > 0.55;
    final lift = flapping ? math.sin(t * 9 + k) * 2.6 : 1.2;
    c.drawPath(
        Path()
          ..moveTo(x - 5, y - lift)
          ..quadraticBezierTo(x - 2.5, y - 2.4, x, y)
          ..quadraticBezierTo(x + 2.5, y - 2.4, x + 5, y - lift),
        ink);
  }
}

// Pale lights of the dead drifting between the trees, waxing and waning
void _darkWisps(Canvas c, double t) {
  for (var k = 0; k < 7; k++) {
    final x = (k * 71 + t * (3 + k % 3) + math.sin(t * 0.4 + k * 1.9) * 18) % W;
    final y = 200 + math.sin(t * 0.55 + k * 2.4) * 26 + math.sin(t * 2.1 + k) * 2;
    final a = 0.35 + 0.3 * math.sin(t * 1.3 + k * 1.1);
    _glow(c, Offset(x, y), 9, '#b8fff0', a);
    c.drawCircle(Offset(x, y), 1.3, _fill('#f0fffa', a + 0.3));
  }
}

// A ghostly white hare that hops a few bounds along the bottom edge, sits a while, then hops on
void _darkHare(Canvas c, double t) {
  const cycle = 7.0; // seconds: four bounds, then a rest
  final n = (t / cycle).floor();
  final u = t - n * cycle;
  final hops = math.min(u / 0.55, 4.0);
  final x = (60 + (n * 4 + hops) * 15) % W;
  final air = hops < 4 ? math.sin((hops % 1) * math.pi) : 0.0;
  final at = Offset(x, 262 - air * 9);
  final stretch = 1 + air * 0.25;
  final glow = 0.55 + 0.15 * math.sin(t * 2);
  _glow(c, at - const Offset(0, 5), 18, '#d8fff4', 0.25);
  final body = _fill('#eefcf8', glow);
  c.save();
  c.translate(at.dx, at.dy);
  c.scale(stretch * 1.4, 1.4 / stretch);
  c.drawOval(Rect.fromCenter(center: const Offset(0, -5), width: 13, height: 9), body);
  c.drawCircle(const Offset(6.5, -9.5), 3.6, body);
  // Long ears, laid back in the air and pricked up at rest
  final ears = air > 0 ? 0.9 : 0.25 + 0.1 * math.sin(t * 3);
  for (final s in [0.0, 1.2]) {
    c.save();
    c.translate(6 + s, -12);
    c.rotate(-math.pi / 2 + ears + s * 0.15);
    c.drawOval(const Rect.fromLTWH(0, -1.3, 9, 2.6), body);
    c.restore();
  }
  c.drawCircle(const Offset(-6.5, -5.5), 2, body);
  c.drawCircle(const Offset(7.6, -10), 0.6, _fill('#0a2a2e'));
  c.restore();
}

// Water gathering at each stalactite's tip, falling into the pool and ringing out across it
void _undergroundDrips(Canvas c, double t) {
  for (final (k, (x, tip)) in _dripTips.indexed) {
    const period = 2.6;
    final u = (t + k * 0.83) % period;
    const swell = 1.4, fall = 0.55; // seconds: the drop grows, then falls
    const pool = 246.0;
    if (u < swell) {
      c.drawCircle(Offset(x, tip + 1 + u / swell * 1.5), 0.6 + u / swell * 0.9, _fill('#a8f0e8', 0.8));
    } else if (u < swell + fall) {
      final f = (u - swell) / fall;
      c.drawOval(Rect.fromCenter(center: Offset(x, tip + 2 + (pool - tip) * f * f), width: 1.6, height: 3), _fill('#a8f0e8', 0.8));
    } else {
      final f = (u - swell - fall) / (period - swell - fall);
      c.drawOval(
          Rect.fromCenter(center: Offset(x, pool), width: 4 + f * 22, height: 1 + f * 5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.8
            ..color = hex('#a8f0e8').withValues(alpha: 0.6 * (1 - f)));
    }
  }
}

// Glowing spores drifting slowly up through the dark
void _undergroundSpores(Canvas c, double t) {
  final r = math.Random(31);
  for (var i = 0; i < 24; i++) {
    final x0 = r.nextDouble() * W;
    final speed = 3 + r.nextDouble() * 5;
    final ph = r.nextDouble() * math.pi * 2;
    final y = H - (r.nextDouble() * H + t * speed) % H;
    final x = x0 + math.sin(t * 0.6 + ph) * 8;
    final a = 0.3 + 0.3 * math.sin(t * 1.7 + ph);
    _glow(c, Offset(x, y), 4, '#8affe8', a);
    c.drawCircle(Offset(x, y), 0.7, _fill('#e8fff8', a + 0.2));
  }
}

const Map<int, BackdropLive> _undergroundLive = {1: _undergroundSpores, 3: _undergroundDrips};

final Map<RealmTheme, Map<int, BackdropLive>> _live = {
  RealmTheme.vale: {3: _valeButterflies, 4: _valeLeaves},
  RealmTheme.city: {1: _cityBirds, 2: _cityBanners},
  RealmTheme.desert: {3: _desertCaravan},
  RealmTheme.mountain: {2: _mountainSnowFar, 4: _mountainSnowNear},
  RealmTheme.steppe: {3: _steppeSmoke, 4: _steppeGrass},
  RealmTheme.coast: {1: _coastGulls, 2: _coastBoats},
  RealmTheme.dark: {3: _darkWisps, 4: _darkHare},
};
