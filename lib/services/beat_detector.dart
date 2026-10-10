import 'dart:io';
import 'dart:math' as math;


import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import 'ffmpeg.dart';
import 'storage.dart';

/// Finds musical beats in an audio file.
///
/// The song is decoded to 11 kHz mono PCM with FFmpeg, turned into an onset
/// envelope (rises in short-time energy), the tempo is estimated by
/// autocorrelation, and beats are placed with Ellis-style dynamic
/// programming so they follow the music even if the tempo drifts.
class BeatDetector {
  static const sampleRate = 11025;

  static Future<List<double>> detect(String path) async {
    final tmp = await Storage.tempDir();
    final out = p.join(tmp.path, 'beats_${newId()}.pcm');
    final r = await Ffmpeg.run([
      '-y', '-hide_banner', '-loglevel', 'error', //
      '-i', path, '-vn', '-ac', '1', '-ar', '$sampleRate',
      '-f', 's16le', '-acodec', 'pcm_s16le', out,
    ]);
    final file = File(out);
    if (!r.ok || !await file.exists()) {
      throw Exception('Could not decode the audio for beat detection.');
    }
    final bytes = await file.readAsBytes();
    await file.delete();
    final data = ByteData.sublistView(bytes);
    final samples = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = data.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return compute(analyse, samples);
  }
}

/// Pure function so it can run in a background isolate and be unit tested.
List<double> analyse(Float32List s) {
  const sr = BeatDetector.sampleRate;
  const hop = 256, win = 512;
  const frameDur = hop / sr;
  final n = (s.length - win) ~/ hop;
  if (n < 20) return [];

  // 1. Log energy envelope and its positive first difference (onset strength).
  final env = Float64List(n);
  for (var i = 0; i < n; i++) {
    var sum = 0.0;
    final o = i * hop;
    for (var j = 0; j < win; j++) {
      final v = s[o + j];
      sum += v * v;
    }
    env[i] = math.log(1 + 1000 * sum / win);
  }
  final onset = Float64List(n);
  for (var i = 1; i < n; i++) {
    onset[i] = math.max(0, env[i] - env[i - 1]);
  }
  // Remove the local mean so sustained loud passages do not dominate.
  final smooth = Float64List(n);
  const w = 8;
  for (var i = 0; i < n; i++) {
    var sum = 0.0, cnt = 0;
    for (var j = math.max(0, i - w); j < math.min(n, i + w + 1); j++) {
      sum += onset[j];
      cnt++;
    }
    smooth[i] = math.max(0, onset[i] - sum / cnt);
  }
  var mean = 0.0;
  for (final v in smooth) {
    mean += v;
  }
  mean /= n;
  var sd = 0.0;
  for (final v in smooth) {
    sd += (v - mean) * (v - mean);
  }
  sd = math.sqrt(sd / n);
  if (sd < 1e-9) return [];
  for (var i = 0; i < n; i++) {
    smooth[i] /= sd;
  }

  // 2. Tempo: autocorrelation weighted towards ~120 BPM.
  final minLag = (60 / 190 / frameDur).floor();
  final maxLag = (60 / 60 / frameDur).ceil();
  var bestLag = minLag;
  var bestScore = -1.0;
  for (var lag = minLag; lag <= maxLag; lag++) {
    var ac = 0.0;
    for (var i = 0; i + lag < n; i++) {
      ac += smooth[i] * smooth[i + lag];
    }
    final bpm = 60 / (lag * frameDur);
    final logRatio = math.log(bpm / 120) / math.ln2;
    final weight = math.exp(-0.5 * math.pow(logRatio / 0.9, 2));
    final score = ac * weight;
    if (score > bestScore) {
      bestScore = score;
      bestLag = lag;
    }
  }
  final period = bestLag.toDouble();

  // 3. Dynamic programming beat tracking.
  const tightness = 6.0;
  final score = Float64List(n);
  final back = Int32List(n)..fillRange(0, n, -1);
  for (var i = 0; i < n; i++) {
    var best = 0.0;
    var bestJ = -1;
    final lo = i - (2 * period).round();
    final hi = i - (period / 2).round();
    for (var j = math.max(0, lo); j <= hi; j++) {
      final d = math.log((i - j) / period);
      final v = score[j] - tightness * d * d;
      if (bestJ < 0 || v > best) {
        best = v;
        bestJ = j;
      }
    }
    score[i] = smooth[i] + (bestJ >= 0 ? math.max(0, best) : 0);
    back[i] = bestJ >= 0 && best > 0 ? bestJ : -1;
  }
  // Start from the best-scoring frame in the final beat period.
  var end = n - 1;
  var endScore = -1.0;
  for (var i = math.max(0, n - period.round()); i < n; i++) {
    if (score[i] > endScore) {
      endScore = score[i];
      end = i;
    }
  }
  final frames = <int>[];
  for (var i = end; i >= 0; i = back[i]) {
    frames.add(i);
    if (back[i] < 0) break;
  }
  final beats = frames.reversed
      .map((f) => (f * hop + win - hop / 2) / sr)
      .toList();

  // Extend the grid backwards to the song start if tracking began late.
  final step = period * frameDur;
  if (beats.isNotEmpty) {
    var t = beats.first - step;
    final pre = <double>[];
    while (t > 0.05) {
      pre.add(t);
      t -= step;
    }
    beats.insertAll(0, pre.reversed);
  }
  return beats;
}
