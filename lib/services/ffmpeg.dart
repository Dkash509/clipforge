import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';

class FfmpegResult {
  final bool ok;
  final bool cancelled;
  final String log;
  const FfmpegResult(this.ok, this.cancelled, this.log);
}

class MediaInfo {
  final double duration;
  final int width;
  final int height;
  final bool hasVideo;
  final bool hasAudio;
  const MediaInfo(
      this.duration, this.width, this.height, this.hasVideo, this.hasAudio);
}

/// Thin wrapper over FFmpegKit (works on Android, iOS, macOS and Windows).
class Ffmpeg {
  static int? _activeSession;

  static Future<FfmpegResult> run(
    List<String> args, {
    void Function(int timeMs)? onProgress,
  }) async {
    final done = Completer<FfmpegResult>();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      args,
      (s) async {
        final rc = await s.getReturnCode();
        final log = await s.getAllLogsAsString() ?? '';
        if (!done.isCompleted) {
          done.complete(FfmpegResult(
              ReturnCode.isSuccess(rc), ReturnCode.isCancel(rc), log));
        }
      },
      null,
      (stats) => onProgress?.call(stats.getTime().toInt()),
    );
    _activeSession = session.getSessionId();
    final result = await done.future;
    _activeSession = null;
    return result;
  }

  static Future<void> cancel() async {
    final id = _activeSession;
    if (id != null) await FFmpegKit.cancel(id);
  }

  static Future<MediaInfo?> probe(String path) async {
    final session = await FFprobeKit.getMediaInformation(path);
    final info = session.getMediaInformation();
    if (info == null) return null;
    final duration = double.tryParse(info.getDuration() ?? '') ?? 0;
    var w = 0, h = 0;
    var hasVideo = false, hasAudio = false;
    for (final s in info.getStreams()) {
      final type = s.getType();
      if (type == 'video' && !hasVideo) {
        hasVideo = true;
        w = s.getWidth() ?? 0;
        h = s.getHeight() ?? 0;
        if (_rotation(s.getAllProperties()).abs() % 180 == 90) {
          final t = w;
          w = h;
          h = t;
        }
      } else if (type == 'audio') {
        hasAudio = true;
      }
    }
    return MediaInfo(duration, w, h, hasVideo, hasAudio);
  }

  static int _rotation(Map<dynamic, dynamic>? props) {
    if (props == null) return 0;
    final tags = props['tags'];
    if (tags is Map && tags['rotate'] != null) {
      return int.tryParse('${tags['rotate']}') ?? 0;
    }
    final side = props['side_data_list'];
    if (side is List) {
      for (final s in side) {
        if (s is Map && s['rotation'] != null) {
          return (num.tryParse('${s['rotation']}') ?? 0).round();
        }
      }
    }
    return 0;
  }
}

String fmt(double v) => v.toStringAsFixed(3);
