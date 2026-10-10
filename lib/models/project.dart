import 'dart:convert';
import 'dart:math' as math;

final _rng = math.Random();

String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${_rng.nextInt(1 << 24).toRadixString(36)}';

double _d(Object? v, [double fallback = 0]) =>
    v is num ? v.toDouble() : fallback;

enum MediaKind { video, image }

/// A camera keyframe (Alight Motion style). [time] is clip-local output time
/// in seconds (after speed is applied).
class Keyframe {
  double time;
  double zoom; // 1..4
  double x; // -1..1 pan across the zoomed frame
  double y; // -1..1
  double rotation; // degrees, clockwise

  Keyframe({
    required this.time,
    this.zoom = 1,
    this.x = 0,
    this.y = 0,
    this.rotation = 0,
  });

  Keyframe copy() =>
      Keyframe(time: time, zoom: zoom, x: x, y: y, rotation: rotation);

  Map<String, dynamic> toJson() =>
      {'t': time, 'z': zoom, 'x': x, 'y': y, 'r': rotation};

  factory Keyframe.fromJson(Map<String, dynamic> j) => Keyframe(
        time: _d(j['t']),
        zoom: _d(j['z'], 1),
        x: _d(j['x']),
        y: _d(j['y']),
        rotation: _d(j['r']),
      );
}

/// Interpolated camera state at a point in time.
class MotionState {
  final double zoom, x, y, rotation;
  const MotionState(this.zoom, this.x, this.y, this.rotation);
  static const identity = MotionState(1, 0, 0, 0);
  bool get isIdentity => zoom == 1 && x == 0 && y == 0 && rotation == 0;
}

/// Smoothstep easing shared by the preview and the FFmpeg expressions so the
/// two always agree.
double ease(double p) => p * p * (3 - 2 * p);

MotionState motionAt(List<Keyframe> kfs, double t) {
  if (kfs.isEmpty) return MotionState.identity;
  if (t <= kfs.first.time) {
    final k = kfs.first;
    return MotionState(k.zoom, k.x, k.y, k.rotation);
  }
  for (var i = 0; i < kfs.length - 1; i++) {
    final a = kfs[i], b = kfs[i + 1];
    if (t < b.time) {
      final span = b.time - a.time;
      final p = span <= 0 ? 1.0 : ease(((t - a.time) / span).clamp(0.0, 1.0));
      double lerp(double x, double y) => x + (y - x) * p;
      return MotionState(lerp(a.zoom, b.zoom), lerp(a.x, b.x), lerp(a.y, b.y),
          lerp(a.rotation, b.rotation));
    }
  }
  final k = kfs.last;
  return MotionState(k.zoom, k.x, k.y, k.rotation);
}

class MediaClip {
  final String id;
  String path;
  MediaKind kind;
  double sourceDuration;
  int width;
  int height;
  bool hasAudio;

  /// Source in/out points in seconds. For images trimEnd - trimStart is the
  /// on-screen duration.
  double trimStart;
  double trimEnd;
  double speed;
  double volume; // 0..2

  String filter;
  double filterStrength;
  double brightness; // -1..1
  double contrast;
  double saturation;
  double warmth;

  String effect;

  /// Transition into the NEXT clip.
  String transition;
  double transitionDuration;

  List<Keyframe> keyframes;

  List<String> thumbs;
  double thumbStep;

  MediaClip({
    String? id,
    required this.path,
    required this.kind,
    required this.sourceDuration,
    this.width = 0,
    this.height = 0,
    this.hasAudio = false,
    this.trimStart = 0,
    required this.trimEnd,
    this.speed = 1,
    this.volume = 1,
    this.filter = 'none',
    this.filterStrength = 1,
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.warmth = 0,
    this.effect = 'none',
    this.transition = 'none',
    this.transitionDuration = 0.5,
    List<Keyframe>? keyframes,
    List<String>? thumbs,
    this.thumbStep = 1,
  })  : id = id ?? newId(),
        keyframes = keyframes ?? [],
        thumbs = thumbs ?? [];

  bool get isVideo => kind == MediaKind.video;
  double get duration => (trimEnd - trimStart) / speed;

  /// Longest this clip can become (output seconds) from its current in-point.
  double get maxDuration =>
      isVideo ? (sourceDuration - trimStart) / speed : 60.0;

  void setDuration(double d) {
    if (isVideo) {
      trimEnd = math.min(sourceDuration, trimStart + d * speed);
    } else {
      trimEnd = trimStart + d;
    }
  }

