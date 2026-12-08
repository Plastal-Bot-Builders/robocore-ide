// Project history: checkpoints of a project, saved by themselves each time an Upload works, or by the user with a
// note, which can be compared with the project as it is now and gone back to.
// On the desktop apps with a projects folder they are a real git history in the project's own folder
// (lib/hw/git_history_native.dart), which GitHub Desktop, VS Code or git can open. Everywhere else (the web app, or no
// folder) the newest few are kept in the app's storage ([PrefsHistory]).
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';
import 'project_folder.dart';

/// One saved state of a project.
class Checkpoint {
  const Checkpoint({required this.id, required this.time, required this.kind, required this.title});

  /// The git commit, or the stored entry's id.
  final String id;
  final DateTime time;

  /// upload (an Upload that worked), manual (Save checkpoint), before (the project just before going back),
  /// restore (after going back), or git (made outside RoboCore, e.g. in GitHub Desktop).
  final String kind;

  /// What the list shows: "Uploaded", the user's note, "Went back to Today, 10:42" …
  final String title;
}

/// Where a project's checkpoints are kept.
abstract class HistoryStore {
  /// Newest first.
  Future<List<Checkpoint>> list();

  /// Saves [files] (a [snapshotOf]) as a checkpoint. Unless [force], nothing is saved when they are the same as the
  /// newest checkpoint: then the answer is null.
  Future<Checkpoint?> save(Map<String, String> files,
      {required String kind, required String title, String author = '', bool force = false});

  /// The checkpoint's files (name → text), or null when it can't be read.
  Future<Map<String, String>?> files(Checkpoint c);
}

/// A project as a checkpoint holds it: its files, and its hidden file ([kProjectMetaFile]) with the blocks, the
/// board and the settings, exactly as the projects folder keeps them.
Map<String, String> snapshotOf(Project p) => {
      for (final f in p.files) f.name: f.content,
      kProjectMetaFile: projectMeta(p),
    };

/// The same project: the same files and the same hidden file, apart from when it was saved and which view was open.
bool sameSnapshot(Map<String, String> a, Map<String, String> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    final o = b[e.key];
    if (o == null) return false;
    if (e.key == kProjectMetaFile ? _metaKey(e.value) != _metaKey(o) : e.value != o) return false;
  }
  return true;
}

String _metaKey(String meta) {
  try {
    final j = (jsonDecode(meta) as Map)
      ..remove('updated')
      ..remove('mode');
    return jsonEncode(j);
  } catch (_) {
    return meta;
  }
}

/// The project a checkpoint holds, as the project [now] (it keeps its id). A checkpoint without the hidden file (made
/// outside RoboCore) brings back only the code.
Project projectFromSnapshot(Map<String, String> files, Project now) {
  final meta = files[kProjectMetaFile];
  final code = {
    for (final e in files.entries)
      if (e.key != kProjectMetaFile) e.key: e.value
  };
  final Project p;
  if (meta != null) {
    p = projectFromMeta(meta, code);
  } else {
    if (code.isEmpty) throw const FormatException('no files');
    p = now.copy();
    final main = code.containsKey(now.files.first.name) ? now.files.first.name : (code.keys.toList()..sort()).first;
    p.files = [
      ProjectFile(main, code[main]!),
      for (final n in code.keys.where((n) => n != main).toList()..sort()) ProjectFile(n, code[n]!),
    ];
    p.codeEdited = true;
  }
  p.id = now.id;
  p.updated = DateTime.now().millisecondsSinceEpoch;
  return p;
}

/// A checkpoint title as the user wrote it: one line, not too long.
String cleanTitle(String s) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > 80 ? '${t.substring(0, 79)}…' : t;
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// "Today, 10:42", "Yesterday, 16:05", "Mon 7 Dec, 16:05", or "7 Dec 2025, 16:05" for another year.
String whenLabel(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final l = t.toLocal();
  final hm = '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
  final day = DateTime(l.year, l.month, l.day);
  final today = DateTime(n.year, n.month, n.day);
  final ago = today.difference(day).inDays;
  if (ago == 0) return 'Today, $hm';
  if (ago == 1) return 'Yesterday, $hm';
  if (l.year == n.year) return '${_days[l.weekday - 1]} ${l.day} ${_months[l.month - 1]}, $hm';
  return '${l.day} ${_months[l.month - 1]} ${l.year}, $hm';
}

/// Checkpoints kept in the app's storage (the web app, or no projects folder): the newest [maxCount], within
/// [maxChars] of text per project, so the browser's storage doesn't fill up.
class PrefsHistory implements HistoryStore {
  PrefsHistory(this._prefs, this.projectId);

  final SharedPreferences? _prefs;
  final String projectId;

  static const maxCount = 20;
  static const maxChars = 200000;

  /// Where they go when there is no storage (some tests).
  static final _memory = <String, String>{};

  static String keyFor(String projectId) => 'rc-history-$projectId';
  String get _key => keyFor(projectId);

  List<Map<String, dynamic>> _read() {
    final raw = _prefs == null ? _memory[_key] : _prefs.getString(_key);
    if (raw == null) return [];
    try {
      return [for (final e in jsonDecode(raw) as List) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  static Checkpoint _checkpoint(Map<String, dynamic> e) => Checkpoint(
        id: '${e['id']}',
        time: DateTime.fromMillisecondsSinceEpoch((e['t'] as num?)?.toInt() ?? 0),
        kind: '${e['kind'] ?? 'manual'}',
        title: '${e['title'] ?? ''}',
      );

  static Map<String, String>? _filesOf(Map<String, dynamic> e) {
    final f = e['files'];
    if (f is! Map) return null;
    return {for (final x in f.entries) '${x.key}': '${x.value}'};
  }

  @override
  Future<List<Checkpoint>> list() async => [for (final e in _read()) _checkpoint(e)];

  @override
  Future<Map<String, String>?> files(Checkpoint c) async {
    for (final e in _read()) {
      if ('${e['id']}' == c.id) return _filesOf(e);
    }
    return null;
  }

  @override
  Future<Checkpoint?> save(Map<String, String> files,
      {required String kind, required String title, String author = '', bool force = false}) async {
    final all = _read();
    if (!force && all.isNotEmpty) {
      final newest = _filesOf(all.first);
      if (newest != null && sameSnapshot(newest, files)) return null;
    }
    final e = <String, dynamic>{
      'id': uid(),
      't': DateTime.now().millisecondsSinceEpoch,
      'kind': kind,
      'title': cleanTitle(title),
      'files': files,
    };
    all.insert(0, e);
    while (all.length > maxCount) {
      all.removeLast();
    }
    var raw = jsonEncode(all);
    while (raw.length > maxChars && all.length > 1) {
      all.removeLast();
      raw = jsonEncode(all);
    }
    // Storage full (a browser's is small): the oldest go first; with only this one left, it gives up quietly.
    while (true) {
      try {
        if (_prefs == null) {
          _memory[_key] = raw;
        } else if (!await _prefs.setString(_key, raw)) {
          throw StateError('not saved');
        }
        break;
      } catch (_) {
        if (all.length <= 1) return null;
        all.removeLast();
        raw = jsonEncode(all);
      }
    }
    return _checkpoint(e);
  }

  /// Forgets a deleted project's checkpoints.
  static Future<void> forget(SharedPreferences? prefs, String projectId) async {
    _memory.remove(keyFor(projectId));
    await prefs?.remove(keyFor(projectId));
  }
}
