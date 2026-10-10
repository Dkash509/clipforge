import 'dart:math' as math;
import 'dart:typed_data';

import 'package:clipforge/models/catalog.dart';
import 'package:clipforge/models/project.dart';
import 'package:clipforge/services/beat_detector.dart';
import 'package:clipforge/services/export_graph.dart';
import 'package:flutter_test/flutter_test.dart';

MediaClip video(double len, {String transition = 'none', double td = 0.5}) => MediaClip(
      path: '/v.mp4',
      kind: MediaKind.video,
      sourceDuration: len,
      hasAudio: true,
      trimEnd: len,
      transition: transition,
      transitionDuration: td,
    );

void main() {
  group('timeline math', () {
    test('starts account for transition overlap', () {
      final p = Project(name: 't', clips: [
        video(4, transition: 'fade', td: 1),
        video(3),
        video(2),
      ]);
      expect(p.clipStarts(), [0, 3, 6]);
      expect(p.videoDuration, 8);
    });

    test('transition is clamped to the shorter clip', () {
      final p = Project(name: 't', clips: [video(10, transition: 'fade', td: 2), video(1)]);
      expect(p.transitionAfter(0), closeTo(0.45, 1e-9));
    });

    test('json round trip keeps everything', () {
      final p = Project(name: 'x', ratio: '1:1', clips: [
        video(5)
          ..speed = 2
          ..filter = 'noir'
          ..keyframes = [Keyframe(time: 0), Keyframe(time: 1, zoom: 2, rotation: 10)],
      ], texts: [
        TextLayer(text: 'hi', start: 1, end: 2, animation: 'rise')
      ], music: MusicTrack(path: '/m.mp3', name: 'm', sourceDuration: 60, beats: [0.5, 1]));
      final q = Project.decode(p.encode());
      expect(q.toJson(), p.toJson());
      expect(q.clips.first.duration, 2.5);
    });
  });

  group('keyframes', () {
    test('smoothstep interpolation and holds', () {
      final kfs = [Keyframe(time: 1, zoom: 1), Keyframe(time: 3, zoom: 2)];
      expect(motionAt(kfs, 0).zoom, 1);
      expect(motionAt(kfs, 2).zoom, closeTo(1.5, 1e-9));
      expect(motionAt(kfs, 5).zoom, 2);
    });

    test('ffmpeg expression matches preview maths', () {
      final kfs = [
        Keyframe(time: 0, zoom: 1),
        Keyframe(time: 1.5, zoom: 2.2),
        Keyframe(time: 4, zoom: 1.3),
      ];
      final expr = ExportGraph.kfExpr(kfs, (k) => k.zoom, 'T');
      for (final t in [0.0, 0.4, 1.0, 1.5, 2.2, 3.9, 6.0]) {
        expect(evalExpr(expr, t), closeTo(motionAt(kfs, t).zoom, 2e-3), reason: 't=$t');
      }
    });

    test('beat pulse expression matches preview', () {
      final beats = [0.2, 0.7, 1.3];
      final expr = ExportGraph.pulseExpr(beats, 'T', 8);
      for (final t in [0.0, 0.25, 0.69, 0.8, 2.0]) {
        expect(evalExpr(expr, t), closeTo(beatPulse(t, beats), 1e-3), reason: 't=$t');
      }
    });
  });

  group('colour', () {
    test('identity clip has identity matrix', () {
      expect(isIdentity(clipMatrix(video(1))), isTrue);
    });
    test('filter strength 0 is identity', () {
      final c = video(1)
        ..filter = 'sepia'
        ..filterStrength = 0;
      expect(isIdentity(clipMatrix(c)), isTrue);
    });
  });

  group('export graph', () {
    test('builds a full command', () {
      final p = Project(name: 'demo', clips: [
        video(4, transition: 'slideleft')
          ..effect = 'beatzoom'
          ..filter = 'vivid',
        video(3)..speed = 0.5,
        MediaClip(path: '/p.png', kind: MediaKind.image, sourceDuration: 3600, trimEnd: 2)
          ..keyframes = [Keyframe(time: 0), Keyframe(time: 2, zoom: 1.4, rotation: 5)],
      ], texts: [
        TextLayer(text: 'hello', start: 0.5, end: 3, animation: 'rise'),
      ], music: MusicTrack(path: '/m.mp3', name: 'm', sourceDuration: 30, start: 1, beats: [1, 2]));
      final args = ExportGraph(p, const ExportSettings(shortSide: 720)).build(
        texts: [TextAsset(p.texts.first, '/t.png', 10, 20)],
        output: '/out.mp4',
      );
      final graph = args[args.indexOf('-filter_complex') + 1];
      expect(graph, contains('xfade=transition=slideleft'));
      expect(graph, contains('concat=n=2'));
      expect(graph, contains('zoompan'));
      expect(graph, contains('rotate='));
      expect(graph, contains('atempo=0.500'));
      expect(graph, contains('amix=inputs=2'));
      expect(graph, contains('overlay=x='));
      expect(args, containsAllInOrder(['-c:v', 'libx264']));
      expect(args.last, '/out.mp4');
      // Every label that is consumed must have been produced.
      final produced = RegExp(r'\[([a-z]+\d*)\](?=;|$)').allMatches(graph).map((m) => m[1]);
      for (final l in ['v0', 'v1', 'v2', 'a0', 'a1', 'a2', 'vout', 'aout']) {
        expect(produced, contains(l));
      }
    });

    test('xfade offsets sit on half frames and never exceed nominal', () {
      for (final fps in [24, 30, 60]) {
        for (var o = 0.1; o < 20; o += 0.137) {
          final x = ExportGraph.xfadeOffset(o, fps);
          expect(x, lessThanOrEqualTo(o + 1e-9));
          expect(o - x, lessThan(1 / fps + 1e-9));
          expect((x * fps * 2).round() % 2, 1, reason: 'not a half frame: $x @ $fps');
        }
      }
    });

    test('atempo chains stay within range', () {
      expect(ExportGraph.atempoChain(4), 'atempo=2.0,atempo=2.000');
      expect(ExportGraph.atempoChain(0.25), 'atempo=0.5,atempo=0.500');
      expect(ExportGraph.atempoChain(1), '');
    });
  });

  test('beat detector finds a 120 BPM click track', () {
    const sr = BeatDetector.sampleRate;
    final s = Float32List(sr * 12);
    for (var b = 0.5; b < 12; b += 0.5) {
      final start = (b * sr).round();
      for (var i = 0; i < 400 && start + i < s.length; i++) {
        s[start + i] = math.sin(i * 0.3) * math.exp(-i / 80);
      }
    }
    final beats = analyse(s);
    expect(beats.length, inInclusiveRange(18, 25));
    final gaps = [for (var i = 1; i < beats.length; i++) beats[i] - beats[i - 1]];
    final median = ([...gaps]..sort())[gaps.length ~/ 2];
    expect(median, closeTo(0.5, 0.03));
    for (final b in beats.skip(2)) {
      final off = (b / 0.5 - (b / 0.5).round()).abs() * 0.5;
      expect(off, lessThan(0.06), reason: 'beat at $b');
    }
  });
}

