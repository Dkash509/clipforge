import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../editor/timeline.dart' show formatTime;
import '../models/catalog.dart';
import '../models/project.dart';
import '../services/export_graph.dart';
import '../services/exporter.dart';
import '../widgets/brand.dart';

enum _Phase { settings, exporting, done, failed }

class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key, required this.project});
  final Project project;

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen> {
  int _res = 1080;
  int _fps = 30;
  int _crf = 20;
  _Phase _phase = _Phase.settings;
  double _progress = 0;
  String? _output;
  String _log = '';
  VideoPlayerController? _player;
  bool _saved = false;

  @override
  void dispose() {
    _player?.dispose();
    WakelockPlus.disable();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _phase = _Phase.exporting;
      _progress = 0;
    });
    WakelockPlus.enable();
    final r = await Exporter.export(
      widget.project,
      ExportSettings(shortSide: _res, fps: _fps, crf: _crf),
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
    );
    WakelockPlus.disable();
    if (!mounted) return;
    if (r.ok) {
      final player = VideoPlayerController.file(File(r.path!));
      await player.initialize();
      await player.setLooping(true);
      await player.play();
      if (!mounted) {
        player.dispose();
        return;
      }
      setState(() {
        _output = r.path;
        _player = player;
        _phase = _Phase.done;
      });
    } else if (r.cancelled) {
      setState(() => _phase = _Phase.settings);
    } else {
      setState(() {
        _log = r.log;
        _phase = _Phase.failed;
      });
    }
  }

  Future<void> _saveToGallery() async {
    try {
      if (!await Gal.hasAccess(toAlbum: true)) {
        await Gal.requestAccess(toAlbum: true);
      }
      await Gal.putVideo(_output!, album: 'ClipForge');
      setState(() => _saved = true);
      if (mounted) toast(context, 'Saved to your gallery');
    } on GalException catch (e) {
      if (mounted) toast(context, 'Could not save: ${e.type.message}');
    }
  }

  Future<void> _share() async {
    final box = context.findRenderObject() as RenderBox?;
    await SharePlus.instance.share(ShareParams(
      files: [XFile(_output!, mimeType: 'video/mp4')],
      sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _phase != _Phase.exporting,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Export'),
          automaticallyImplyLeading: _phase != _Phase.exporting,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: switch (_phase) {
                _Phase.settings => _settings(),
                _Phase.exporting => _exporting(),
                _Phase.done => _done(),
                _Phase.failed => _failed(),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> chips) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ]),
      );

  Widget _settings() {
    final (w, h) = outputSize(widget.project.ratio, _res);
    final secs = widget.project.duration;
    final mb = (w * h * _fps * secs * (_crf <= 18 ? 0.16 : _crf <= 21 ? 0.1 : 0.06)) / 8 / 1e6;
    return ListView(padding: const EdgeInsets.all(20), children: [
      _section('Resolution', [
        for (final r in [480, 720, 1080, 1440])
          ChoiceChip(
            label: Text(r == 1440 ? '2K' : '${r}p'),
            selected: _res == r,
            onSelected: (_) => setState(() => _res = r),
          ),
      ]),
      _section('Frame rate', [
        for (final f in [24, 30, 60])
          ChoiceChip(
            label: Text('$f fps'),
            selected: _fps == f,
            onSelected: (_) => setState(() => _fps = f),
          ),
      ]),
      _section('Quality', [
        for (final (crf, name) in const [(17, 'High'), (20, 'Recommended'), (25, 'Smaller file')])
          ChoiceChip(
            label: Text(name),
            selected: _crf == crf,
            onSelected: (_) => setState(() => _crf = crf),
          ),
      ]),
      Card(
        child: ListTile(
          leading: const Icon(Icons.movie_outlined),
          title: Text('$w × $h · ${formatTime(secs, tenths: true)}'),
          subtitle: Text('MP4 (H.264 + AAC) · about ${mb.toStringAsFixed(mb < 10 ? 1 : 0)} MB'),
        ),
      ),
      const SizedBox(height: 24),
      Center(child: GradientButton(label: 'Export video', icon: Icons.upload, onPressed: _start)),
    ]);
  }

  Widget _exporting() => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          SizedBox(
            width: 140,
            height: 140,
            child: Stack(fit: StackFit.expand, children: [
              CircularProgressIndicator(
                value: _progress == 0 ? null : _progress,
                strokeWidth: 8,
                color: brandPink,
                backgroundColor: Colors.white10,
              ),
              Center(
                child: Text('${(_progress * 100).round()}%',
                    style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
          const SizedBox(height: 24),
          const Text('Rendering your video…'),
          const SizedBox(height: 4),
          const Text('Keep the app open until it finishes.',
              style: TextStyle(color: Colors.white54, fontSize: 12)),
          const SizedBox(height: 24),
          TextButton(onPressed: Exporter.cancel, child: const Text('Cancel')),
        ]),
      );

  Widget _done() {
    final p = _player!;
    return ListView(padding: const EdgeInsets.all(20), children: [
      // Center loosens the ListView's tight width so the player keeps the
      // video's aspect ratio inside the height limit.
      SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.5,
        child: Center(
          child: AspectRatio(
            aspectRatio: p.value.aspectRatio,
            child: ClipRRect(borderRadius: BorderRadius.circular(12), child: VideoPlayer(p)),
          ),
        ),
      ),
      const SizedBox(height: 20),
      Row(children: [
        Expanded(
          child: FilledButton.icon(
            icon: Icon(_saved ? Icons.check : Icons.download),
            label: Text(_saved ? 'Saved' : 'Save to gallery'),
            onPressed: _saved ? null : _saveToGallery,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            icon: const Icon(Icons.share),
            label: const Text('Share'),
            onPressed: _share,
          ),
        ),
      ]),
      const SizedBox(height: 12),
      SelectableText(_output!, style: const TextStyle(color: Colors.white38, fontSize: 11)),
      const SizedBox(height: 12),
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back to editing')),
    ]);
  }

  Widget _failed() => ListView(padding: const EdgeInsets.all(20), children: [
        const Icon(Icons.error_outline, size: 48, color: Colors.redAccent),
        const SizedBox(height: 12),
        const Text('Export failed', textAlign: TextAlign.center, style: TextStyle(fontSize: 18)),
        const SizedBox(height: 12),
        Container(
          height: 260,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: surfaceColor, borderRadius: BorderRadius.circular(8)),
          child: SingleChildScrollView(
            reverse: true,
            child: SelectableText(_log,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 10)),
          ),
        ),
        const SizedBox(height: 12),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          TextButton.icon(
            icon: const Icon(Icons.copy),
            label: const Text('Copy log'),
            onPressed: () => Clipboard.setData(ClipboardData(text: _log)),
          ),
          TextButton(
              onPressed: () => setState(() => _phase = _Phase.settings),
              child: const Text('Try again')),
        ]),
      ]);
}
