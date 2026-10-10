import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/project.dart';
import '../screens/export_screen.dart';
import '../services/media_import.dart';
import '../widgets/brand.dart';
import 'editor_controller.dart';
import 'panels.dart';
import 'preview.dart';
import 'timeline.dart';

class EditorScreen extends StatefulWidget {
  const EditorScreen({super.key, required this.project});
  final Project project;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> with TickerProviderStateMixin {
  late final EditorController ctl = EditorController(widget.project);
  String? _busy;

  @override
  void initState() {
    super.initState();
    ctl.attach(this);
  }

  @override
  void dispose() {
    ctl.save();
    ctl.dispose();
    super.dispose();
  }

  Future<void> _withBusy(String label, Future<void> Function() job) async {
    setState(() => _busy = label);
    try {
      await job();
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // -- Actions ----------------------------------------------------------------

  Future<void> _addMedia() async {
    ctl.pause();
    final res = await FilePicker.pickFiles(type: FileType.media, allowMultiple: true);
    final paths = res?.files.map((f) => f.path).whereType<String>().toList() ?? [];
    if (paths.isEmpty) return;
    await _withBusy('Importing ${paths.length} item(s)…', () async {
      final clips = <MediaClip>[];
      for (final p in paths) {
        final c = await MediaImporter.importClip(p);
        if (c != null) clips.add(c);
      }
      ctl.addClips(clips);
      if (mounted && clips.length < paths.length) {
        toast(context, '${paths.length - clips.length} file(s) could not be imported');
      }
    });
  }

  Future<void> _addMusic() async {
    ctl.pause();
    final res = await FilePicker.pickFiles(type: FileType.audio);
    final path = res?.files.single.path;
    if (path == null) return;
    await _withBusy('Adding music…', () async {
      final m = await MediaImporter.importMusic(path);
      if (m == null) {
        if (mounted) toast(context, 'That file has no audio we can use');
        return;
      }
      ctl.setMusic(m);
    });
    if (mounted && ctl.project.music != null) _openMusic();
  }

  void _openMusic() => showPanel(context, MusicPanel(ctl: ctl, onReplace: _addMusic));

  Future<void> _addText() async {
    ctl.pause();
    final l = ctl.addText('Your text');
    await _editText(l, isNew: true);
  }

  Future<void> _editText(TextLayer l, {bool isNew = false}) async {
    ctl.pause();
    await showPanel(context, TextEditorPanel(ctl: ctl, layer: l, isNew: isNew),
        keyboard: true);
    if (isNew && l.text.trim().isEmpty) {
      ctl.mutate(() => ctl.project.texts.remove(l), snapshot: false);
    }
  }

  Future<void> _addSticker() async {
    ctl.pause();
    final s = await showPanel<String>(context, const StickerPicker());
    if (s == null) return;
    final l = ctl.addText(s, style: 'plain');
    ctl.mutate(() => l.size = 0.12, snapshot: false);
  }

  void _split() {
    if (!ctl.splitAtPlayhead()) {
      toast(context, 'Move the playhead inside a clip to split');
    }
  }

  Future<void> _export() async {
    ctl.pause();
    if (ctl.project.clips.isEmpty) {
      toast(context, 'Add a video or photo first');
      return;
    }
    await ctl.save();
    if (!mounted) return;
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => ExportScreen(project: ctl.project)));
  }

  Future<void> _rename() async {
    final c = TextEditingController(text: ctl.project.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Project name'),
        content: TextField(controller: c, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (name != null && name.isNotEmpty) ctl.mutate(() => ctl.project.name = name);
  }

  void _clipPanel(Widget Function(MediaClip c) build) {
    final c = ctl.selectedClip;
    if (c == null) return;
    ctl.pause();
    showPanel(context, build(c));
  }

  // -- UI ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): ctl.togglePlay,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): ctl.undo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): ctl.redo,
        const SingleActivator(LogicalKeyboardKey.keyS): _split,
        const SingleActivator(LogicalKeyboardKey.delete): ctl.deleteSelection,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(children: [
              Column(children: [
                _topBar(),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: PreviewCanvas(ctl: ctl, onEditText: _editText),
                  ),
                ),
                _transport(),
                TimelineView(
                  ctl: ctl,
                  onAddMedia: _addMedia,
                  onAddMusic: _addMusic,
                  onTransitionTap: (i) {
                    ctl.pause();
                    showPanel(context, TransitionPanel(ctl: ctl, index: i));
                  },
                ),
                _toolbar(),
              ]),
              if (_busy != null)
                Positioned.fill(
                  child: ColoredBox(
                    color: Colors.black54,
                    child: Center(
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const CircularProgressIndicator(),
                            const SizedBox(width: 16),
                            Text(_busy!),
                          ]),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 10, 0),
        child: Row(children: [
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.maybePop(context),
          ),
          Expanded(
            child: GestureDetector(
              onTap: _rename,
              child: Text(ctl.project.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(Icons.undo),
            onPressed: ctl.canUndo ? ctl.undo : null,
          ),
          IconButton(
            tooltip: 'Redo',
            icon: const Icon(Icons.redo),
            onPressed: ctl.canRedo ? ctl.redo : null,
          ),
          const SizedBox(width: 4),
          GradientButton(label: 'Export', icon: Icons.upload, dense: true, onPressed: _export),
        ]),
      ),
    );
  }

  Widget _transport() {
    return ListenableBuilder(
      listenable: Listenable.merge([ctl, ctl.time]),
      builder: (context, _) {
        final hasMusic = ctl.project.music != null;
        return SizedBox(
          height: 46,
          child: Row(children: [
            const SizedBox(width: 12),
            Text(
              '${formatTime(ctl.time.value, tenths: true)} / ${formatTime(ctl.duration, tenths: true)}',
              style: const TextStyle(
                  fontSize: 12, color: Colors.white70, fontFeatures: [FontFeature.tabularFigures()]),
            ),
            const Spacer(),
            IconButton(
              iconSize: 34,
              icon: Icon(ctl.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
              onPressed: ctl.togglePlay,
            ),
            const Spacer(),
            if (hasMusic)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: _TapBeatButton(onTap: ctl.tapBeat, active: ctl.playing),
              )
            else
              const SizedBox(width: 92),
          ]),
        );
      },
    );
  }

  Widget _toolbar() {
    return ListenableBuilder(
      listenable: ctl,
      builder: (context, _) {
        final List<_Tool> tools;
        final clip = ctl.selectedClip;
        final text = ctl.selectedText;
        if (clip != null) {
          final i = ctl.selectedClipIndex;
          tools = [
            _Tool(Icons.content_cut, 'Split', _split),
            _Tool(Icons.straighten, clip.isVideo ? 'Trim' : 'Duration',
                () => _clipPanel((c) => TrimPanel(ctl: ctl, clip: c))),
            if (clip.isVideo)
              _Tool(Icons.speed, 'Speed', () => _clipPanel((c) => SpeedPanel(ctl: ctl, clip: c))),
            if (clip.isVideo)
              _Tool(Icons.volume_up, 'Volume',
                  () => _clipPanel((c) => VolumePanel(ctl: ctl, clip: c))),
            _Tool(Icons.auto_awesome, 'Effects',
                () => _clipPanel((c) => EffectPanel(ctl: ctl, clip: c))),
            _Tool(Icons.filter_vintage, 'Filters',
                () => _clipPanel((c) => FilterPanel(ctl: ctl, clip: c))),
            _Tool(Icons.tune, 'Adjust', () => _clipPanel((c) => AdjustPanel(ctl: ctl, clip: c))),
            _Tool(Icons.diamond_outlined, 'Motion',
                () => _clipPanel((c) => MotionPanel(ctl: ctl, clip: c))),
            _Tool(Icons.copy, 'Duplicate', ctl.duplicateSelection),
            _Tool(Icons.chevron_left, 'Move', i > 0 ? () => ctl.moveSelectedClip(-1) : null),
            _Tool(Icons.chevron_right, 'Move',
                i < ctl.project.clips.length - 1 ? () => ctl.moveSelectedClip(1) : null),
            _Tool(Icons.delete_outline, 'Delete', ctl.deleteSelection),
          ];
        } else if (text != null) {
          tools = [
            _Tool(Icons.edit, 'Edit', () => _editText(text)),
            _Tool(Icons.copy, 'Duplicate', ctl.duplicateSelection),
            _Tool(Icons.delete_outline, 'Delete', ctl.deleteSelection),
          ];
        } else if (ctl.musicSelected) {
          tools = [
            _Tool(Icons.graphic_eq, 'Beats', _openMusic),
            _Tool(Icons.swap_horiz, 'Replace', _addMusic),
            _Tool(Icons.delete_outline, 'Delete', ctl.deleteSelection),
          ];
        } else {
          tools = [
            _Tool(Icons.add_photo_alternate_outlined, 'Media', _addMedia),
            _Tool(Icons.text_fields, 'Text', _addText),
            _Tool(Icons.emoji_emotions_outlined, 'Stickers', _addSticker),
            _Tool(Icons.music_note_outlined, 'Music',
                ctl.project.music == null ? _addMusic : _openMusic),
            _Tool(Icons.content_cut, 'Split', ctl.project.clips.isEmpty ? null : _split),
            _Tool(Icons.aspect_ratio, 'Canvas',
                () => showPanel(context, CanvasPanel(ctl: ctl))),
          ];
        }
        return Container(
          height: 74,
          decoration: const BoxDecoration(
            color: panelColor,
            border: Border(top: BorderSide(color: Colors.white10)),
          ),
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: [
              if (clip != null || text != null || ctl.musicSelected)
                _ToolButton(
                  tool: _Tool(Icons.arrow_back, 'Back', () => ctl.select(null)),
                  muted: true,
                ),
              for (final t in tools) _ToolButton(tool: t),
            ],
          ),
        );
      },
    );
  }
}

