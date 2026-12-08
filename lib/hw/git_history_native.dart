// Project history as git, in the project's own folder (a .git beside the sketch files). RoboCore writes git's files
// itself (git_objects.dart), so nobody needs git installed, and git, GitHub Desktop or VS Code see a normal repository:
// one commit per checkpoint on the branch main.
// A folder that already has a git repository RoboCore didn't make (or sits inside one) is left alone: its history is
// kept in the app instead.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../state/history.dart';
import '../state/models.dart';
import '../state/project_folder.dart';
import 'git_objects.dart';
import 'sketchbook_native.dart';

/// The project's history in its folder, or null (no folder for it yet, or git there belongs to someone else).
Future<HistoryStore?> gitHistoryFor(ProjectFolder? folder, Project p) async {
  if (folder is! FolderStore) return null;
  final dir = await folder.dirOf(p.id);
  return dir == null ? null : GitHistory.open(dir, stopAt: folder.path);
}

/// The trailer RoboCore puts in its commit messages: which kind of checkpoint it is.
const _trailer = 'RoboCore-Checkpoint';
const _email = 'robocore@localhost';

/// The marker in .git/config that says RoboCore made this repository.
const _marker = '[robocore]';

class GitHistory implements HistoryStore {
  GitHistory(this.dir);

  /// The project's folder.
  final String dir;
  String get _git => '$dir/.git';

  /// One thing at a time per folder: checkpoints can be saved while the list is read.
  static final _queues = <String, Future<void>>{};

  Future<T> _serial<T>(Future<T> Function() f) {
    final next = (_queues[dir] ?? Future<void>.value()).then((_) => f());
    _queues[dir] = next.then((_) {}, onError: (_) {});
    return next;
  }

  /// A history in [dir]: RoboCore's own .git there, or a new one when the first checkpoint is saved. Null when the
  /// folder holds a repository RoboCore didn't make, or is inside one (up to the projects folder [stopAt] and the
  /// folders above it that can be seen).
  static Future<GitHistory?> open(String dir, {String? stopAt}) async {
    try {
      final type = await FileSystemEntity.type('$dir/.git');
      if (type == FileSystemEntityType.file) return null; // a git worktree or submodule
      if (type == FileSystemEntityType.directory) {
        final cfg = File('$dir/.git/config');
        return await cfg.exists() && (await cfg.readAsString()).contains(_marker) ? GitHistory(dir) : null;
      }
      // Inside someone's repository: a .git here would turn the project into a repository inside theirs.
      var up = Directory(dir).parent;
      for (var i = 0; i < 40 && up.path != up.parent.path; i++, up = up.parent) {
        try {
          if (await FileSystemEntity.type('${up.path}/.git') != FileSystemEntityType.notFound) return null;
        } catch (_) {
          break; // a folder the app may not look into (the Mac's sandbox)
        }
      }
      return GitHistory(dir);
    } catch (e) {
      debugPrint('RoboCore: no git history in $dir: $e');
      return null;
    }
  }

  // ---------- reading ----------
  Future<({String type, Uint8List body})?> _read(String id) async {
    if (!RegExp(r'^[0-9a-f]{40}$').hasMatch(id)) return null;
    final f = File('$_git/objects/${id.substring(0, 2)}/${id.substring(2)}');
    if (!await f.exists()) return null; // packed by git gc: not read here
    try {
      return parseObject(Uint8List.fromList(zlib.decode(await f.readAsBytes())));
    } catch (_) {
      return null;
    }
  }

  /// The file HEAD points to (refs/heads/main), or HEAD itself when it holds a commit.
  Future<String> _headRef() async {
    try {
      final h = (await File('$_git/HEAD').readAsString()).trim();
      if (h.startsWith('ref: ')) return h.substring(5).trim();
    } catch (_) {}
    return 'HEAD';
  }

  Future<String?> _head() async {
    final ref = await _headRef();
    final f = File('$_git/$ref');
    if (await f.exists()) {
      final id = (await f.readAsString()).trim();
      if (RegExp(r'^[0-9a-f]{40}$').hasMatch(id)) return id;
      return null;
    }
    final packed = File('$_git/packed-refs');
    if (await packed.exists()) {
      for (final line in await packed.readAsLines()) {
        final parts = line.split(' ');
        if (parts.length == 2 && parts[1] == ref) return parts[0];
      }
    }
    return null;
  }

  Future<Map<String, String>?> _filesOfCommit(String id) async {
    final o = await _read(id);
    if (o == null || o.type != 'commit') return null;
    final c = parseCommit(o.body);
    if (c == null) return null;
    final t = await _read(c.tree);
    if (t == null || t.type != 'tree') return null;
    final out = <String, String>{};
    for (final e in parseTree(t.body)) {
      if (!e.mode.startsWith('100')) continue; // folders and links: not part of a project
      final b = await _read(e.id);
      if (b == null || b.type != 'blob') return null;
      out[e.name] = utf8.decode(b.body, allowMalformed: true);
    }
    return out;
  }

