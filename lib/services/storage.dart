import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/project.dart';

/// On-disk layout:
///   documents/ClipForge/projects/{id}.json
///   documents/ClipForge/media/      imported copies (mobile) + normalised photos
///   documents/ClipForge/thumbs/     timeline thumbnails
///   documents/ClipForge/exports/    rendered videos
class Storage {
  static Directory? _root;

  static Future<Directory> root() async {
    if (_root != null) return _root!;
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'ClipForge'));
    await dir.create(recursive: true);
    return _root = dir;
  }

  static Future<Directory> _sub(String name) async {
    final d = Directory(p.join((await root()).path, name));
    await d.create(recursive: true);
    return d;
  }

  static Future<Directory> projectsDir() => _sub('projects');
  static Future<Directory> mediaDir() => _sub('media');
  static Future<Directory> thumbsDir() => _sub('thumbs');
  static Future<Directory> exportsDir() => _sub('exports');

  static Future<Directory> tempDir() async {
    final t = await getTemporaryDirectory();
    final d = Directory(p.join(t.path, 'clipforge'));
    await d.create(recursive: true);
    return d;
  }

  static Future<List<Project>> listProjects() async {
    final dir = await projectsDir();
    final out = <Project>[];
    await for (final f in dir.list()) {
      if (f is File && f.path.endsWith('.json')) {
        try {
          out.add(Project.decode(await f.readAsString()));
        } catch (_) {
          // Skip unreadable project files rather than failing the whole list.
        }
      }
    }
    out.sort((a, b) => b.updated.compareTo(a.updated));
    return out;
  }

  static Future<void> save(Project project) async {
    project.updated = DateTime.now();
    final dir = await projectsDir();
    final file = File(p.join(dir.path, '${project.id}.json'));
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(project.toJson()), flush: true);
    if (await file.exists()) await file.delete();
    await tmp.rename(file.path);
  }

  static Future<void> delete(Project project) async {
    final dir = await projectsDir();
    final file = File(p.join(dir.path, '${project.id}.json'));
    if (await file.exists()) await file.delete();
    await collectGarbage();
  }

  /// Removes imported media and thumbnails no project references any more.
  static Future<void> collectGarbage() async {
    final projects = await listProjects();
    final used = <String>{};
    for (final pr in projects) {
      for (final c in pr.clips) {
        used.add(p.normalize(c.path));
        used.addAll(c.thumbs.map(p.normalize));
      }
      if (pr.music != null) used.add(p.normalize(pr.music!.path));
    }
    for (final dir in [await mediaDir(), await thumbsDir()]) {
      await for (final f in dir.list(recursive: true)) {
        if (f is File && !used.contains(p.normalize(f.path))) {
          try {
            await f.delete();
          } catch (_) {}
        }
      }
    }
  }
}