/// Tiny evaluator for the subset of FFmpeg expression syntax we generate:
/// numbers, T, + - * /, parentheses, if/lt/clip/exp/mod.
double evalExpr(String src, double t) => _Parser(src, t).parse();

class _Parser {
  _Parser(this.s, this.t);
  final String s;
  final double t;
  int i = 0;

  double parse() {
    final v = _sum();
    if (i != s.length) throw FormatException('trailing input at $i: ${s.substring(i)}');
    return v;
  }

  double _sum() {
    var v = _prod();
    while (i < s.length && (s[i] == '+' || s[i] == '-')) {
      final op = s[i++];
      final r = _prod();
      v = op == '+' ? v + r : v - r;
    }
    return v;
  }

  double _prod() {
    var v = _unary();
    while (i < s.length && (s[i] == '*' || s[i] == '/')) {
      final op = s[i++];
      final r = _unary();
      v = op == '*' ? v * r : v / r;
    }
    return v;
  }

  double _unary() {
    if (s[i] == '-') {
      i++;
      return -_unary();
    }
    return _atom();
  }

  double _atom() {
    if (s[i] == '(') {
      i++;
      final v = _sum();
      i++; // )
      return v;
    }
    final m = RegExp(r'[0-9.]+|[A-Za-z]+').matchAsPrefix(s, i)!;
    final tok = m[0]!;
    i = m.end;
    if (RegExp(r'^[0-9.]+$').hasMatch(tok)) return double.parse(tok);
    if (tok == 'T') return t;
    i++; // (
    final args = <double>[];
    while (true) {
      args.add(_sum());
      if (s[i++] == ')') break;
    }
    switch (tok) {
      case 'if':
        return args[0] != 0 ? args[1] : args[2];
      case 'lt':
        return args[0] < args[1] ? 1 : 0;
      case 'clip':
        return args[0].clamp(args[1], args[2]);
      case 'exp':
        return math.exp(args[0]);
      case 'mod':
        return args[0] % args[1];
    }
    throw FormatException('unknown function $tok');
  }
}