  MediaClip copy({bool newIdentity = true}) => MediaClip.fromJson(toJson(),
      overrideId: newIdentity ? newId() : null);

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'kind': kind.name,
        'sourceDuration': sourceDuration,
        'width': width,
        'height': height,
        'hasAudio': hasAudio,
        'trimStart': trimStart,
        'trimEnd': trimEnd,
        'speed': speed,
        'volume': volume,
        'filter': filter,
        'filterStrength': filterStrength,
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'warmth': warmth,
        'effect': effect,
        'transition': transition,
        'transitionDuration': transitionDuration,
        'keyframes': keyframes.map((k) => k.toJson()).toList(),
        'thumbs': thumbs,
        'thumbStep': thumbStep,
      };

  factory MediaClip.fromJson(Map<String, dynamic> j, {String? overrideId}) => MediaClip(
        id: overrideId ?? j['id'] as String?,
        path: j['path'] as String,
        kind: MediaKind.values.byName(j['kind'] as String? ?? 'video'),
        sourceDuration: _d(j['sourceDuration'], 3),
        width: (j['width'] as num?)?.toInt() ?? 0,
        height: (j['height'] as num?)?.toInt() ?? 0,
        hasAudio: j['hasAudio'] as bool? ?? false,
        trimStart: _d(j['trimStart']),
        trimEnd: _d(j['trimEnd'], 3),
        speed: _d(j['speed'], 1),
        volume: _d(j['volume'], 1),
        filter: j['filter'] as String? ?? 'none',
        filterStrength: _d(j['filterStrength'], 1),
        brightness: _d(j['brightness']),
        contrast: _d(j['contrast']),
        saturation: _d(j['saturation']),
        warmth: _d(j['warmth']),
        effect: j['effect'] as String? ?? 'none',
        transition: j['transition'] as String? ?? 'none',
        transitionDuration: _d(j['transitionDuration'], 0.5),
        keyframes: ((j['keyframes'] as List?) ?? [])
            .map((e) => Keyframe.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        thumbs: ((j['thumbs'] as List?) ?? []).cast<String>(),
        thumbStep: _d(j['thumbStep'], 1),
      );
}

class TextLayer {
  final String id;
  String text;
  double start;
  double end;
  double x; // 0..1 centre
  double y; // 0..1 centre
  double size; // font size as a fraction of canvas height
  double rotation; // degrees
  int color;
  int accent; // outline / box / glow colour
  String style; // plain, shadow, outline, box, neon
  String animation; // none, fade, rise, slide, bounce
  bool bold;
  bool italic;

  TextLayer({
    String? id,
    required this.text,
    required this.start,
    required this.end,
    this.x = 0.5,
    this.y = 0.5,
    this.size = 0.06,
    this.rotation = 0,
    this.color = 0xFFFFFFFF,
    this.accent = 0xFF000000,
    this.style = 'shadow',
    this.animation = 'fade',
    this.bold = true,
    this.italic = false,
  }) : id = id ?? newId();

  double get duration => end - start;

  TextLayer copy() => TextLayer.fromJson(toJson(), overrideId: newId());

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'start': start,
        'end': end,
        'x': x,
        'y': y,
        'size': size,
        'rotation': rotation,
        'color': color,
        'accent': accent,
        'style': style,
        'animation': animation,
        'bold': bold,
        'italic': italic,
      };

  factory TextLayer.fromJson(Map<String, dynamic> j, {String? overrideId}) =>
      TextLayer(
        id: overrideId ?? j['id'] as String?,
        text: j['text'] as String? ?? '',
        start: _d(j['start']),
        end: _d(j['end'], 3),
        x: _d(j['x'], 0.5),
        y: _d(j['y'], 0.5),
        size: _d(j['size'], 0.06),
        rotation: _d(j['rotation']),
        color: (j['color'] as num?)?.toInt() ?? 0xFFFFFFFF,
        accent: (j['accent'] as num?)?.toInt() ?? 0xFF000000,
        style: j['style'] as String? ?? 'shadow',
        animation: j['animation'] as String? ?? 'fade',
        bold: j['bold'] as bool? ?? true,
        italic: j['italic'] as bool? ?? false,
      );
}

class MusicTrack {
  String path;
  String name;
  double sourceDuration;
  double start; // where the song begins on the timeline
  double trimStart; // offset into the song
  double volume;
  bool fadeOut;

  /// Beat times in SONG time (seconds from the start of the audio file), so
  /// they stay locked to the music when the offset changes.
  List<double> beats;

