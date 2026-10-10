import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/catalog.dart';
import '../models/project.dart';
import '../services/beat_detector.dart';
import '../widgets/brand.dart';
import 'editor_controller.dart';
import 'timeline.dart' show formatTime;

Future<T?> showPanel<T>(BuildContext context, Widget panel, {bool keyboard = false}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: panelColor,
    barrierColor: Colors.black26,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * (keyboard ? 0.9 : 0.55),
      maxWidth: 720,
    ),
    builder: (_) => panel,
  );
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.children, this.trailing});
  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (trailing != null) trailing!,
              IconButton(
                icon: const Icon(Icons.check_circle, color: brandPink, size: 28),
                onPressed: () => Navigator.pop(context),
              ),
            ]),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text, {this.value});
  final String text;
  final String? value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 2),
        child: Row(children: [
          Text(text, style: const TextStyle(color: Colors.white70, fontSize: 13)),
          const Spacer(),
          if (value != null)
            Text(value!, style: const TextStyle(color: Colors.white, fontSize: 13)),
        ]),
      );
}

/// Slider that records one undo step per drag.
class _EditSlider extends StatelessWidget {
  const _EditSlider({
    required this.ctl,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
  });

  final EditorController ctl;
  final double value, min, max;
  final int? divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        onChangeStart: (_) {
          ctl.pause();
          ctl.checkpoint();
        },
        onChanged: (v) => ctl.mutate(() => onChanged(v), snapshot: false),
      );
}

// ---------------------------------------------------------------------------
// Clip panels
// ---------------------------------------------------------------------------

class TrimPanel extends StatelessWidget {
  const TrimPanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final c = clip;
        final i = ctl.project.clips.indexOf(c);
        if (!c.isVideo) {
          return _Panel(title: 'Duration', children: [
            _Label('Photo duration', value: '${c.duration.toStringAsFixed(1)} s'),
            _EditSlider(
              ctl: ctl,
              value: c.duration,
              min: 0.5,
              max: 15,
              divisions: 29,
              onChanged: (v) => c.trimEnd = c.trimStart + v,
            ),
          ]);
        }
        return _Panel(title: 'Trim', children: [
          _Label('Keep',
              value: '${formatTime(c.trimStart, tenths: true)} – '
                  '${formatTime(c.trimEnd, tenths: true)}  '
                  '(${(c.trimEnd - c.trimStart).toStringAsFixed(1)} s)'),
          RangeSlider(
            values: RangeValues(c.trimStart, c.trimEnd),
            min: 0,
            max: c.sourceDuration,
            onChangeStart: (_) {
              ctl.pause();
              ctl.checkpoint();
            },
            onChanged: (v) {
              if (v.end - v.start < 0.1 || i < 0) return;
              final startMoved =
                  (v.start - c.trimStart).abs() > (v.end - c.trimEnd).abs();
              ctl.mutate(() {
                c.trimStart = v.start;
                c.trimEnd = v.end;
              }, snapshot: false);
              final s = ctl.starts[i];
              ctl.seek(startMoved ? s : s + c.duration - 0.05);
            },
          ),
          const Text('Tip: use Split at the playhead for frame-accurate cuts.',
              style: TextStyle(color: Colors.white38, fontSize: 12)),
        ]);
      },
    );
  }
}

class SpeedPanel extends StatelessWidget {
  const SpeedPanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final c = clip;
        if (!c.isVideo) {
          return const _Panel(title: 'Speed', children: [
            Text('Speed applies to video clips. For photos, change the duration.',
                style: TextStyle(color: Colors.white54)),
          ]);
        }
        void set(double v) => ctl.mutate(() => c.speed = v);
        return _Panel(title: 'Speed', children: [
          _Label('Speed', value: '${c.speed.toStringAsFixed(2)}x  →  ${c.duration.toStringAsFixed(1)} s'),
          _EditSlider(
            ctl: ctl,
            value: c.speed,
            min: 0.25,
            max: 4,
            divisions: 15,
            onChanged: (v) => c.speed = v,
          ),
          Wrap(spacing: 8, children: [
            for (final s in [0.25, 0.5, 1.0, 1.5, 2.0, 3.0, 4.0])
              ChoiceChip(
                label: Text('${s}x'),
                selected: (c.speed - s).abs() < 0.01,
                onSelected: (_) => set(s),
              ),
          ]),
        ]);
      },
    );
  }
}

