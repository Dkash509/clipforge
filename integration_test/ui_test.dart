import 'package:clipforge/editor/timeline.dart';
import 'package:clipforge/main.dart';
import 'package:clipforge/models/project.dart';
import 'package:clipforge/services/beat_detector.dart';
import 'package:clipforge/services/ffmpeg.dart';
import 'package:clipforge/services/media_import.dart';
import 'package:clipforge/services/storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;

/// Drives the real UI on a device. Prints `SHOT:name` markers so a host
/// script can capture screenshots with `adb exec-out screencap`.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> wait(WidgetTester t, int ms) async {
    final end = DateTime.now().add(Duration(milliseconds: ms));
    while (DateTime.now().isBefore(end)) {
      await t.pump(const Duration(milliseconds: 40));
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  Future<void> shot(WidgetTester t, String name) async {
    await wait(t, 700);
    // ignore: avoid_print
    print('SHOT:$name');
    await wait(t, 2500);
  }

  Future<void> tapText(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text).last);
    await wait(t, 300);
    await t.tap(find.text(text).last);
    await wait(t, 600);
  }

  /// Taps a button in the horizontally scrolling bottom toolbar.
  Future<void> tool(WidgetTester t, String label) async {
    final bar = find
        .descendant(of: find.byType(ListView).first, matching: find.byType(Scrollable))
        .first;
    await t.drag(bar, const Offset(3000, 0));
    await wait(t, 300);
    await t.scrollUntilVisible(find.text(label), 150, scrollable: bar);
    await t.ensureVisible(find.text(label).last);
    await wait(t, 300);
    await t.tap(find.text(label).last);
    await wait(t, 600);
  }

  Future<void> closePanel(WidgetTester t) async {
    await t.ensureVisible(find.byIcon(Icons.check_circle).last);
    await wait(t, 300);
    await t.tap(find.byIcon(Icons.check_circle).last);
    await wait(t, 600);
  }

  Future<String> gen(String name, List<String> args) async {
    final out = p.join((await Storage.tempDir()).path, name);
    final r = await Ffmpeg.run(['-y', '-hide_banner', ...args, out]);
    expect(r.ok, isTrue, reason: r.log);
    return out;
  }

  testWidgets('editor tour', (tester) async {
    final pr = Project(name: 'Summer edit');
    await tester.runAsync(() async {
      final a = await gen('ui_a.mp4', [
        '-f', 'lavfi', '-i', 'testsrc2=size=720x1280:rate=30:duration=5', //
        '-f', 'lavfi', '-i', 'sine=frequency=330:duration=5',
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-c:a', 'aac', '-shortest',
      ]);
      final b = await gen('ui_b.mp4', [
        '-f', 'lavfi', '-i', 'smptehdbars=size=1280x720:rate=30:duration=4', //
        '-c:v', 'libx264', '-pix_fmt', 'yuv420p',
      ]);
      final c = await gen('ui_c.png', [
        '-f', 'lavfi', '-i', 'mandelbrot=size=1024x768', '-frames:v', '1', //
      ]);
      final song = await gen('ui_song.m4a', [
        '-f', 'lavfi', //
        '-i', "aevalsrc='sin(2*PI*80*t)*exp(-mod(t,0.48)*20)':s=44100:d=30",
        '-c:a', 'aac',
      ]);
      for (final f in [a, b, c]) {
        pr.clips.add((await MediaImporter.importClip(f))!);
      }
      pr.clips[0]
        ..transition = 'fadewhite'
        ..filter = 'vivid';
      pr.clips[1]
        ..effect = 'rgbsplit'
        ..transition = 'circleopen';
      pr.clips[2].keyframes = [Keyframe(time: 0), Keyframe(time: 3, zoom: 1.5, x: 0.4)];
      pr.texts.add(TextLayer(text: 'SUMMER ☀️', start: 0, end: 4, y: 0.2, style: 'neon',
          accent: 0xFFFF4081, size: 0.08));
      final m = (await MediaImporter.importMusic(song))!..name = 'Beat demo';
      m.beats = await BeatDetector.detect(m.path);
      pr.music = m;
      await Storage.save(pr);
    });

    await tester.pumpWidget(const ClipForgeApp());
    await wait(tester, 1500);
    await shot(tester, '01_home');

    await tester.tap(find.text('Summer edit').first);
    await wait(tester, 2500);
    await shot(tester, '02_editor');

    // Select the first clip on the timeline (playhead is at its start).
    final tl = tester.getRect(find.byType(TimelineView));
    await tester.tapAt(Offset(tl.center.dx + 40, tl.top + 22 + 8 + 27));
    await wait(tester, 600);
    await shot(tester, '03_clip_selected');

    await tool(tester, 'Effects');
    await shot(tester, '04_effects');
    await closePanel(tester);

    await tool(tester, 'Filters');
    await shot(tester, '05_filters');
    await closePanel(tester);

    await tool(tester, 'Motion');
    await shot(tester, '06_motion');
    await closePanel(tester);

    // Scrub ~1.5 s into the first clip, then cut it there.
    await tester.drag(find.byType(TimelineView), const Offset(-90, 0));
    await wait(tester, 800);
    await tool(tester, 'Split');
    await shot(tester, '07_split');
    await tool(tester, 'Back');

    await tool(tester, 'Music');
    await shot(tester, '08_music');
    await tapText(tester, 'Sync clips to beats');
    await closePanel(tester);
    await wait(tester, 1500);

    await tool(tester, 'Text');
    await tester.enterText(find.byType(TextField), 'Best day ever');
    await wait(tester, 400);
    await tapText(tester, 'Box');
    await shot(tester, '09_text');
    await closePanel(tester);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await wait(tester, 1800);
    await shot(tester, '10_playing');
    if (find.byIcon(Icons.pause_rounded).evaluate().isNotEmpty) {
      await tester.tap(find.byIcon(Icons.pause_rounded));
    }
    await wait(tester, 500);

    await tapText(tester, 'Export');
    await wait(tester, 1000);
    await shot(tester, '11_export_settings');
    await tapText(tester, '720p');
    await tapText(tester, 'Export video');
    final deadline = DateTime.now().add(const Duration(minutes: 4));
    while (find.text('Save to gallery').evaluate().isEmpty &&
        find.text('Export failed').evaluate().isEmpty &&
        DateTime.now().isBefore(deadline)) {
      await wait(tester, 1000);
    }
    expect(find.text('Export failed'), findsNothing);
    expect(find.text('Save to gallery'), findsOneWidget);
    await shot(tester, '12_export_done');
  });
}
