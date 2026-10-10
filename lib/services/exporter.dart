import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import '../render/text_render.dart';
import 'export_graph.dart';
import 'ffmpeg.dart';
import 'storage.dart';

class ExportResult {
  final String? path;
  final bool cancelled;
  final String log;
  const ExportResult({this.path, this.cancelled = false, this.log = ''});
  bool get ok => path != null;
}

class Exporter {
  static List<String> _encoders() {
    if (Platform.isAndroid) return ['libx264', 'h264_mediacodec', 'mpeg4'];
    if (Platform.isIOS || Platform.isMacOS) {
      return ['libx264', 'h264_videotoolbox', 'mpeg4'];
    }
    return ['libx264', 'mpeg4'];
  }

  static Future<ExportResult> export(
    Project project,
    ExportSettings settings, {
    required void Function(double progress) onProgress,
  }) async {
    final graph = ExportGraph(project, settings);
    final tmp = Directory(p.join((await Storage.tempDir()).path, 'export_${newId()}'));
    await tmp.create(recursive: true);
    try {
      final texts = <TextAsset>[];
      final size = Size(graph.w.toDouble(), graph.h.toDouble());
      for (var i = 0; i < project.texts.length; i++) {
        final l = project.texts[i];
        if (l.text.trim().isEmpty) continue;
        final (png, rect) = await TextRender.renderPng(l, size);
        final file = File(p.join(tmp.path, 'text_$i.png'));
        await file.writeAsBytes(png, flush: true);
        texts.add(TextAsset(l, file.path, rect.left, rect.top));
      }

      final safeName = project.name.replaceAll(RegExp(r'[^\w\- ]'), '').trim();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final out = p.join((await Storage.exportsDir()).path,
          '${safeName.isEmpty ? 'video' : safeName}_$stamp.mp4');

      final totalMs = graph.total * 1000;
      var log = '';
      for (final enc in _encoders()) {
        final args = graph.build(texts: texts, output: out, encoder: enc);
        final r = await Ffmpeg.run(args,
            onProgress: (ms) => onProgress((ms / totalMs).clamp(0.0, 1.0)));
        if (r.ok && await File(out).exists()) {
          onProgress(1);
          return ExportResult(path: out, log: r.log);
        }
        if (r.cancelled) return ExportResult(cancelled: true, log: r.log);
        log = '${r.log}\n\nCommand:\nffmpeg ${args.map(_quote).join(' ')}';
        // Only fall through to the next encoder when this one is missing.
        final missing = r.log.contains('Unknown encoder') ||
            r.log.contains('Encoder not found') ||
            r.log.contains('Error while opening encoder') ||
            r.log.contains('Could not open encoder');
        if (!missing) break;
      }
      return ExportResult(log: log);
    } finally {
      try {
        await tmp.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<void> cancel() => Ffmpeg.cancel();

  static String _quote(String a) =>
      a.contains(RegExp(r"[\s;'\[\]]")) ? '"$a"' : a;
}
