import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';

import '../models/project.dart';
import '../services/storage.dart';

enum SelKind { clip, text, music }

class Selection {
  final SelKind kind;
  final String id;
  const Selection(this.kind, this.id);
}

/// Owns the project being edited, the playhead, selection, undo history and
/// the preview playback engine (one VideoPlayerController per nearby clip,
/// driven by a single timeline clock).
class EditorController extends ChangeNotifier {
  EditorController(this.project);

  final Project project;

  /// Playhead in timeline seconds. Separate notifier so only time-dependent
  /// widgets rebuild every frame.
  final time = ValueNotifier<double>(0);
  bool playing = false;
  Selection? selection;

  final _undo = <String>[];
  final _redo = <String>[];
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  Timer? _saveTimer;
  Ticker? _ticker;
  Duration _lastTick = Duration.zero;
  bool _disposed = false;

  final Map<String, VideoPlayerController> _videos = {};
  final Map<String, String> _videoPaths = {};
  final List<String> _lru = [];
  final Set<String> _initializing = {};
  final Map<String, double> _pendingSeek = {};
  final Set<String> _seeking = {};

  AudioPlayer? _music;
  String? _musicPath;
  bool _musicPlaying = false;

  void attach(TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncMedia());
  }

  // ---------------------------------------------------------------------------
  // Derived timeline info
  // ---------------------------------------------------------------------------

  double get duration => project.duration;
  List<double> get starts => project.clipStarts();

  int clipIndexAt(double t) {
    final s = starts;
    for (var i = s.length - 1; i >= 0; i--) {
      if (t >= s[i] - 1e-6) return i;
    }
    return s.isEmpty ? -1 : 0;
  }

  MediaClip? get selectedClip => selection?.kind == SelKind.clip
      ? project.clips.where((c) => c.id == selection!.id).firstOrNull
      : null;

  int get selectedClipIndex => selectedClip == null
      ? -1
      : project.clips.indexWhere((c) => c.id == selection!.id);

  TextLayer? get selectedText => selection?.kind == SelKind.text
      ? project.texts.where((t) => t.id == selection!.id).firstOrNull
      : null;

  bool get musicSelected => selection?.kind == SelKind.music;

  VideoPlayerController? videoFor(String clipId) {
    final c = _videos[clipId];
    return c != null && c.value.isInitialized ? c : null;
  }

  // ---------------------------------------------------------------------------
  // Playback
  // ---------------------------------------------------------------------------

  void play() {
    if (project.clips.isEmpty || _ticker == null) return;
    if (time.value >= duration - 0.03) time.value = 0;
    playing = true;
    _lastTick = Duration.zero;
    if (!_ticker!.isActive) _ticker!.start();
    _syncMedia();
    notifyListeners();
  }

  void pause() {
    if (!playing) return;
    playing = false;
    _ticker?.stop();
    for (final v in _videos.values) {
      if (v.value.isPlaying) v.pause();
    }
    if (_musicPlaying) {
      _music?.pause();
      _musicPlaying = false;
    }
    _syncMedia();
    notifyListeners();
  }

  void togglePlay() => playing ? pause() : play();

  void seek(double t) {
    if (playing) pause();
    time.value = t.clamp(0.0, math.max(0.0, duration));
    _syncMedia();
  }

  void _onTick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final t = time.value + dt;
    if (t >= duration) {
      time.value = duration;
      pause();
      return;
    }
    time.value = t;
    _syncMedia();
  }

  void _syncMedia() {
    if (_disposed) return;
    final t = time.value;
    final s = starts;
    final wanted = <String>{};
    for (var i = 0; i < project.clips.length; i++) {
      final c = project.clips[i];
      if (!c.isVideo) continue;
      final start = s[i], end = start + c.duration;
      final isLast = i == project.clips.length - 1;
      final active = t >= start && (t < end || (isLast && t <= end + 0.05));
      final upcoming = !active && t >= start - (playing ? 1.5 : 0.3) && t < start;
      if (!active && !upcoming) continue;
      wanted.add(c.id);
      final ctrl = _ensureVideo(c);
      if (ctrl == null) continue;
      final double src = (c.trimStart + (math.min(t, end) - start) * c.speed)
          .clamp(c.trimStart, math.max(c.trimStart, c.trimEnd - 0.02))
          .toDouble();
      if (active && playing) {
        if (!ctrl.value.isPlaying) {
          ctrl.setVolume(c.volume.clamp(0.0, 1.0));
          ctrl.setPlaybackSpeed(c.speed);
          ctrl.seekTo(_dur(src));
          ctrl.play();
        }
      } else {
        if (ctrl.value.isPlaying) ctrl.pause();
        _seekPaused(c.id, ctrl, active ? src : c.trimStart);
      }
    }
    for (final id in _videos.keys.toList()) {
      if (!wanted.contains(id) && _videos[id]!.value.isPlaying) {
        _videos[id]!.pause();
      }
    }
    _evict(wanted);
    _requestMusicSync();
  }

  bool _musicBusy = false;
  bool _musicDirty = false;

  /// Audio plugin calls are async; serialise them so a pause issued while a
  /// seek is in flight is not lost.
  void _requestMusicSync() {
    if (_musicBusy) {
      _musicDirty = true;
      return;
    }
    _musicBusy = true;
    _syncMusic(time.value).catchError((Object e) {
      debugPrint('Music sync failed: $e');
    }).whenComplete(() {
      _musicBusy = false;
      if (_musicDirty && !_disposed) {
        _musicDirty = false;
        _requestMusicSync();
      }
    });
  }

  Duration _dur(double s) => Duration(microseconds: (s * 1e6).round());

  VideoPlayerController? _ensureVideo(MediaClip c) {
    final existing = _videos[c.id];
    if (existing != null && _videoPaths[c.id] != c.path) {
      _disposeVideo(c.id);
    } else if (existing != null) {
      _touch(c.id);
      return existing.value.isInitialized ? existing : null;
    }
    if (_initializing.contains(c.id)) return null;
    final ctrl = VideoPlayerController.file(File(c.path));
    _videos[c.id] = ctrl;
    _videoPaths[c.id] = c.path;
    _initializing.add(c.id);
    _touch(c.id);
    ctrl.initialize().then((_) {
      _initializing.remove(c.id);
      if (_disposed || _videos[c.id] != ctrl) return;
      notifyListeners();
      _syncMedia();
    }).catchError((Object e) {
      _initializing.remove(c.id);
      debugPrint('Video init failed: $e');
    });
    return null;
  }

  void _touch(String id) {
    _lru.remove(id);
    _lru.add(id);
  }

  void _evict(Set<String> keep) {
    while (_lru.length > 5) {
      final victim = _lru.firstWhere((id) => !keep.contains(id),
          orElse: () => '');
      if (victim.isEmpty) break;
      _disposeVideo(victim);
    }
  }

  void _disposeVideo(String id) {
    final c = _videos.remove(id);
    _videoPaths.remove(id);
    _lru.remove(id);
    _pendingSeek.remove(id);
    c?.dispose();
  }

  void _seekPaused(String id, VideoPlayerController c, double src) {
    if ((c.value.position.inMicroseconds / 1e6 - src).abs() < 0.015) return;
    _pendingSeek[id] = src;
    if (_seeking.contains(id)) return;
    _drainSeek(id, c);
  }

  Future<void> _drainSeek(String id, VideoPlayerController c) async {
    _seeking.add(id);
    try {
      while (_pendingSeek.containsKey(id) && _videos[id] == c) {
        final target = _pendingSeek.remove(id)!;
        await c.seekTo(_dur(target));
      }
    } catch (_) {
      // Controller was disposed mid-seek.
    } finally {
      _seeking.remove(id);
    }
  }

  Future<void> _syncMusic(double t) async {
    final m = project.music;
    if (m == null) {
      if (_music != null) {
        await _music!.stop();
        _musicPath = null;
        _musicPlaying = false;
      }
      return;
    }
    if (_music == null) {
      _music = AudioPlayer();
      // Keep the source loaded after the song ends so replays work.
      await _music!.setReleaseMode(ReleaseMode.stop);
    }
    if (_musicPath != m.path) {
      _musicPath = m.path;
      _musicPlaying = false;
      await _music!.stop();
      await _music!.setSourceDeviceFile(m.path);
    }
    final songPos = m.toSong(t);
    final inRange = t >= m.start && songPos < m.sourceDuration;
    if (playing && inRange && !_musicPlaying) {
      _musicPlaying = true;
      await _music!.setVolume(m.volume.clamp(0.0, 1.0));
      await _music!.seek(_dur(songPos));
      await _music!.resume();
    } else if ((!playing || !inRange) && _musicPlaying) {
      _musicPlaying = false;
      await _music!.pause();
    }
  }

  // ---------------------------------------------------------------------------
  // Editing
  // ---------------------------------------------------------------------------

  void checkpoint() {
    _undo.add(project.encode());
    if (_undo.length > 60) _undo.removeAt(0);
    _redo.clear();
  }

  /// Applies an edit. Pass [snapshot] false for continuous slider updates
  /// after calling [checkpoint] once at drag start.
  void mutate(void Function() edit, {bool snapshot = true}) {
    if (snapshot) checkpoint();
    edit();
    _changed();
  }

  void _changed() {
    if (time.value > duration) time.value = duration;
    notifyListeners();
    _syncMedia();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), save);
  }

  Future<void> save() async {
    _saveTimer?.cancel();
    await Storage.save(project);
  }

  void undo() {
    if (_undo.isEmpty) return;
    pause();
    _redo.add(project.encode());
    project.restoreFrom(Project.decode(_undo.removeLast()));
    _afterRestore();
  }

  void redo() {
    if (_redo.isEmpty) return;
    pause();
    _undo.add(project.encode());
    project.restoreFrom(Project.decode(_redo.removeLast()));
    _afterRestore();
  }

  void _afterRestore() {
    final sel = selection;
    if (sel != null) {
      final exists = switch (sel.kind) {
        SelKind.clip => project.clips.any((c) => c.id == sel.id),
        SelKind.text => project.texts.any((t) => t.id == sel.id),
        SelKind.music => project.music != null,
      };
      if (!exists) selection = null;
    }
    for (final id in _videos.keys.toList()) {
      if (!project.clips.any((c) => c.id == id)) _disposeVideo(id);
    }
    _changed();
  }

  void select(Selection? s) {
    selection = s;
    notifyListeners();
  }

  void addClips(List<MediaClip> clips) {
    if (clips.isEmpty) return;
    mutate(() {
      var at = project.clips.length;
      if (project.clips.isNotEmpty && time.value < project.videoDuration - 0.05) {
        at = clipIndexAt(time.value) + 1;
      }
      project.clips.insertAll(at, clips);
      selection = Selection(SelKind.clip, clips.first.id);
    });
    time.value = starts[project.clips.indexOf(clips.first)];
    _syncMedia();
  }

  bool splitAtPlayhead() {
    final s = starts;
    var i = selectedClipIndex;
    if (i < 0 ||
        time.value < s[i] ||
        time.value > s[i] + project.clips[i].duration) {
      i = clipIndexAt(time.value);
    }
    if (i < 0) return false;
    final c = project.clips[i];
    final local = time.value - starts[i];
    if (local < 0.1 || local > c.duration - 0.1) return false;
    mutate(() {
      final b = c.copy();
      final cut = c.trimStart + local * c.speed;
      c.trimEnd = cut;
      b.trimStart = cut;
      c.transition = 'none';
      final kfs = [...c.keyframes]..sort((x, y) => x.time.compareTo(y.time));
      if (kfs.isNotEmpty) {
        final m = motionAt(kfs, local);
        Keyframe edge(double t) =>
            Keyframe(time: t, zoom: m.zoom, x: m.x, y: m.y, rotation: m.rotation);
        c.keyframes = [...kfs.where((k) => k.time < local), edge(local)];
        b.keyframes = [
          edge(0),
          ...kfs.where((k) => k.time > local).map((k) => k..time -= local),
        ];
      }
      project.clips.insert(i + 1, b);
      selection = Selection(SelKind.clip, b.id);
    });
    return true;
  }

  void deleteSelection() {
    final sel = selection;
    if (sel == null) return;
    mutate(() {
      switch (sel.kind) {
        case SelKind.clip:
          project.clips.removeWhere((c) => c.id == sel.id);
          _disposeVideo(sel.id);
        case SelKind.text:
          project.texts.removeWhere((t) => t.id == sel.id);
        case SelKind.music:
          project.music = null;
      }
      selection = null;
    });
  }

  void duplicateSelection() {
    final c = selectedClip;
    final t = selectedText;
    if (c != null) {
      mutate(() {
        final i = project.clips.indexOf(c);
        final d = c.copy();
        project.clips.insert(i + 1, d);
        selection = Selection(SelKind.clip, d.id);
      });
    } else if (t != null) {
      mutate(() {
        final d = t.copy()
          ..start = t.end
          ..end = t.end + t.duration;
        project.texts.add(d);
        selection = Selection(SelKind.text, d.id);
      });
    }
  }

  void moveSelectedClip(int delta) {
    final i = selectedClipIndex;
    final j = i + delta;
    if (i < 0 || j < 0 || j >= project.clips.length) return;
    mutate(() {
      final c = project.clips.removeAt(i);
      project.clips.insert(j, c);
    });
    time.value = starts[j];
    _syncMedia();
  }

  void setTransition(int i, String type, double dur, {bool all = false}) {
    mutate(() {
      final targets = all
          ? project.clips.take(math.max(0, project.clips.length - 1))
          : [project.clips[i]];
      for (final c in targets) {
        c.transition = type;
        c.transitionDuration = dur;
      }
    });
  }

  TextLayer addText(String text, {String style = 'shadow'}) {
    final start = time.value;
    final l = TextLayer(
      text: text,
      start: start,
      end: start + math.min(3, math.max(1, project.videoDuration - start)),
      style: style,
      accent: style == 'neon' ? 0xFFFF4081 : 0xFF000000,
    );
    mutate(() {
      project.texts.add(l);
      selection = Selection(SelKind.text, l.id);
    });
    return l;
  }

  void setMusic(MusicTrack? m) {
    mutate(() {
      project.music = m;
      selection = m == null ? null : const Selection(SelKind.music, 'music');
    });
  }

  /// Tap-to-beat while the song plays.
  void tapBeat() {
    final m = project.music;
    if (m == null) return;
    final songT = m.toSong(time.value);
    if (songT < 0 || songT > m.sourceDuration) return;
    mutate(() {
      m.beats
        ..add(songT)
        ..sort();
    }, snapshot: true);
  }

  /// Blurrr-style beat sync: cut each clip so the next one lands on a beat.
  /// [every] = cut on every Nth beat.
  int syncClipsToBeats(int every) {
    final m = project.music;
    if (m == null || project.clips.isEmpty) return 0;
    final beats = m.timelineBeats(double.infinity)..sort();
    if (beats.isEmpty) return 0;
    var changed = 0;
    mutate(() {
      var cursor = 0.0;
      for (var i = 0; i < project.clips.length; i++) {
        final c = project.clips[i];
        final td = i < project.clips.length - 1 && c.transition != 'none'
            ? c.transitionDuration
            : 0.0;
        final next = beats.where((b) => b > cursor + 0.2).toList();
        if (next.isEmpty) break;
        final maxD = c.maxDuration;
        var pick = next.length >= every ? next[every - 1] : next.last;
        if (pick - cursor + td > maxD) {
          final fits = next.where((b) => b - cursor + td <= maxD).toList();
          if (fits.isEmpty) {
            cursor += c.duration - td;
            continue;
          }
          pick = fits.last;
        }
        c.setDuration(pick - cursor + td);
        cursor = pick;
        changed++;
      }
    });
    return changed;
  }

  // Keyframes -----------------------------------------------------------------

  double localTimeIn(int i) =>
      (time.value - starts[i]).clamp(0.0, project.clips[i].duration);

  Keyframe? keyframeAtPlayhead(MediaClip c, int i) {
    final local = localTimeIn(i);
    for (final k in c.keyframes) {
      if ((k.time - local).abs() < 0.05) return k;
    }
    return null;
  }

  /// Sets the camera at the playhead, creating a keyframe if none exists
  /// there (Alight Motion's auto-keyframe behaviour).
  void setMotionAtPlayhead(int i,
      {double? zoom, double? x, double? y, double? rotation}) {
    final c = project.clips[i];
    var k = keyframeAtPlayhead(c, i);
    if (k == null) {
      final local = localTimeIn(i);
      final m = motionAt(
          [...c.keyframes]..sort((a, b) => a.time.compareTo(b.time)), local);
      k = Keyframe(
          time: local, zoom: m.zoom, x: m.x, y: m.y, rotation: m.rotation);
      c.keyframes.add(k);
      c.keyframes.sort((a, b) => a.time.compareTo(b.time));
    }
    if (zoom != null) k.zoom = zoom;
    if (x != null) k.x = x;
    if (y != null) k.y = y;
    if (rotation != null) k.rotation = rotation;
    _changed();
  }

  void applyMotionPreset(int i, String preset) {
    final c = project.clips[i];
    final d = c.duration;
    mutate(() {
      c.keyframes = switch (preset) {
        'zoomin' => [Keyframe(time: 0), Keyframe(time: d, zoom: 1.35)],
        'zoomout' => [Keyframe(time: 0, zoom: 1.35), Keyframe(time: d)],
        'panright' => [
            Keyframe(time: 0, zoom: 1.3, x: -1),
            Keyframe(time: d, zoom: 1.3, x: 1)
          ],
        'panleft' => [
            Keyframe(time: 0, zoom: 1.3, x: 1),
            Keyframe(time: d, zoom: 1.3, x: -1)
          ],
        'punch' => [
            Keyframe(time: 0, zoom: 1.6),
            Keyframe(time: math.min(0.35, d), zoom: 1),
          ],
        'spin' => [
            Keyframe(time: 0, zoom: 1.5, rotation: -8),
            Keyframe(time: d, zoom: 1.5, rotation: 8)
          ],
        _ => [],
      };
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _saveTimer?.cancel();
    _ticker?.dispose();
    for (final v in _videos.values) {
      v.dispose();
    }
    _videos.clear();
    _music?.dispose();
    time.dispose();
    super.dispose();
  }
}
