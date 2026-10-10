import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../editor/editor_screen.dart';
import '../editor/timeline.dart' show formatTime;
import '../models/project.dart';
import '../services/media_import.dart';
import '../services/storage.dart';
import '../widgets/brand.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<Project>? _projects;
  String? _busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await Storage.listProjects();
    if (mounted) setState(() => _projects = list);
  }

  Future<void> _open(Project p) async {
    await Navigator.push(
        context, MaterialPageRoute(builder: (_) => EditorScreen(project: p)));
    _load();
  }

  Future<void> _newProject() async {
    final res = await FilePicker.pickFiles(type: FileType.media, allowMultiple: true);
    final paths = res?.files.map((f) => f.path).whereType<String>().toList() ?? [];
    if (paths.isEmpty) return;
    setState(() => _busy = 'Importing ${paths.length} item(s)…');
    final project = Project(name: 'Project ${(_projects?.length ?? 0) + 1}');
    try {
      for (var i = 0; i < paths.length; i++) {
        setState(() => _busy = 'Importing ${i + 1} of ${paths.length}…');
        final c = await MediaImporter.importClip(paths[i]);
        if (c != null) project.clips.add(c);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    if (project.clips.isEmpty) {
      if (mounted) toast(context, 'Those files could not be opened');
      return;
    }
    await Storage.save(project);
    if (mounted) await _open(project);
  }

  Future<void> _menu(Project p) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: panelColor,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(ctx, 'rename')),
          ListTile(
              leading: const Icon(Icons.copy),
              title: const Text('Duplicate'),
              onTap: () => Navigator.pop(ctx, 'duplicate')),
          ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
              onTap: () => Navigator.pop(ctx, 'delete')),
        ]),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'rename':
        final c = TextEditingController(text: p.name);
        final name = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Rename project'),
            content: TextField(controller: c, autofocus: true),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, c.text.trim()),
                  child: const Text('Save')),
            ],
          ),
        );
        if (name != null && name.isNotEmpty) {
          p.name = name;
          await Storage.save(p);
        }
      case 'duplicate':
        final copy = Project.fromJson(p.toJson()..remove('id'))..name = '${p.name} copy';
        await Storage.save(copy);
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Delete project?'),
            content: Text('"${p.name}" will be removed. Your original videos are not affected.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Delete', style: TextStyle(color: Colors.redAccent))),
            ],
          ),
        );
        if (ok == true) await Storage.delete(p);
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final projects = _projects;
    final width = MediaQuery.sizeOf(context).width;
    final columns = width > 1100 ? 5 : width > 800 ? 4 : width > 520 ? 3 : 2;
    return Scaffold(
      body: Stack(children: [
        CustomScrollView(slivers: [
          SliverAppBar(
            pinned: true,
            title: const GradientText('ClipForge',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: _NewProjectCard(onTap: _newProject),
            ),
          ),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                _Feature(Icons.graphic_eq, 'Beat sync'),
                _Feature(Icons.diamond_outlined, 'Keyframes'),
                _Feature(Icons.auto_awesome, 'Effects'),
                _Feature(Icons.compare_arrows, 'Transitions'),
                _Feature(Icons.text_fields, 'Animated text'),
                _Feature(Icons.filter_vintage, 'Filters'),
              ]),
            ),
          ),
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 20, 16, 10),
              child: Text('Projects',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
          ),
          if (projects == null)
            const SliverToBoxAdapter(
                child: Center(child: Padding(
                    padding: EdgeInsets.all(32), child: CircularProgressIndicator())))
          else if (projects.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text('No projects yet. Tap New project to start editing.',
                    textAlign: TextAlign.center, style: TextStyle(color: Colors.white54)),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverGrid.count(
                crossAxisCount: columns,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: 0.72,
                children: [
                  for (final p in projects)
                    _ProjectCard(project: p, onTap: () => _open(p), onMenu: () => _menu(p)),
                ],
              ),
            ),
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
    );
  }
}

class _NewProjectCard extends StatelessWidget {
  const _NewProjectCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: brandGradient,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 22, vertical: 26),
            child: Row(children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: Colors.white,
                child: Icon(Icons.add, color: brandPink, size: 32),
              ),
              SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('New project',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  SizedBox(height: 2),
                  Text('Pick videos and photos to start an edit',
                      style: TextStyle(color: Colors.white70)),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature(this.icon, this.label);
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: surfaceColor,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: brandPink),
          const SizedBox(width: 5),
          Text(label, style: const TextStyle(fontSize: 12)),
        ]),
      );
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({required this.project, required this.onTap, required this.onMenu});
  final Project project;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final cover = project.coverPath;
    return InkWell(
      onTap: onTap,
      onLongPress: onMenu,
      borderRadius: BorderRadius.circular(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(fit: StackFit.expand, children: [
              if (cover != null)
                Image.file(File(cover),
                    fit: BoxFit.cover,
                    cacheWidth: 400,
                    errorBuilder: (_, __, ___) => const SizedBox())
              else
                const Icon(Icons.movie, size: 40, color: Colors.white24),
              Positioned(
                right: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(formatTime(project.duration),
                      style: const TextStyle(fontSize: 11)),
                ),
              ),
              Positioned(
                right: 0,
                top: 0,
                child: IconButton(
                  icon: const Icon(Icons.more_vert, size: 20),
                  onPressed: onMenu,
                ),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        Text(project.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        Text('${project.clips.length} clips · ${project.ratio}',
            style: const TextStyle(fontSize: 11, color: Colors.white54)),
      ]),
    );
  }
}