  MusicTrack({
    required this.path,
    required this.name,
    required this.sourceDuration,
    this.start = 0,
    this.trimStart = 0,
    this.volume = 1,
    this.fadeOut = true,
    List<double>? beats,
  }) : beats = beats ?? [];

  double toTimeline(double songTime) => start + songTime - trimStart;
  double toSong(double timelineTime) => timelineTime - start + trimStart;

  /// Beats expressed in timeline seconds, limited to [0, end].
  List<double> timelineBeats(double end) => beats
      .map(toTimeline)
      .where((t) => t >= start && t >= 0 && t <= end)
      .toList();

  Map<String, dynamic> toJson() => {
        'path': path,
        'name': name,
        'sourceDuration': sourceDuration,
        'start': start,
        'trimStart': trimStart,
        'volume': volume,
        'fadeOut': fadeOut,
        'beats': beats,
      };

  factory MusicTrack.fromJson(Map<String, dynamic> j) => MusicTrack(
        path: j['path'] as String,
        name: j['name'] as String? ?? 'Music',
        sourceDuration: _d(j['sourceDuration'], 0),
        start: _d(j['start']),
        trimStart: _d(j['trimStart']),
        volume: _d(j['volume'], 1),
        fadeOut: j['fadeOut'] as bool? ?? true,
        beats: ((j['beats'] as List?) ?? [])
            .map((e) => (e as num).toDouble())
            .toList(),
      );
}

class Project {
  final String id;
  String name;
  DateTime created;
  DateTime updated;
  String ratio;
  String background; // blur, black, white, or #RRGGBB
  List<MediaClip> clips;
  List<TextLayer> texts;
  MusicTrack? music;

  Project({
    String? id,
    required this.name,
    DateTime? created,
    DateTime? updated,
    this.ratio = '9:16',
    this.background = 'blur',
    List<MediaClip>? clips,
    List<TextLayer>? texts,
    this.music,
  })  : id = id ?? newId(),
        created = created ?? DateTime.now(),
        updated = updated ?? DateTime.now(),
        clips = clips ?? [],
        texts = texts ?? [];

  /// Effective transition length between clip [i] and clip [i + 1].
  double transitionAfter(int i) {
    if (i < 0 || i >= clips.length - 1) return 0;
    final c = clips[i];
    if (c.transition == 'none') return 0;
    final limit = math.min(c.duration, clips[i + 1].duration) * 0.45;
    return math.max(0, math.min(c.transitionDuration, limit));
  }

  List<double> clipStarts() {
    final starts = <double>[];
    var t = 0.0;
    for (var i = 0; i < clips.length; i++) {
      starts.add(t);
      t += clips[i].duration - transitionAfter(i);
    }
    return starts;
  }

  double get videoDuration {
    if (clips.isEmpty) return 0;
    final s = clipStarts();
    return s.last + clips.last.duration;
  }

  /// Full length including text that runs past the last clip.
  double get duration {
    var d = videoDuration;
    for (final t in texts) {
      d = math.max(d, t.end);
    }
    return d;
  }

  String? get coverPath {
    for (final c in clips) {
      if (c.thumbs.isNotEmpty) return c.thumbs.first;
      if (!c.isVideo) return c.path;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'created': created.toIso8601String(),
        'updated': updated.toIso8601String(),
        'ratio': ratio,
        'background': background,
        'clips': clips.map((c) => c.toJson()).toList(),
        'texts': texts.map((t) => t.toJson()).toList(),
        'music': music?.toJson(),
      };

  String encode() => jsonEncode(toJson());

  factory Project.fromJson(Map<String, dynamic> j) => Project(
        id: j['id'] as String?,
        name: j['name'] as String? ?? 'Untitled',
        created: DateTime.tryParse(j['created'] as String? ?? ''),
        updated: DateTime.tryParse(j['updated'] as String? ?? ''),
        ratio: j['ratio'] as String? ?? '9:16',
        background: j['background'] as String? ?? 'blur',
        clips: ((j['clips'] as List?) ?? [])
            .map((e) => MediaClip.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        texts: ((j['texts'] as List?) ?? [])
            .map((e) => TextLayer.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        music: j['music'] == null
            ? null
            : MusicTrack.fromJson(Map<String, dynamic>.from(j['music'] as Map)),
      );

  factory Project.decode(String s) =>
      Project.fromJson(jsonDecode(s) as Map<String, dynamic>);

  /// Replace this project's content in place (used by undo/redo).
  void restoreFrom(Project other) {
    name = other.name;
    ratio = other.ratio;
    background = other.background;
    clips = other.clips;
    texts = other.texts;
    music = other.music;
  }
}