class VolumePanel extends StatelessWidget {
  const VolumePanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final c = clip;
        if (!c.isVideo || !c.hasAudio) {
          return const _Panel(title: 'Volume', children: [
            Text('This clip has no sound.', style: TextStyle(color: Colors.white54)),
          ]);
        }
        return _Panel(title: 'Volume', children: [
          _Label('Clip volume', value: '${(c.volume * 100).round()}%'),
          _EditSlider(
              ctl: ctl, value: c.volume, min: 0, max: 2, onChanged: (v) => c.volume = v),
          Row(children: [
            TextButton.icon(
              icon: Icon(c.volume == 0 ? Icons.volume_up : Icons.volume_off),
              label: Text(c.volume == 0 ? 'Unmute' : 'Mute'),
              onPressed: () => ctl.mutate(() => c.volume = c.volume == 0 ? 1 : 0),
            ),
            const Spacer(),
            const Text('Above 100% applies on export',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ]),
        ]);
      },
    );
  }
}

class FilterPanel extends StatelessWidget {
  const FilterPanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    final thumb = clip.isVideo
        ? (clip.thumbs.isNotEmpty ? clip.thumbs[clip.thumbs.length ~/ 2] : null)
        : clip.path;
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) => _Panel(
        title: 'Filters',
        trailing: TextButton(
          onPressed: () => ctl.mutate(() {
            for (final c in ctl.project.clips) {
              c.filter = clip.filter;
              c.filterStrength = clip.filterStrength;
            }
          }),
          child: const Text('Apply to all'),
        ),
        children: [
          SizedBox(
            height: 104,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: filters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) {
                final f = filters[i];
                final selected = clip.filter == f.id;
                return GestureDetector(
                  onTap: () => ctl.mutate(() => clip.filter = f.id),
                  child: Column(children: [
                    Container(
                      width: 68,
                      height: 76,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: selected ? brandPink : Colors.transparent, width: 2.5),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ColorFiltered(
                        colorFilter: ColorFilter.matrix(f.matrix),
                        child: thumb == null
                            ? Container(
                                decoration: const BoxDecoration(gradient: brandGradient))
                            : Image.file(File(thumb), fit: BoxFit.cover, cacheWidth: 200),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(f.name,
                        style: TextStyle(
                            fontSize: 11, color: selected ? brandPink : Colors.white70)),
                  ]),
                );
              },
            ),
          ),
          if (clip.filter != 'none') ...[
            _Label('Strength', value: '${(clip.filterStrength * 100).round()}%'),
            _EditSlider(
              ctl: ctl,
              value: clip.filterStrength,
              min: 0,
              max: 1,
              onChanged: (v) => clip.filterStrength = v,
            ),
          ],
        ],
      ),
    );
  }
}

class AdjustPanel extends StatelessWidget {
  const AdjustPanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final c = clip;
        Widget row(String name, double v, void Function(double) set) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _Label(name, value: '${(v * 100).round()}'),
                _EditSlider(ctl: ctl, value: v, min: -1, max: 1, onChanged: set),
              ],
            );
        return _Panel(
          title: 'Adjust',
          trailing: TextButton(
            onPressed: () => ctl.mutate(() {
              c.brightness = 0;
              c.contrast = 0;
              c.saturation = 0;
              c.warmth = 0;
            }),
            child: const Text('Reset'),
          ),
          children: [
            row('Brightness', c.brightness, (v) => c.brightness = v),
            row('Contrast', c.contrast, (v) => c.contrast = v),
            row('Saturation', c.saturation, (v) => c.saturation = v),
            row('Warmth', c.warmth, (v) => c.warmth = v),
          ],
        );
      },
    );
  }
}

