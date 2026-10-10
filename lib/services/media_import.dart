import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../models/project.dart';
import 'ffmpeg.dart';
import 'storage.dart';

class MediaImporter {
  static const imageExts = {
    '.jpg', '.jpeg', '.png', '.webp', '.heic', '.heif', '.bmp', '.gif' //
  };

  /// Mobile pickers hand back temporary copies, so keep our own copy. On
  /// desktop the user's original file is referenced in place.
  static bool get _copyIntoLibrary => Platform.isAndroid || Platform.isIOS;

  static bool isImage(String path) =>
      imageExts.contains(p.extension(path).toLowerCase());

  static Future<MediaClip?> importClip(String path) async {
    try {
      return isImage(path) ? await _importImage(path) : await _importVideo(path);
    } catch (e) {
      debugPrint('Import failed for $path: $e');
      return null;
    }
  }

  static Future<String> _persist(String path) async {
    if (!_copyIntoLibrary) return path;
    final dir = await Storage.mediaDir();
    if (p.isWithin(dir.path, path)) return path;
    final dest =
        p.join(dir.path, '${newId()}${p.extension(path).toLowerCase()}');
    final src = File(path);
    try {
      await src.rename(dest);
    } catch (_) {
      await src.copy(dest);
    }
    return dest;
  }

  /// Decodes with Flutter (which applies EXIF rotation and handles HEIC on
  /// phones), caps the long side at 2160px and stores a PNG so preview and
  /// export see exactly the same pixels.
  static Future<MediaClip?> _importImage(String path) async {
    final bytes = await File(path).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    var image = frame.image;
    final longSide = math.max(image.width, image.height);
    if (longSide > 2160) {
      final s = 2160 / longSide;
      final w = (image.width * s).round(), h = (image.height * s).round();
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..filterQuality = FilterQuality.high,
      );
      final scaled = await rec.endRecording().toImage(w, h);
      image.dispose();
      image = scaled;
    }
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await Storage.mediaDir();
    final out = File(p.join(dir.path, '${newId()}.png'));
    await out.writeAsBytes(png!.buffer.asUint8List(), flush: true);
    final clip = MediaClip(
      path: out.path,
      kind: MediaKind.image,
      sourceDuration: 3600,
      width: image.width,
      height: image.height,
      trimEnd: 3,
    );
    image.dispose();
    if (_copyIntoLibrary && !p.isWithin(dir.path, path)) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
    return clip;
  }

  static Future<MediaClip?> _importVideo(String path) async {
    final stored = await _persist(path);
    final info = await Ffmpeg.probe(stored);
    if (info == null || !info.hasVideo || info.duration <= 0.05) return null;
    final (thumbs, step) = await makeThumbs(stored, info.duration);
    return MediaClip(
      path: stored,
      kind: MediaKind.video,
      sourceDuration: info.duration,
      width: info.width,
      height: info.height,
      hasAudio: info.hasAudio,
      trimEnd: info.duration,
      thumbs: thumbs,
      thumbStep: step,
    );
  }

  /// Keyframe-only decode keeps this fast even for long phone videos.
  static Future<(List<String>, double)> makeThumbs(
      String path, double duration) async {
    final count = (duration / 1.5).ceil().clamp(1, 30);
    final step = duration / count;
    final dir = Directory(p.join((await Storage.thumbsDir()).path, newId()));
    await dir.create(recursive: true);
    await Ffmpeg.run([
      '-y', '-hide_banner', '-loglevel', 'error', //
      '-skip_frame', 'nokey', '-i', path,
      '-vf', 'fps=1/${fmt(step)},scale=-2:160',
      '-frames:v', '$count', '-q:v', '5',
      p.join(dir.path, 't_%03d.jpg'),
    ]);
    var files = _jpgs(dir);
    if (files.isEmpty) {
      await Ffmpeg.run([
        '-y', '-hide_banner', '-loglevel', 'error', //
        '-i', path, '-frames:v', '1', '-vf', 'scale=-2:160', '-q:v', '5',
        p.join(dir.path, 't_001.jpg'),
      ]);
      files = _jpgs(dir);
    }
    final effStep = files.length > 1 ? duration / files.length : duration;
    return (files, effStep);
  }

  static List<String> _jpgs(Directory dir) => dir
      .listSync()
      .whereType<File>()
      .map((f) => f.path)
      .where((f) => f.endsWith('.jpg'))
      .toList()
    ..sort();

  static Future<MusicTrack?> importMusic(String path) async {
    final name = p.basenameWithoutExtension(path);
    final stored = await _persist(path);
    final info = await Ffmpeg.probe(stored);
    if (info == null || !info.hasAudio || info.duration <= 0) return null;
    return MusicTrack(path: stored, name: name, sourceDuration: info.duration);
  }
}
