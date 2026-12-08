// Project history: git's own format byte for byte (lib/hw/git_objects.dart), the line diff behind Compare
// (lib/engine/text_diff.dart), checkpoints in the app's storage (lib/state/history.dart) and as git in a project's
// folder (lib/hw/git_history_native.dart, checked with real git when this computer has it), and Upload / Go back in
// AppState.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:robocore_ide/data/catalog.dart';
import 'package:robocore_ide/engine/text_diff.dart';
import 'package:robocore_ide/hw/git_history_native.dart';
import 'package:robocore_ide/hw/git_objects.dart';
import 'package:robocore_ide/hw/sketchbook_native.dart';
import 'package:robocore_ide/state/app_state.dart';
import 'package:robocore_ide/state/history.dart';
import 'package:robocore_ide/state/models.dart';
import 'package:robocore_ide/state/project_folder.dart';
import 'package:shared_preferences/shared_preferences.dart';

final bool _hasGit = () {
  try {
    return Process.runSync('git', ['--version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}();

/// Real git, run in [dir] without the user's settings.
ProcessResult _git(String dir, List<String> args) => Process.runSync('git', args,
    workingDirectory: dir, environment: {'GIT_CONFIG_NOSYSTEM': '1', 'GIT_CONFIG_GLOBAL': '/dev/null', 'HOME': dir});

String _store(List<dynamic> projects) => jsonEncode({
      'v': 1,
      'user': 'Thandi',
      'board': 'v2',
      'port': 'sim',
      'baud': 115200,
      'connected': true,
      'settings': {'compileServer': ''},
      'libs': {'esp32servo': true},
      'projects': projects,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('git objects', () {
    test('SHA-1 matches the standard test vectors, across block boundaries', () {
      expect(sha1Hex(const []), 'da39a3ee5e6b4b0d3255bfef95601890afd80709');
      expect(sha1Hex(utf8.encode('abc')), 'a9993e364706816aba3e25717850c26c9cd0d89d');
      expect(sha1Hex(utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
          '84983e441c3bd26ebaae4aa1f95129e5e54670f1');
      expect(sha1Hex(List.filled(1000000, 0x61)), '34aa973cd4c4daa4f61eeb2bdbad27316534016f');
    });

    test('blobs and trees get the ids git gives them', () {
      expect(gitObject('blob', utf8.encode('hello\n')).id, 'ce013625030ba8dba906f756967f9e9ca394464a');
      expect(gitObject('tree', treeBody({})).id, '4b825dc642cb6eb9a060e54bf8d69288fbee4904');
      final blob = gitObject('blob', utf8.encode('hello\n')).id;
      // git ls-tree of a tree with one file "hello.txt" holding "hello\n".
      expect(gitObject('tree', treeBody({'hello.txt': blob})).id, 'aaa96ced2d9a1c8e72c56b253a0e2fe78393feb7');
    });

    test('a tree lists its files in git\'s (byte) order and reads back', () {
      final ids = {for (final n in ['b.h', 'a.ino', 'A.cpp']) n: gitObject('blob', utf8.encode(n)).id};
      final back = parseTree(treeBody(ids));
      expect([for (final e in back) e.name], ['A.cpp', 'a.ino', 'b.h']);
      expect({for (final e in back) e.name: e.id}, ids);
      expect(back.every((e) => e.mode == '100644'), isTrue);
    });

    test('a commit reads back: tree, parent, time and message', () {
      final when = DateTime.utc(2026, 12, 8, 10, 42);
      final sig = gitSignature('', 'robocore@localhost', when);
      expect(sig, 'RoboCore <robocore@localhost> ${when.millisecondsSinceEpoch ~/ 1000} +0000');
      final body = commitBody(
          tree: '4b825dc642cb6eb9a060e54bf8d69288fbee4904',
          parent: 'ce013625030ba8dba906f756967f9e9ca394464a',
          author: sig,
          committer: sig,
          message: 'Uploaded\n\nRoboCore-Checkpoint: upload');
      final c = parseCommit(body)!;
      expect(c.tree, '4b825dc642cb6eb9a060e54bf8d69288fbee4904');
      expect(c.parents, ['ce013625030ba8dba906f756967f9e9ca394464a']);
      expect(c.time.isAtSameMomentAs(when), isTrue);
      expect(c.message, 'Uploaded\n\nRoboCore-Checkpoint: upload\n');
      final o = parseObject(gitObject('commit', body).raw)!;
      expect(o.type, 'commit');
      expect(o.body, body);
    });

    test('the index is version 2, each entry padded to 8 bytes, with its checksum at the end', () {
      final id = gitObject('blob', utf8.encode('x')).id;
      final idx = indexBody({'Blink.ino': (id: id, size: 1)});
      expect(latin1.decode(idx.sublist(0, 4)), 'DIRC');
      expect(idx.sublist(4, 12), [0, 0, 0, 2, 0, 0, 0, 1]);
      final entry = 62 + 'Blink.ino'.length;
      final padded = (entry + 8) ~/ 8 * 8;
      expect(idx.length, 12 + padded + 20);
      expect(hexOf(idx.sublist(12 + 40, 12 + 60)), id);
      expect(hexOf(idx.sublist(idx.length - 20)), sha1Hex(idx.sublist(0, idx.length - 20)));
    });
  });

  group('text diff', () {
    test('the same text has no changes', () {
      expect(diffWithContext(diffLines('a\nb\n', 'a\nb\n')), isEmpty);
      expect(diffWithContext(diffLines('a\r\nb\r\n', 'a\nb\n')), isEmpty, reason: 'Windows line ends are the same lines');
    });

    test('a changed line is taken out, then put in, with its line numbers', () {
      final d = diffLines('one\ntwo\nthree\n', 'one\nTWO\nthree\nfour\n');
      expect([for (final l in d) '${l.kind.name}:${l.text}'],
          ['same:one', 'removed:two', 'added:TWO', 'same:three', 'added:four']);
      expect(d[1].oldNo, 2);
      expect(d[2].newNo, 2);
      expect(d[4].newNo, 4);
    });

    test('far from a change, unchanged lines are left out as gaps', () {
      final before = [for (var i = 1; i <= 20; i++) 'line $i'].join('\n');
      final after = before.replaceFirst('line 10\n', 'line ten\n');
      final rows = diffWithContext(diffLines(before, after));
      expect((rows.first as DiffGap).lines, 6);
      expect((rows.last as DiffGap).lines, 7);
      expect(rows.whereType<DiffLine>().map((l) => l.text).toList(),
          ['line 7', 'line 8', 'line 9', 'line 10', 'line ten', 'line 11', 'line 12', 'line 13']);
    });

    test('a new file is all put in; a deleted one all taken out', () {
      expect(diffLines('', 'a\nb').every((l) => l.kind == DiffKind.added), isTrue);
      expect(diffLines('a\nb', '').every((l) => l.kind == DiffKind.removed), isTrue);
    });
  });

  group('checkpoints in the app\'s storage', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('times read like a person would say them', () {
      final now = DateTime(2026, 12, 8, 15);
      expect(whenLabel(DateTime(2026, 12, 8, 10, 42), now: now), 'Today, 10:42');
      expect(whenLabel(DateTime(2026, 12, 7, 16, 5), now: now), 'Yesterday, 16:05');
      expect(whenLabel(DateTime(2026, 12, 1, 9, 0), now: now), 'Tue 1 Dec, 09:00');
      expect(whenLabel(DateTime(2025, 12, 7, 16, 5), now: now), '7 Dec 2025, 16:05');
    });

    test('a snapshot is the files and the hidden file; the time saved and the view open don\'t count', () {
      final p = projectFrom(exampleById('blink'), name: 'Blink LED');
      final a = snapshotOf(p);
      expect(a.keys, containsAll([p.files.first.name, kProjectMetaFile]));
      p.updated += 5000;
      p.mode = p.mode == 'code' ? 'blocks' : 'code';
      expect(sameSnapshot(a, snapshotOf(p)), isTrue);
      p.files.first.content += '\n// changed';
      expect(sameSnapshot(a, snapshotOf(p)), isFalse);
    });

    test('a project comes back from a snapshot, keeping its id', () {
      final p = projectFrom(exampleById('traffic'), name: 'Traffic light', board: 'uno');
      final snap = snapshotOf(p);
      final now = p.copy()..files.first.content = 'void setup(){}\nvoid loop(){}\n';
      final back = projectFromSnapshot(snap, now);
      expect(back.id, p.id);
      expect([for (final f in back.files) f.content], [for (final f in p.files) f.content]);
      expect(back.board, 'uno');
      // Without the hidden file (a commit made outside RoboCore): the code only.
      final code = projectFromSnapshot({p.files.first.name: '// hi\n'}, p);
      expect(code.files.single.content, '// hi\n');
      expect(code.board, 'uno');
    });

    test('saved newest first; an unchanged Upload is not saved again; a note always is', () async {
      final prefs = await SharedPreferences.getInstance();
      final h = PrefsHistory(prefs, 'p1');
      final p = projectFrom(exampleById('blink'), name: 'Blink LED');
      expect(await h.save(snapshotOf(p), kind: 'upload', title: 'Uploaded'), isNotNull);
      expect(await h.save(snapshotOf(p), kind: 'upload', title: 'Uploaded'), isNull);
      expect(await h.save(snapshotOf(p), kind: 'manual', title: '  LED on\npin 2 ', force: true), isNotNull);
      p.files.first.content += '\n';
      expect(await h.save(snapshotOf(p), kind: 'upload', title: 'Uploaded'), isNotNull);
      final l = await h.list();
      expect([for (final c in l) c.title], ['Uploaded', 'LED on pin 2', 'Uploaded']);
      expect((await h.files(l.first))![p.files.first.name], p.files.first.content);
      expect(await PrefsHistory(prefs, 'other').list(), isEmpty, reason: 'each project has its own');
      await PrefsHistory.forget(prefs, 'p1');
      expect(await h.list(), isEmpty);
    });

    test('only the newest ${PrefsHistory.maxCount} are kept', () async {
      final h = PrefsHistory(await SharedPreferences.getInstance(), 'p2');
      for (var i = 0; i < PrefsHistory.maxCount + 5; i++) {
        await h.save({'A.ino': '$i', kProjectMetaFile: '{}'}, kind: 'manual', title: 'n$i', force: true);
      }
      final l = await h.list();
      expect(l.length, PrefsHistory.maxCount);
      expect(l.first.title, 'n${PrefsHistory.maxCount + 4}');
    });
  });

  group('git in the project folder', () {
    late Directory tmp;
    late FolderStore store;
    late Project p;
    late String dir;

    setUp(() async {
      tmp = Directory.systemTemp.createTempSync('rc-history-');
      store = FolderStore(tmp.path);
      p = projectFrom(exampleById('traffic'), name: 'Traffic light', board: 'uno');
      store.write([p]);
      dir = (await store.dirOf(p.id))!;
    });
    tearDown(() => tmp.deleteSync(recursive: true));

    test('the folder is known once written', () async {
      expect(dir, '${tmp.path}/${sketchFolderName(p.files.first.name)}');
      expect(await FolderStore(tmp.path).dirOf(p.id), isNull, reason: 'not read or written by that store');
      expect(await gitHistoryFor(store, p), isA<GitHistory>());
    });

    test('checkpoints are commits on main: newest first, unchanged uploads skipped, files read back', () async {
      final h = (await GitHistory.open(dir))!;
      expect(await h.list(), isEmpty);
      expect(await h.save(snapshotOf(p), kind: 'upload', title: 'Uploaded', author: 'Thandi'), isNotNull);
      expect(File('$dir/.git/HEAD').readAsStringSync(), 'ref: refs/heads/main\n');
      expect(File('$dir/.git/config').readAsStringSync(), contains('[robocore]'));
      expect(await h.save(snapshotOf(p), kind: 'upload', title: 'Uploaded'), isNull);
      p.files.first.content = '${p.files.first.content}\n// faster\n';
      store.write([p]);
      await store.flush();
      final second = await h.save(snapshotOf(p), kind: 'manual', title: 'Faster lights', author: 'Thandi', force: true);
      final l = await h.list();
      expect([for (final c in l) (c.title, c.kind)], [('Faster lights', 'manual'), ('Uploaded', 'upload')]);
      expect(l.first.id, second!.id);
      final old = await h.files(l.last);
      expect(old![p.files.first.name], isNot(contains('// faster')));
      expect(old[kProjectMetaFile], isNotNull);
      // A second GitHistory on the same folder (the app restarted) sees the same.
      expect((await (await GitHistory.open(dir))!.list()).length, 2);
    });

    test('real git reads it: log, a clean status, fsck, and commits made with git show too', () async {
      final h = (await GitHistory.open(dir))!;
      await store.flush();
      await h.save(snapshotOf(p), kind: 'upload', title: 'Uploaded', author: 'Thandi');
      p.files.first.content += '\n// slower\n';
      store.write([p]);
      await store.flush();
      await h.save(snapshotOf(p), kind: 'manual', title: 'Slower', author: 'Thandi', force: true);
      final log = _git(dir, ['log', '--format=%s|%an|%cn']);
      expect(log.exitCode, 0, reason: '${log.stderr}');
      expect('${log.stdout}'.trim().split('\n'), ['Slower|Thandi|RoboCore IDE', 'Uploaded|Thandi|RoboCore IDE']);
      final status = _git(dir, ['status', '--porcelain']);
      expect(status.exitCode, 0, reason: '${status.stderr}');
      expect('${status.stdout}'.trim(), isEmpty, reason: 'the folder matches the last checkpoint');
      final fsck = _git(dir, ['fsck', '--strict', '--no-dangling']);
      expect(fsck.exitCode, 0, reason: '${fsck.stdout}${fsck.stderr}');
      expect('${_git(dir, ['cat-file', '-p', 'HEAD']).stdout}', contains('RoboCore-Checkpoint: manual'));
      expect('${_git(dir, ['branch', '--show-current']).stdout}'.trim(), 'main');
      // A commit made with git outside RoboCore shows in the list, and can be read.
      File('$dir/${p.files.first.name}').writeAsStringSync('// by hand\n');
      final c = _git(dir, ['-c', 'user.name=Fred', '-c', 'user.email=f@x', 'commit', '-qam', 'Edited by hand']);
      expect(c.exitCode, 0, reason: '${c.stderr}');
      final l = await h.list();
      expect((l.first.title, l.first.kind), ('Edited by hand', 'git'));
      expect((await h.files(l.first))![p.files.first.name], '// by hand\n');
    }, skip: _hasGit ? false : 'git is not installed here');

    test('git that RoboCore didn\'t make is left alone', () async {
      Directory('$dir/.git').createSync();
      File('$dir/.git/config').writeAsStringSync('[core]\n\tbare = false\n');
      expect(await GitHistory.open(dir), isNull);
      Directory('$dir/.git').deleteSync(recursive: true);
      // A projects folder inside someone's repository: no repository inside theirs.
      Directory('${tmp.path}/.git').createSync();
      expect(await GitHistory.open(dir), isNull);
      expect(await gitHistoryFor(store, p), isNull);
    });
  });

  group('AppState', () {
    late AppState s;
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'robocore-ide-v1': _store([projectFrom(exampleById('blink'), name: 'Blink LED').toJson()]),
      });
      s = AppState();
      await s.load();
      s.openProject(s.projects.first.id);
    });
    tearDown(() {
      s.sim.stop();
      s.closeToast();
    });

    Future<List<Checkpoint>> list() => s.checkpoints(s.cur!);

    test('an Upload that works saves a checkpoint; the same project uploaded again does not', () async {
      await s.upload();
      expect(s.uploadsDone, 1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect([for (final c in await list()) c.title], ['Uploaded']);
      await s.upload();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect((await list()).length, 1);
      s.cur!
        ..codeEdited = true
        ..files.first.content = '${s.cur!.files.first.content}\n// again\n';
      await s.upload();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect([for (final c in await list()) c.title], ['Uploaded', 'Uploaded']);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('an Upload that fails saves nothing', () async {
      s.cur!
        ..codeEdited = true
        ..files.first.content = 'void setup() { nope( }';
      await s.upload();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(s.uploadsDone, 0);
      expect(await list(), isEmpty);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('Go back brings the old code back, saves what was there first, and reloads the editors', () async {
      final p = s.cur!;
      final original = p.files.first.content;
      expect(await s.checkpoint(p, note: 'Works'), isNotNull);
      p
        ..codeEdited = true
        ..files.first.content = '// broken\n';
      final id = s.editorId(p);
      final cp = (await list()).single;
      expect(await s.goBack(p, cp), isTrue);
      expect(s.cur!.files.first.content, original);
      expect(s.cur!.id, p.id);
      expect(s.editorId(s.cur!), isNot(id));
      expect([for (final c in await list()) c.title],
          ['Went back to ${whenLabel(cp.time)}', 'Before going back', 'Works']);
      final before = (await list())[1];
      expect((await s.checkpointFiles(s.cur!, before))![p.files.first.name], '// broken\n');
      expect(s.toast, 'Went back to ${whenLabel(cp.time)}');
      // Back to where it already is: nothing to do.
      expect(await s.goBack(s.cur!, (await list()).first), isFalse);
      expect(s.toast, 'That’s what you have now');
    });

    test('deleting a project forgets its checkpoints', () async {
      final p = s.cur!;
      await s.checkpoint(p, note: 'x');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PrefsHistory.keyFor(p.id)), isNotNull);
      s.deleteProject(p);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prefs.getString(PrefsHistory.keyFor(p.id)), isNull);
    });

    test('with a projects folder, the history is git in the project\'s folder', () async {
      final tmp = Directory.systemTemp.createTempSync('rc-history-app-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final folder = FolderStore(tmp.path);
      s.folder = folder;
      s.gitHistory = (p) => gitHistoryFor(s.folder, p);
      s.persist(now: true);
      await folder.flush();
      final p = s.cur!;
      expect(await s.historyFor(p), isA<GitHistory>());
      expect(await s.checkpoint(p, note: 'First'), isNotNull);
      final dir = (await folder.dirOf(p.id))!;
      expect(Directory('$dir/.git').existsSync(), isTrue);
      expect([for (final c in await list()) c.title], ['First']);
    });
  });
}
