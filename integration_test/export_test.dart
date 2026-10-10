import 'dart:io';

import 'package:clipforge/models/catalog.dart';
import 'package:clipforge/models/project.dart';
import 'package:clipforge/services/beat_detector.dart';
import 'package:clipforge/services/export_graph.dart';
import 'package:clipforge/services/exporter.dart';
import 'package:clipforge/services/ffmpeg.dart';
import 'package:clipforge/services/media_import.dart';
import 'package:clipforge/services/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

/// Runs the real FFmpegKit on a device/emulator: generates media, imports
/// it, detects beats, and exports projects using every feature.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late String land, portrait, photo, song;

  // Importing moves the file into the library on mobile (pickers hand us
  // temporary copies), so each import gets its own copy.
  var copies = 0;
  Future<String> copy(String path) async {
    final dest = p.join(p.dirname(path), 'copy_${copies++}${p.extension(path)}');
    await File(path).copy(dest);
    return dest;
  }
  Future<MediaClip> clip(String path) async =>
      (await MediaImporter.importClip(await copy(path)))!;

  Future<String> gen(String name, List<String> args) async {
    final dir = await Storage.tempDir();
    final out = p.join(dir.path, name);
    final r = await Ffmpeg.run(['-y', '-hide_banner', ...args, out]);
    expect(r.ok, isTrue, reason: r.log);
    return out;
  }

  Future<void> expectExport(Project pr, ExportSettings s, String label) async {
    final r = await Exporter.export(pr, s, onProgress: (_) {});
    if (!r.ok) {
      // ignore: avoid_print
      print('EXPORT FAILED [$label]\n${r.log}');
    }
    expect(r.ok, isTrue, reason: '[$label] export failed');
    final info = await Ffmpeg.probe(r.path!);
    expect(info, isNotNull);
    expect(info!.hasVideo, isTrue, reason: label);
    expect(info.hasAudio, isTrue, reason: label);
    final (w, h) = outputSize(pr.ratio, s.shortSide);
    expect(info.width, w, reason: label);
    expect(info.height, h, reason: label);
    expect(info.duration, closeTo(pr.duration, 0.25), reason: label);
    // ignore: avoid_print
    print('OK [$label] ${info.duration.toStringAsFixed(2)}s ${info.width}x${info.height}');
    await File(r.path!).delete();
  }

  setUpAll(() async {
    land = await gen('land.mp4', [
      '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=30:duration=4', //
      '-f', 'lavfi', '-i', 'sine=frequency=440:duration=4',
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest',
    ]);
    portrait = await gen('portrait.mp4', [
      '-f', 'lavfi', '-i', 'testsrc=size=360x640:rate=25:duration=3', //
      '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
    ]);
    photo = await gen('photo.png', [
      '-f', 'lavfi', '-i', 'mandelbrot=size=800x600', '-frames:v', '1', //
    ]);
    // 120 BPM "kick" pattern: a short tone burst every 0.5 s.
    song = await gen('song.m4a', [
      '-f', 'lavfi', //
      '-i', "aevalsrc='sin(2*PI*90*t)*exp(-mod(t,0.5)*25)':s=44100:d=20",
      '-c:a', 'aac',
    ]);
  });

  testWidgets('import video, photo and music', (tester) async {
    await tester.runAsync(() async {
      final v = await MediaImporter.importClip(await copy(land));
      expect(v, isNotNull);
      expect(v!.kind, MediaKind.video);
      expect(v.sourceDuration, closeTo(4, 0.1));
      expect(v.hasAudio, isTrue);
      expect(v.thumbs, isNotEmpty);
      expect(File(v.thumbs.first).existsSync(), isTrue);

      final pv = await MediaImporter.importClip(await copy(portrait));
      expect(pv!.hasAudio, isFalse);
      expect(pv.width, 360);

      final im = await MediaImporter.importClip(await copy(photo));
      expect(im!.kind, MediaKind.image);
      expect(File(im.path).existsSync(), isTrue);

      final m = await MediaImporter.importMusic(await copy(song));
      expect(m, isNotNull);
      expect(m!.sourceDuration, closeTo(20, 0.2));
    });
  });

  testWidgets('beat detection on a 120 BPM track', (tester) async {
    await tester.runAsync(() async {
      final beats = await BeatDetector.detect(song);
      expect(beats.length, inInclusiveRange(34, 44));
      final gaps = [for (var i = 1; i < beats.length; i++) beats[i] - beats[i - 1]]..sort();
      expect(gaps[gaps.length ~/ 2], closeTo(0.5, 0.03));
    });
  });

  testWidgets('full-feature export', (tester) async {
    await tester.runAsync(() async {
      final v1 = await clip(land);
      final v2 = await clip(portrait);
      final im = await clip(photo);
      final music = (await MediaImporter.importMusic(await copy(song)))!
        ..start = 0.5
        ..beats = await BeatDetector.detect(await copy(song));
      final pr = Project(name: 'Full test', ratio: '9:16', background: 'blur', clips: [
        v1
          ..transition = 'slideleft'
          ..filter = 'cinema'
          ..effect = 'beatzoom'
          ..brightness = 0.2
          ..saturation = 0.5,
        v2
          ..transition = 'circleopen'
          ..speed = 1.5
          ..effect = 'shake'
          ..keyframes = [Keyframe(time: 0), Keyframe(time: 1.5, zoom: 1.6, x: 0.5, rotation: 8)],
        im
          ..trimEnd = 2.5
          ..transition = 'none'
          ..effect = 'flash'
          ..filter = 'invert'
          ..filterStrength = 0.5,
        v1.copy()
          ..speed = 0.5
          ..trimStart = 1
          ..trimEnd = 2.5
          ..transition = 'none'
          ..effect = 'glitch'
          ..volume = 1.5,
      ], texts: [
        for (final (i, a) in textAnimations.indexed)
          TextLayer(
            text: 'Text $a 🔥',
            start: i * 1.2,
            end: i * 1.2 + 2,
            y: 0.15 + i * 0.15,
            animation: a,
            style: textStyles[i % textStyles.length],
            rotation: i * 5.0,
          ),
        // Runs past the last clip: the final frame must be held.
        TextLayer(text: 'The end', start: 8, end: 13),
      ], music: music);
      await expectExport(pr, const ExportSettings(shortSide: 540, fps: 30), 'full');
    });
  });

  testWidgets('every effect and transition renders', (tester) async {
    await tester.runAsync(() async {
      final base = await clip(land);
      const s = ExportSettings(shortSide: 240, fps: 24);
      for (final fx in effects) {
        final pr = Project(name: 'fx', ratio: '1:1', background: 'black', clips: [
          base.copy()
            ..effect = fx.id
            ..trimEnd = 1.5,
        ]);
        await expectExport(pr, s, 'effect ${fx.id}');
      }
      for (final t in transitions.where((t) => t.id != 'none')) {
        final pr = Project(name: 'tr', ratio: '16:9', background: '#FF4081', clips: [
          base.copy()
            ..trimEnd = 1.2
            ..transition = t.id
            ..transitionDuration = 0.4,
          base.copy()
            ..trimStart = 2
            ..trimEnd = 3.2,
        ]);
        await expectExport(pr, s, 'transition ${t.id}');
      }
      for (final f in filters) {
        final pr = Project(name: 'f', clips: [
          base.copy()
            ..filter = f.id
            ..contrast = 1
            ..saturation = 1
            ..trimEnd = 0.5,
        ]);
        await expectExport(pr, s, 'filter ${f.id}');
      }
    });
  });
}