class EffectPanel extends StatelessWidget {
  const EffectPanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final e = effectById(clip.effect);
        final beatBased = clip.effect == 'beatzoom' || clip.effect == 'flash';
        final hasBeats = (ctl.project.music?.beats.isNotEmpty ?? false);
        return _Panel(
          title: 'Effects',
          trailing: TextButton(
            onPressed: () => ctl.mutate(() {
              for (final c in ctl.project.clips) {
                c.effect = clip.effect;
              }
            }),
            child: const Text('Apply to all'),
          ),
          children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final fx in effects)
                ChoiceChip(
                  avatar: Icon(fx.icon, size: 16),
                  label: Text(fx.name),
                  selected: clip.effect == fx.id,
                  onSelected: (_) {
                    ctl.mutate(() => clip.effect = fx.id);
                    if (!ctl.playing) ctl.play();
                  },
                ),
            ]),
            const SizedBox(height: 10),
            if (e.hint.isNotEmpty)
              Text(e.hint, style: const TextStyle(color: Colors.white70)),
            if (beatBased)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  hasBeats
                      ? 'Synced to the beats of your music.'
                      : 'No beats yet: pulses at 120 BPM. Add music and detect beats to sync.',
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Alight Motion style keyframe camera: zoom, pan and rotate, keyed at the
/// playhead with smooth easing between keyframes.
class MotionPanel extends StatelessWidget {
  const MotionPanel({super.key, required this.ctl, required this.clip});
  final EditorController ctl;
  final MediaClip clip;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ctl, ctl.time]),
      builder: (context, _) {
        final c = clip;
        final i = ctl.project.clips.indexOf(c);
        if (i < 0) return const SizedBox();
        final start = ctl.starts[i];
        final local = ctl.localTimeIn(i);
        final kfs = [...c.keyframes]..sort((a, b) => a.time.compareTo(b.time));
        final m = motionAt(kfs, local);
        final here = ctl.keyframeAtPlayhead(c, i);
        final prev = kfs.where((k) => k.time < local - 0.05).lastOrNull;
        final next = kfs.where((k) => k.time > local + 0.05).firstOrNull;

        Widget slider(String name, String label, double v, double min, double max,
                void Function(double) set) =>
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Label(name, value: label),
              Slider(
                value: v.clamp(min, max),
                min: min,
                max: max,
                onChangeStart: (_) {
                  ctl.pause();
                  ctl.checkpoint();
                },
                onChanged: set,
              ),
            ]);

        return _Panel(
          title: 'Motion · Keyframes',
          trailing: TextButton(
            onPressed: c.keyframes.isEmpty
                ? null
                : () => ctl.mutate(() => c.keyframes = []),
            child: const Text('Clear'),
          ),
          children: [
            Row(children: [
              IconButton(
                tooltip: 'Previous keyframe',
                icon: const Icon(Icons.skip_previous),
                onPressed: prev == null ? null : () => ctl.seek(start + prev.time),
              ),
              Expanded(
                child: Slider(
                  value: local,
                  min: 0,
                  max: math.max(0.01, c.duration),
                  onChanged: (v) => ctl.seek(start + v),
                ),
              ),
              IconButton(
                tooltip: 'Next keyframe',
                icon: const Icon(Icons.skip_next),
                onPressed: next == null ? null : () => ctl.seek(start + next.time),
              ),
              IconButton(
                tooltip: here == null ? 'Add keyframe' : 'Remove keyframe',
                icon: Icon(Icons.diamond,
                    color: here == null ? Colors.white54 : const Color(0xFFFFD54F)),
                onPressed: () {
                  if (here == null) {
                    ctl.checkpoint();
                    ctl.setMotionAtPlayhead(i);
                  } else {
                    ctl.mutate(() => c.keyframes.remove(here));
                  }
                },
              ),
            ]),
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (id, name) in const [
                ('zoomin', 'Slow zoom in'),
                ('zoomout', 'Slow zoom out'),
                ('panright', 'Pan →'),
                ('panleft', 'Pan ←'),
                ('punch', 'Punch-in'),
                ('spin', 'Swing'),
              ])
                ActionChip(
                  label: Text(name),
                  onPressed: () {
                    ctl.applyMotionPreset(i, id);
                    ctl.seek(start);
                    ctl.play();
                  },
                ),
            ]),
            slider('Zoom', '${m.zoom.toStringAsFixed(2)}x', m.zoom, 1, 3,
                (v) => ctl.setMotionAtPlayhead(i, zoom: v)),
            slider('Pan X', m.x.toStringAsFixed(2), m.x, -1, 1,
                (v) => ctl.setMotionAtPlayhead(i, x: v)),
            slider('Pan Y', m.y.toStringAsFixed(2), m.y, -1, 1,
                (v) => ctl.setMotionAtPlayhead(i, y: v)),
            slider('Rotate', '${m.rotation.round()}°', m.rotation, -45, 45,
                (v) => ctl.setMotionAtPlayhead(i, rotation: v)),
            const Text(
              'Move the playhead, then change a value: a keyframe is created there. '
              'Values glide smoothly between keyframes.',
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}

