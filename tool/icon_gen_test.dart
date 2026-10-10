// Generates the launcher icons for Android, iOS and Windows.
// Run with:  flutter test tool/icon_gen_test.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void paintIcon(Canvas c, double s, {required bool rounded}) {
  final r = Rect.fromLTWH(0, 0, s, s);
  final bg = Paint()
    ..shader = const LinearGradient(
      colors: [Color(0xFFFF2E7E), Color(0xFF7C4DFF)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ).createShader(r);
  if (rounded) {
    c.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(s * 0.22)), bg);
  } else {
    c.drawRect(r, bg);
  }
  final cx = s / 2, cy = s / 2;

  // Tilted "clip" frame behind the play symbol.
  c.save();
  c.translate(cx, cy);
  c.rotate(-0.21);
  c.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset(-s * 0.03, s * 0.01), width: s * 0.56, height: s * 0.42),
      Radius.circular(s * 0.07),
    ),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.045
      ..color = Colors.white.withValues(alpha: 0.5),
  );
  c.restore();

  // Rounded play triangle.
  final play = Path()
    ..moveTo(cx - s * 0.10, cy - s * 0.15)
    ..lineTo(cx + s * 0.16, cy)
    ..lineTo(cx - s * 0.10, cy + s * 0.15)
    ..close();
  c.drawPath(play, Paint()..color = Colors.white);
  c.drawPath(
    play,
    Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.06
      ..strokeJoin = StrokeJoin.round,
  );

  // Effect sparkle.
  final sc = Offset(cx + s * 0.25, cy - s * 0.25);
  final star = Path();
  for (var i = 0; i < 8; i++) {
    final a = i * math.pi / 4 - math.pi / 2;
    final rad = i.isEven ? s * 0.085 : s * 0.025;
    final pt = sc + Offset(math.cos(a) * rad, math.sin(a) * rad);
    i == 0 ? star.moveTo(pt.dx, pt.dy) : star.lineTo(pt.dx, pt.dy);
  }
  star.close();
  c.drawPath(star, Paint()..color = const Color(0xFFFFEB3B));
}

Future<Uint8List> render(int size, {required bool rounded}) async {
  final rec = ui.PictureRecorder();
  paintIcon(Canvas(rec), size.toDouble(), rounded: rounded);
  final img = await rec.endRecording().toImage(size, size);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// ICO container with PNG-compressed entries (supported since Windows Vista).
Uint8List ico(List<(int, Uint8List)> images) {
  final b = BytesBuilder();
  void u16(int v) => b.add([v & 0xFF, v >> 8]);
  void u32(int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, v >> 24]);
  u16(0);
  u16(1);
  u16(images.length);
  var offset = 6 + 16 * images.length;
  for (final (size, png) in images) {
    b.add([size >= 256 ? 0 : size, size >= 256 ? 0 : size, 0, 0]);
    u16(1);
    u16(32);
    u32(png.length);
    u32(offset);
    offset += png.length;
  }
  for (final (_, png) in images) {
    b.add(png);
  }
  return b.toBytes();
}

void main() {
  testWidgets('generate launcher icons', (tester) async {
    await tester.runAsync(() async {
      const android = {
        'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192, //
      };
      for (final e in android.entries) {
        await File('android/app/src/main/res/mipmap-${e.key}/ic_launcher.png')
            .writeAsBytes(await render(e.value, rounded: true));
      }

      // iOS icons must be square and opaque; the system applies the mask.
      final iosDir = Directory('ios/Runner/Assets.xcassets/AppIcon.appiconset');
      final re = RegExp(r'Icon-App-([\d.]+)x[\d.]+@(\d)x\.png');
      for (final f in iosDir.listSync().whereType<File>()) {
        final m = re.firstMatch(f.uri.pathSegments.last);
        if (m == null) continue;
        final px = (double.parse(m[1]!) * int.parse(m[2]!)).round();
        await f.writeAsBytes(await render(px, rounded: false));
      }

      final sizes = [16, 24, 32, 48, 64, 128, 256];
      final pngs = [for (final s in sizes) (s, await render(s, rounded: true))];
      await File('windows/runner/resources/app_icon.ico').writeAsBytes(ico(pngs));
      await File('assets_icon_preview.png').writeAsBytes(await render(512, rounded: true));
    });
  });
}
