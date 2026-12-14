// An illuminated border, like the frame round a page of an old storybook: a lapis band split
// into small tiles, each holding a gold emblem (moon, star, flame, leaf, sword, cup), with a
// rosette in every corner. It is painted round a rectangle [band] pixels inside its own size.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config.dart';

class StorybookFrame extends CustomPainter {
  const StorybookFrame({this.band = 22});
  final double band;

  static const _lapis = Color(0xff16224f);
  static const _tile = Color(0xff23336e);
  static const _gold = Color(Palette.gold);
  static const _cream = Color(0xfff2e2b8);
  static const _rust = Color(0xffb8582e);

  @override
  void paint(Canvas c, Size size) {
    final outer = Offset.zero & size;
    final inner = outer.deflate(band);
    final line =
        Paint()
          ..style = PaintingStyle.stroke
          ..color = _gold;
    // Only the band is painted: the page inside shows through
    c.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRRect(RRect.fromRectAndRadius(outer, const Radius.circular(8)))
          ..addRect(inner),
        Paint()..color = _lapis);

    // The tiles along each side, between the corner squares
    void side(Offset from, Offset to, bool across, int salt) {
      final len = (to - from).distance;
      final n = math.max(1, (len / (band * 2.6)).round());
      final step = (to - from) / n.toDouble();
      for (var k = 0; k < n; k++) {
        final a = from + step * k.toDouble();
        final b = a + step;
        final cell = across ? Rect.fromPoints(a, b + Offset(0, band)) : Rect.fromPoints(a, b + Offset(band, 0));
        final r = cell.deflate(2);
        c.drawRect(r, Paint()..color = _tile);
        c.drawRect(r, line..strokeWidth = 0.8);
        _emblem(c, r.center, band * 0.36, (k + salt) % 6, !across);
      }
    }

    side(Offset(band, 0), Offset(size.width - band, 0), true, 0);
    side(Offset(band, size.height - band), Offset(size.width - band, size.height - band), true, 3);
    side(Offset(0, band), Offset(0, size.height - band), false, 4);
    side(Offset(size.width - band, band), Offset(size.width - band, size.height - band), false, 1);

    for (final o in [
      Offset.zero,
      Offset(size.width - band, 0),
      Offset(0, size.height - band),
      Offset(size.width - band, size.height - band),
    ]) {
      final r = (o & Size(band, band)).deflate(1.5);
      c.drawRect(r, Paint()..color = _rust);
      c.drawRect(r, line..strokeWidth = 1);
      _rosette(c, r.center, band * 0.36);
    }

    c.drawRRect(RRect.fromRectAndRadius(outer.deflate(1), const Radius.circular(7)), line..strokeWidth = 2);
    c.drawRect(inner.inflate(1), line..strokeWidth = 1.5);
  }

  // A gold flower of eight petals round a cream heart
  void _rosette(Canvas c, Offset o, double r) {
    for (var k = 0; k < 8; k++) {
      final a = k * math.pi / 4;
      c.drawCircle(o + Offset(math.cos(a), math.sin(a)) * r * 0.55, r * 0.32, Paint()..color = _gold);
    }
    c.drawCircle(o, r * 0.34, Paint()..color = _cream);
  }

  // One of six small emblems; on the upright sides the long ones stand upright
  void _emblem(Canvas c, Offset o, double r, int kind, bool upright) {
    final gold = Paint()..color = _gold;
    final cream = Paint()..color = _cream;
    switch (kind) {
      case 0: // a crescent moon
        c.saveLayer(Rect.fromCircle(center: o, radius: r * 1.2), Paint());
        c.drawCircle(o, r * 0.8, gold);
        c.drawCircle(o + Offset(r * 0.4, -r * 0.25), r * 0.7, Paint()..blendMode = BlendMode.clear);
        c.restore();
      case 1: // a four-pointed star
        final n = r * 0.22;
        c.drawPath(
          Path()
            ..moveTo(o.dx, o.dy - r)
            ..lineTo(o.dx + n, o.dy - n)
            ..lineTo(o.dx + r, o.dy)
            ..lineTo(o.dx + n, o.dy + n)
            ..lineTo(o.dx, o.dy + r)
            ..lineTo(o.dx - n, o.dy + n)
            ..lineTo(o.dx - r, o.dy)
            ..lineTo(o.dx - n, o.dy - n)
            ..close(),
          cream,
        );
      case 2: // a hearth flame
        c.drawPath(
          Path()
            ..moveTo(o.dx, o.dy - r)
            ..quadraticBezierTo(o.dx + r * 0.9, o.dy, o.dx + r * 0.45, o.dy + r * 0.8)
            ..lineTo(o.dx - r * 0.45, o.dy + r * 0.8)
            ..quadraticBezierTo(o.dx - r * 0.9, o.dy, o.dx, o.dy - r)
            ..close(),
          Paint()..color = _rust,
        );
        c.drawPath(
          Path()
            ..moveTo(o.dx, o.dy - r * 0.2)
            ..quadraticBezierTo(o.dx + r * 0.4, o.dy + r * 0.3, o.dx, o.dy + r * 0.8)
            ..quadraticBezierTo(o.dx - r * 0.4, o.dy + r * 0.3, o.dx, o.dy - r * 0.2)
            ..close(),
          gold,
        );
      case 3: // a leaf with its midrib
        c.save();
        c.translate(o.dx, o.dy);
        c.rotate(upright ? -math.pi / 2 : -0.5);
        c.drawPath(
          Path()
            ..moveTo(-r, 0)
            ..quadraticBezierTo(0, -r * 0.7, r, 0)
            ..quadraticBezierTo(0, r * 0.7, -r, 0)
            ..close(),
          gold,
        );
        c.drawLine(
          Offset(-r, 0),
          Offset(r * 0.8, 0),
          Paint()
            ..color = _tile
            ..strokeWidth = 0.8,
        );
        c.restore();
      case 4: // a sword, point down
        c.save();
        c.translate(o.dx, o.dy);
        if (!upright) c.rotate(-math.pi / 2);
        c.drawPath(
          Path()
            ..moveTo(-r * 0.12, -r * 0.45)
            ..lineTo(r * 0.12, -r * 0.45)
            ..lineTo(r * 0.12, r * 0.8)
            ..lineTo(0, r)
            ..lineTo(-r * 0.12, r * 0.8)
            ..close(),
          cream,
        );
        c.drawRect(Rect.fromCenter(center: Offset(0, -r * 0.45), width: r * 0.9, height: r * 0.16), gold);
        c.drawRect(Rect.fromLTRB(-r * 0.09, -r, r * 0.09, -r * 0.5), gold);
        c.restore();
      default: // a cup on a stem
        c.drawPath(
          Path()
            ..moveTo(o.dx - r * 0.6, o.dy - r * 0.7)
            ..lineTo(o.dx + r * 0.6, o.dy - r * 0.7)
            ..quadraticBezierTo(o.dx + r * 0.6, o.dy + r * 0.1, o.dx, o.dy + r * 0.15)
            ..quadraticBezierTo(o.dx - r * 0.6, o.dy + r * 0.1, o.dx - r * 0.6, o.dy - r * 0.7)
            ..close(),
          gold,
        );
        c.drawRect(Rect.fromLTRB(o.dx - r * 0.08, o.dy + r * 0.1, o.dx + r * 0.08, o.dy + r * 0.75), gold);
        c.drawRect(Rect.fromCenter(center: Offset(o.dx, o.dy + r * 0.8), width: r * 0.8, height: r * 0.16), gold);
    }
  }

  @override
  bool shouldRepaint(StorybookFrame old) => old.band != band;
}