class TransitionPanel extends StatelessWidget {
  const TransitionPanel({super.key, required this.ctl, required this.index});
  final EditorController ctl;
  final int index;

  void _preview() {
    final s = ctl.starts;
    if (index + 1 >= s.length) return;
    final td = ctl.project.transitionAfter(index);
    ctl.seek(math.max(0, s[index + 1] - 0.4));
    ctl.play();
    Timer(Duration(milliseconds: ((td + 1.0) * 1000).round()), ctl.pause);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        if (index >= ctl.project.clips.length - 1) return const SizedBox();
        final c = ctl.project.clips[index];
        return _Panel(
          title: 'Transition',
          trailing: TextButton(
            onPressed: () => ctl.setTransition(index, c.transition, c.transitionDuration,
                all: true),
            child: const Text('Apply to all'),
          ),
          children: [
            GridView.count(
              crossAxisCount: 6,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.8,
              children: [
                for (final t in transitions)
                  GestureDetector(
                    onTap: () {
                      ctl.setTransition(index, t.id, c.transitionDuration);
                      if (t.id != 'none') _preview();
                    },
                    child: Column(children: [
                      Expanded(
                        child: Container(
                          decoration: BoxDecoration(
                            color: surfaceColor,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                                color: c.transition == t.id ? brandPink : Colors.transparent,
                                width: 2),
                          ),
                          child: Center(child: Icon(t.icon, size: 22)),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(t.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10)),
                    ]),
                  ),
              ],
            ),
            if (c.transition != 'none') ...[
              _Label('Duration', value: '${c.transitionDuration.toStringAsFixed(1)} s'),
              _EditSlider(
                ctl: ctl,
                value: c.transitionDuration,
                min: 0.2,
                max: 2,
                divisions: 18,
                onChanged: (v) => c.transitionDuration = v,
              ),
            ],
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

class TextEditorPanel extends StatefulWidget {
  const TextEditorPanel(
      {super.key, required this.ctl, required this.layer, this.isNew = false});
  final EditorController ctl;
  final TextLayer layer;
  final bool isNew;

  @override
  State<TextEditorPanel> createState() => _TextEditorPanelState();
}

class _TextEditorPanelState extends State<TextEditorPanel> {
  late final _text = TextEditingController(text: widget.layer.text);

  @override
  void initState() {
    super.initState();
    if (!widget.isNew) widget.ctl.checkpoint();
    if (widget.isNew) {
      _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _set(void Function(TextLayer l) f) =>
      widget.ctl.mutate(() => f(widget.layer), snapshot: false);

  Widget _swatches(int current, void Function(int) onPick) => SizedBox(
        height: 34,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final c in palette)
              GestureDetector(
                onTap: () => onPick(c),
                child: Container(
                  width: 30,
                  height: 30,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: Color(c),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: current == c ? brandPink : Colors.white24,
                        width: current == c ? 3 : 1),
                  ),
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l = widget.layer;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListenableBuilder(
        listenable: widget.ctl,
        builder: (context, _) => _Panel(
          title: 'Text',
          children: [
            TextField(
              controller: _text,
              autofocus: widget.isNew,
              minLines: 1,
              maxLines: 3,
              decoration: InputDecoration(
                filled: true,
                fillColor: surfaceColor,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                hintText: 'Type something…',
              ),
              onChanged: (v) => _set((l) => l.text = v),
            ),
            const _Label('Style'),
            Wrap(spacing: 8, children: [
              for (final s in textStyles)
                ChoiceChip(
                  label: Text(s[0].toUpperCase() + s.substring(1)),
                  selected: l.style == s,
                  onSelected: (_) => _set((l) {
                    l.style = s;
                    if (s == 'neon' && l.accent == 0xFF000000) l.accent = 0xFFFF4081;
                  }),
                ),
            ]),
            const _Label('Color'),
            _swatches(l.color, (c) => _set((l) => l.color = c)),
            if (l.style == 'outline' || l.style == 'box' || l.style == 'neon') ...[
              _Label(l.style == 'box'
                  ? 'Box color'
                  : l.style == 'neon'
                      ? 'Glow color'
                      : 'Outline color'),
              _swatches(l.accent, (c) => _set((l) => l.accent = c)),
            ],
            Row(children: [
              FilterChip(
                label: const Text('Bold'),
                selected: l.bold,
                onSelected: (v) => _set((l) => l.bold = v),
              ),
              const SizedBox(width: 8),
              FilterChip(
                label: const Text('Italic'),
                selected: l.italic,
                onSelected: (v) => _set((l) => l.italic = v),
              ),
            ]),
            _Label('Size', value: '${(l.size * 1000).round()}'),
            Slider(
              value: l.size.clamp(0.015, 0.4),
              min: 0.015,
              max: 0.4,
              onChanged: (v) => _set((l) => l.size = v),
            ),
            const _Label('Animation'),
            Wrap(spacing: 8, children: [
              for (final a in textAnimations)
                ChoiceChip(
                  label: Text(textAnimationNames[a]!),
                  selected: l.animation == a,
                  onSelected: (_) {
                    _set((l) => l.animation = a);
                    widget.ctl.seek(l.start);
                    widget.ctl.play();
                  },
                ),
            ]),
            const SizedBox(height: 6),
            const Text('Drag text on the preview to move it; pinch to resize and rotate.',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class StickerPicker extends StatelessWidget {
  const StickerPicker({super.key});

  @override
  Widget build(BuildContext context) => _Panel(title: 'Stickers', children: [
        GridView.count(
          crossAxisCount: 6,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final s in stickers)
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => Navigator.pop(context, s),
                child: Center(child: Text(s, style: const TextStyle(fontSize: 32))),
              ),
          ],
        ),
      ]);
}

// ---------------------------------------------------------------------------
// Music & beat sync
// ---------------------------------------------------------------------------

class MusicPanel extends StatefulWidget {
  const MusicPanel({super.key, required this.ctl, required this.onReplace});
  final EditorController ctl;
  final VoidCallback onReplace;

  @override
  State<MusicPanel> createState() => _MusicPanelState();
}

class _MusicPanelState extends State<MusicPanel> {
  bool _detecting = false;
  int _every = 1;

  EditorController get ctl => widget.ctl;

  Future<void> _detect(MusicTrack m) async {
    setState(() => _detecting = true);
    try {
      final beats = await BeatDetector.detect(m.path);
      ctl.mutate(() => m.beats = beats);
      if (mounted) toast(context, 'Found ${beats.length} beats');
    } catch (e) {
      if (mounted) toast(context, 'Beat detection failed: $e');
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final m = ctl.project.music;
        if (m == null) return const SizedBox(height: 80);
        final allMuted = ctl.project.clips.every((c) => c.volume == 0);
        return _Panel(
          title: 'Music & beats',
          children: [
            Row(children: [
              const Icon(Icons.music_note, color: Color(0xFF00BFA5)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
              Text(formatTime(m.sourceDuration),
                  style: const TextStyle(color: Colors.white54)),
            ]),
            _Label('Volume', value: '${(m.volume * 100).round()}%'),
            _EditSlider(ctl: ctl, value: m.volume, min: 0, max: 2, onChanged: (v) => m.volume = v),
            _Label('Start song at', value: formatTime(m.trimStart, tenths: true)),
            _EditSlider(
              ctl: ctl,
              value: m.trimStart,
              min: 0,
              max: math.max(0.1, m.sourceDuration - 1),
              onChanged: (v) => m.trimStart = v,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Fade out at the end'),
              value: m.fadeOut,
              onChanged: (v) => ctl.mutate(() => m.fadeOut = v),
            ),
            const Divider(),
            Row(children: [
              const Icon(Icons.graphic_eq, color: Color(0xFFFFEB3B)),
              const SizedBox(width: 6),
              Text('${m.beats.length} beats marked'),
              const Spacer(),
              if (m.beats.isNotEmpty)
                TextButton(
                  onPressed: () => ctl.mutate(() => m.beats = []),
                  child: const Text('Clear'),
                ),
            ]),
            const SizedBox(height: 6),
            _detecting
                ? const Row(children: [
                    SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    SizedBox(width: 10),
                    Text('Listening for the beat…'),
                  ])
                : OutlinedButton.icon(
                    icon: const Icon(Icons.auto_awesome),
                    label: const Text('Auto-detect beats'),
                    onPressed: () => _detect(m),
                  ),
            const Text('Or press TAP BEAT under the preview while the song plays.',
                style: TextStyle(color: Colors.white38, fontSize: 12)),
            const SizedBox(height: 12),
            const Text('Beat sync: cut clips on the beat',
                style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 1, label: Text('Every beat')),
                ButtonSegment(value: 2, label: Text('Every 2')),
                ButtonSegment(value: 4, label: Text('Every 4')),
              ],
              selected: {_every},
              onSelectionChanged: (s) => setState(() => _every = s.first),
            ),
            const SizedBox(height: 8),
            GradientButton(
              label: 'Sync clips to beats',
              icon: Icons.bolt,
              dense: true,
              onPressed: m.beats.isEmpty
                  ? null
                  : () {
                      final n = ctl.syncClipsToBeats(_every);
                      toast(context, n == 0 ? 'Nothing to sync' : 'Synced $n clips to the beat');
                    },
            ),
            const Divider(height: 28),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                icon: Icon(allMuted ? Icons.volume_up : Icons.volume_off),
                label: Text(allMuted ? 'Restore clip audio' : 'Mute clip audio'),
                onPressed: () => ctl.mutate(() {
                  for (final c in ctl.project.clips) {
                    c.volume = allMuted ? 1 : 0;
                  }
                }),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.swap_horiz),
                label: const Text('Replace'),
                onPressed: () {
                  Navigator.pop(context);
                  widget.onReplace();
                },
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.delete_outline),
                label: const Text('Remove'),
                onPressed: () {
                  ctl.setMusic(null);
                  Navigator.pop(context);
                },
              ),
            ]),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Canvas
// ---------------------------------------------------------------------------

class CanvasPanel extends StatelessWidget {
  const CanvasPanel({super.key, required this.ctl});
  final EditorController ctl;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final pr = ctl.project;
        return _Panel(title: 'Canvas', children: [
          const _Label('Format'),
          SizedBox(
            height: 82,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final r in ratios)
                  GestureDetector(
                    onTap: () => ctl.mutate(() => pr.ratio = r.id),
                    child: Container(
                      width: 78,
                      margin: const EdgeInsets.only(right: 8),
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: surfaceColor,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: pr.ratio == r.id ? brandPink : Colors.transparent,
                            width: 2),
                      ),
                      child: Column(children: [
                        Expanded(
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: r.value,
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.white70, width: 1.5),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(r.id, style: const TextStyle(fontSize: 12)),
                        Text(r.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 9, color: Colors.white54)),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
          const _Label('Background'),
          Wrap(spacing: 10, children: [
            for (final b in backgrounds)
              GestureDetector(
                onTap: () => ctl.mutate(() => pr.background = b),
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: backgroundColor(b),
                    gradient: b == 'blur'
                        ? const LinearGradient(colors: [Colors.white24, Colors.white10])
                        : null,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: pr.background == b ? brandPink : Colors.white24,
                        width: pr.background == b ? 3 : 1),
                  ),
                  child: b == 'blur' ? const Icon(Icons.blur_on, size: 22) : null,
                ),
              ),
          ]),
        ]);
      },
    );
  }
}