class _Tool {
  const _Tool(this.icon, this.label, this.onTap);
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({required this.tool, this.muted = false});
  final _Tool tool;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final enabled = tool.onTap != null;
    return InkWell(
      onTap: tool.onTap,
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        width: 66,
        child: Opacity(
          opacity: enabled ? 1 : 0.35,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(tool.icon, size: 24, color: muted ? Colors.white54 : Colors.white),
            const SizedBox(height: 5),
            Text(tool.label,
                style: TextStyle(fontSize: 11, color: muted ? Colors.white54 : Colors.white)),
          ]),
        ),
      ),
    );
  }
}

class _TapBeatButton extends StatefulWidget {
  const _TapBeatButton({required this.onTap, required this.active});
  final VoidCallback onTap;
  final bool active;

  @override
  State<_TapBeatButton> createState() => _TapBeatButtonState();
}

class _TapBeatButtonState extends State<_TapBeatButton> {
  bool _flash = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) {
        widget.onTap();
        setState(() => _flash = true);
        Future.delayed(const Duration(milliseconds: 120), () {
          if (mounted) setState(() => _flash = false);
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: _flash ? const Color(0xFFFFEB3B) : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
              color: widget.active ? const Color(0xFFFFEB3B) : Colors.white24, width: 1.5),
        ),
        child: Text('TAP BEAT',
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: _flash ? Colors.black : const Color(0xFFFFEB3B))),
      ),
    );
  }
}