  static Checkpoint _checkpoint(String id, GitCommit c) {
    final lines = c.message.split('\n');
    final kind = RegExp('^$_trailer: *([a-z]+) *\$', multiLine: true).firstMatch(c.message)?[1] ?? 'git';
    final title = lines.first.trim();
    return Checkpoint(id: id, time: c.time, kind: kind, title: title.isEmpty ? '(no message)' : title);
  }

  @override
  Future<List<Checkpoint>> list() => _serial(() async {
        if (!await Directory(_git).exists()) return const <Checkpoint>[];
        final out = <Checkpoint>[];
        var id = await _head();
        while (id != null && out.length < 200) {
          final o = await _read(id);
          if (o == null || o.type != 'commit') break;
          final c = parseCommit(o.body);
          if (c == null) break;
          out.add(_checkpoint(id, c));
          id = c.parents.isEmpty ? null : c.parents.first;
        }
        return out;
      });

  @override
  Future<Map<String, String>?> files(Checkpoint c) => _serial(() => _filesOfCommit(c.id));

  // ---------- writing ----------
  Future<void> _init() async {
    if (!await Directory(dir).exists()) throw FileSystemException('The project folder is not there', dir);
    if (await File('$_git/HEAD').exists()) return;
    final git = Directory(_git);
    await git.create();
    for (final d in ['objects', 'refs', 'refs/heads', 'refs/tags', 'info']) {
      await Directory('$_git/$d').create();
    }
    final caseless = Platform.isMacOS || Platform.isWindows;
    await File('$_git/config').writeAsString([
      '[core]',
      '\trepositoryformatversion = 0',
      '\tfilemode = false',
      '\tbare = false',
      if (caseless) '\tignorecase = true',
      if (Platform.isMacOS) '\tprecomposeunicode = true',
      _marker,
      '\thistory = true',
      '',
    ].join('\n'));
    await File('$_git/description').writeAsString('RoboCore project history: one commit per checkpoint.\n');
    await File('$_git/HEAD').writeAsString('ref: refs/heads/main\n'); // last: it is what says the repository is there
    if (Platform.isWindows) {
      // Hidden in File Explorer, as git itself does.
      try {
        await Process.run('attrib', ['+h', git.path.replaceAll('/', '\\')]);
      } catch (_) {}
    }
  }

  Future<void> _put(({String id, Uint8List raw}) o) async {
    final sub = Directory('$_git/objects/${o.id.substring(0, 2)}');
    final f = File('${sub.path}/${o.id.substring(2)}');
    if (await f.exists()) return;
    await sub.create();
    final tmp = File('${f.path}.tmp$pid');
    await tmp.writeAsBytes(zlib.encode(o.raw), flush: true);
    await tmp.rename(f.path);
  }

  Future<void> _writeFile(String path, List<int> bytes) async {
    final tmp = File('$path.tmp$pid');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(path);
  }

  @override
  Future<Checkpoint?> save(Map<String, String> files,
          {required String kind, required String title, String author = '', bool force = false}) =>
      _serial(() async {
        // Only what the folder holds: the sketch files and the hidden file (as FolderStore writes them).
        files = {
          for (final e in files.entries)
            if (e.key == kProjectMetaFile || isSketchFile(e.key)) e.key: e.value
        };
        await _init();
        final head = await _head();
        if (!force && head != null) {
          final prev = await _filesOfCommit(head);
          if (prev != null && sameSnapshot(prev, files)) return null;
        }
        final blobs = <String, String>{};
        final index = <String, ({String id, int size})>{};
        for (final e in files.entries) {
          final bytes = utf8.encode(e.value);
          final b = gitObject('blob', bytes);
          await _put(b);
          blobs[e.key] = b.id;
          index[e.key] = (id: b.id, size: bytes.length);
        }
        final tree = gitObject('tree', treeBody(blobs));
        await _put(tree);
        final now = DateTime.now();
        final t = cleanTitle(title);
        final commit = gitObject(
          'commit',
          commitBody(
            tree: tree.id,
            parent: head,
            author: gitSignature(author, _email, now),
            committer: gitSignature('RoboCore IDE', _email, now),
            message: '${t.isEmpty ? 'Checkpoint' : t}\n\n$_trailer: $kind\n',
          ),
        );
        await _put(commit);
        final ref = await _headRef();
        await _writeFile('$_git/$ref', utf8.encode('${commit.id}\n'));
        // The index says the folder's files are the ones just saved, so git sees nothing changed.
        await _writeFile('$_git/index', indexBody(index));
        return Checkpoint(id: commit.id, time: now, kind: kind, title: t.isEmpty ? 'Checkpoint' : t);
      });
}
