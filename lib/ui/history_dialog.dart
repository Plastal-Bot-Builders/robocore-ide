// History (the project menu): the project's checkpoints, newest first. RoboCore saves one each time an Upload works,
// and Save checkpoint saves one with a note. Compare shows what changed since a checkpoint; Go back makes the project
// what it was then (what it is now is saved first). The checkpoints: lib/state/history.dart.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../engine/text_diff.dart';
import '../state/app_state.dart';
import '../state/history.dart';
import '../state/models.dart';
import '../state/project_folder.dart' show kProjectMetaFile;
import '../theme.dart';
import 'app_scope.dart';
import 'dialogs.dart' show DialogFrame;
import 'widgets/common.dart';

const _barrier = Color(0x521B2A41);

Future<void> showHistoryDialog(BuildContext context, Project p) => showDialog<void>(
      context: context,
      barrierColor: _barrier,
      builder: (_) => HistoryDialog(projectId: p.id),
    );

String _icon(String kind) => switch (kind) {
      'upload' => 'upload',
      'manual' => 'save',
      'before' => 'clock',
      'restore' => 'undo',
      _ => 'file',
    };

class HistoryDialog extends StatefulWidget {
  const HistoryDialog({super.key, required this.projectId});
  final String projectId;

  @override
  State<HistoryDialog> createState() => _HistoryDialogState();
}

class _HistoryDialogState extends State<HistoryDialog> {
  final _note = TextEditingController();
  AppState? _s;
  List<Checkpoint>? _list;
  bool _git = false, _saving = false;

  AppState get s => _s!;
  Project? get _p => s.projects.where((x) => x.id == widget.projectId).firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s != null) return;
    _s = AppScope.read(context);
    s.historyTick.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    _s?.historyTick.removeListener(_load);
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final p = _p;
    if (p == null) return;
    final h = await s.historyFor(p);
    final l = await s.checkpoints(p);
    if (!mounted) return;
    setState(() {
      _list = l;
      _git = h is! PrefsHistory;
    });
  }

  Future<void> _save() async {
    final p = _p;
    if (p == null || _saving) return;
    setState(() => _saving = true);
    final c = await s.checkpoint(p, note: _note.text);
    if (!mounted) return;
    setState(() => _saving = false);
    if (c == null) {
      s.showToast('Checkpoint not saved', body: 'RoboCore could not save it. Try again.', error: true);
    } else {
      _note.clear();
    }
  }

  Future<void> _goBack(Checkpoint cp) async {
    final p = _p;
    if (p == null || !await confirmGoBack(context, cp) || !mounted) return;
    if (await s.goBack(p, cp) && mounted) Navigator.of(context).pop();
  }

  Future<void> _compare(Checkpoint cp) async {
    final p = _p;
    if (p == null) return;
    final back = await showDialog<bool>(
      context: context,
      barrierColor: _barrier,
      builder: (_) => CompareDialog(projectId: p.id, checkpoint: cp),
    );
    if (back == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = RC.of(context);
    final list = _list;
    final where = _git
        ? 'Kept in the project’s folder, as git: GitHub Desktop or VS Code can open it too.'
        : 'Kept ${kIsWeb ? 'in this browser' : 'in the app on this computer'}: the newest ${PrefsHistory.maxCount}.';
    return DialogFrame(
      title: 'History',
      subtitle: 'Each Upload that works saves a checkpoint. Save your own with a note, then compare or go back.',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: RcInput(
              controller: _note,
              hint: 'What did you change? (optional)',
              onSubmitted: (_) => _save(),
            ),
          ),
          const SizedBox(width: 8),
          Btn('Save checkpoint', icon: 'save', busy: _saving, onTap: _saving ? null : _save),
        ]),
        const SizedBox(height: 16),
        if (list == null)
          Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Center(child: Spinner(size: 20, color: c.muted)))
        else if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Text('No checkpoints yet. Upload your project, or save one above.',
                textAlign: TextAlign.center, style: tBody(c, size: 13, color: c.muted)),
          )
        else
          for (final cp in list) _row(c, cp),
        const SizedBox(height: 12),
        Text(where, style: tBody(c, size: 12, color: c.faint, height: 16 / 12)),
      ]),
      actions: [Btn('Done', kind: BtnKind.primary, onTap: () => Navigator.of(context).pop())],
    );
  }

  Widget _row(RC c, Checkpoint cp) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line2))),
      child: Row(children: [
        Container(
          width: 28,
          height: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: c.sunk, borderRadius: BorderRadius.circular(6)),
          child: RcIcon(_icon(cp.kind), size: 15, color: c.muted),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cp.title,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: tBody(c, size: 13, w: FontWeight.w600, height: 18 / 13)),
            Text('${whenLabel(cp.time)}${cp.kind == 'git' ? ' · saved outside RoboCore' : ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: tBody(c, size: 12, color: c.muted, height: 16 / 12)),
          ]),
        ),
        const SizedBox(width: 8),
        Btn('Compare', small: true, kind: BtnKind.plain, onTap: () => _compare(cp)),
        const SizedBox(width: 4),
        Btn('Go back', small: true, onTap: () => _goBack(cp)),
      ]),
    );
  }
}

/// "Go back to …?": true when the user said yes.
Future<bool> confirmGoBack(BuildContext context, Checkpoint cp) async {
  final c = RC.of(context);
  final yes = await showDialog<bool>(
    context: context,
    barrierColor: _barrier,
    builder: (d) => DialogFrame(
      title: 'Go back?',
      subtitle: 'To “${cp.title}”, ${whenLabel(cp.time)}.',
      body: Text(
        'Your project becomes what it was then: its code, its blocks and its settings. What you have now is saved '
        'first, as “Before going back”, so you can come back to it.',
        style: tBody(c, size: 13, color: c.muted, height: 19 / 13),
      ),
      onSubmit: () => Navigator.of(d).pop(true),
      actions: [
        Btn('Cancel', kind: BtnKind.plain, onTap: () => Navigator.of(d).pop(false)),
        Btn('Go back', icon: 'undo', kind: BtnKind.primary, onTap: () => Navigator.of(d).pop(true)),
      ],
    ),
  );
  return yes ?? false;
}

/// What changed since a checkpoint, file by file: lines put in since are highlighted (+), lines taken out are greyed (−),
/// in the app's own colours (it has no red or green).
/// Pops true when the user went back to it from here.
class CompareDialog extends StatefulWidget {
  const CompareDialog({super.key, required this.projectId, required this.checkpoint});
  final String projectId;
  final Checkpoint checkpoint;

  @override
  State<CompareDialog> createState() => _CompareDialogState();
}

class _CompareDialogState extends State<CompareDialog> {
  AppState? _s;
  Map<String, String>? _then;
  bool _failed = false;

  AppState get s => _s!;
  Project? get _p => s.projects.where((x) => x.id == widget.projectId).firstOrNull;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_s != null) return;
    _s = AppScope.read(context);
    _load();
  }

  Future<void> _load() async {
    final p = _p;
    final f = p == null ? null : await s.checkpointFiles(p, widget.checkpoint);
    if (!mounted) return;
    setState(() {
      _then = f;
      _failed = f == null;
    });
  }

  Future<void> _goBack() async {
    final p = _p;
    if (p == null || !await confirmGoBack(context, widget.checkpoint) || !mounted) return;
    if (await s.goBack(p, widget.checkpoint) && mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = RC.of(context);
    final cp = widget.checkpoint;
    final p = _p;
    final then = _then;
    Widget body;
    if (_failed || p == null) {
      body = Text('This checkpoint can’t be read: its files are missing or damaged.', style: tBody(c, size: 13, color: c.err));
    } else if (then == null) {
      body = Padding(padding: const EdgeInsets.symmetric(vertical: 24), child: Center(child: Spinner(size: 20, color: c.muted)));
    } else {
      body = _changes(c, p, then);
    }
    return DialogFrame(
      title: 'Compare',
      subtitle: 'What changed since “${cp.title}”, ${whenLabel(cp.time)}. Lines marked + were put in, lines marked − '
          'were taken out.',
      width: 780,
      body: body,
      actions: [
        Btn('Go back to this', icon: 'undo', onTap: then == null ? null : _goBack),
        Btn('Done', kind: BtnKind.primary, onTap: () => Navigator.of(context).pop(false)),
      ],
    );
  }

  Widget _changes(RC c, Project p, Map<String, String> then) {
    p.syncCode();
    final now = snapshotOf(p);
    // The project's files in its order, then any the checkpoint had that are gone now.
    final names = [
      for (final f in p.files) f.name,
      ...(then.keys.where((n) => n != kProjectMetaFile && !p.files.any((f) => f.name == n)).toList()..sort()),
    ];
    final files = <Widget>[];
    for (final n in names) {
      final a = then[n], b = now[n];
      if (a == b) continue;
      files.add(_file(c, n, a, b));
    }
    if (files.isEmpty) {
      final same = sameSnapshot(now, then);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          same
              ? 'Nothing has changed since this checkpoint.'
              : 'The code is the same as now. The blocks’ places or the project’s settings are different.',
          style: tBody(c, size: 13, color: c.muted),
        ),
      );
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < files.length; i++) ...[if (i > 0) const SizedBox(height: 12), files[i]],
    ]);
  }

  Widget _file(RC c, String name, String? before, String? after) {
    final lines = diffLines(before ?? '', after ?? '');
    final added = lines.where((l) => l.kind == DiffKind.added).length;
    final removed = lines.where((l) => l.kind == DiffKind.removed).length;
    final what = before == null
        ? 'new since then'
        : after == null
            ? 'gone since then'
            : [if (added > 0) '$added put in', if (removed > 0) '$removed taken out'].join(', ');
    final rows = diffWithContext(lines);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(border: Border.all(color: c.line), borderRadius: BorderRadius.circular(8)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Container(
          color: c.sunk,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(children: [
            Expanded(child: Text(name, style: tMono(c, size: 12, w: FontWeight.w600))),
            Text(what, style: tBody(c, size: 12, color: c.muted)),
          ]),
        ),
        for (final r in rows)
          if (r is DiffLine) _line(c, r) else if (r is DiffGap) _gap(c, r),
      ]),
    );
  }

  Widget _line(RC c, DiffLine d) {
    final (bg, mark, ink) = switch (d.kind) {
      DiffKind.added => (c.brandSoft, '+', c.ink),
      DiffKind.removed => (c.sunk, '−', c.muted),
      DiffKind.same => (Colors.transparent, '', c.ink),
    };
    final no = tMono(c, size: 11, color: c.faint, height: 18 / 11);
    return Container(
      color: bg,
      padding: const EdgeInsets.only(right: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 38, child: Text('${d.oldNo ?? ''}', textAlign: TextAlign.right, style: no)),
        SizedBox(width: 38, child: Text('${d.newNo ?? ''}', textAlign: TextAlign.right, style: no)),
        SizedBox(
          width: 22,
          child: Text(mark,
              textAlign: TextAlign.center, style: tMono(c, size: 12, color: ink, w: FontWeight.w700, height: 18 / 12)),
        ),
        Expanded(
          child: Text(d.text.isEmpty ? ' ' : d.text.replaceAll('\t', '  '),
              style: tMono(c, size: 12, color: ink, height: 18 / 12)),
        ),
      ]),
    );
  }

  Widget _gap(RC c, DiffGap g) => Container(
        decoration: BoxDecoration(border: Border.symmetric(horizontal: BorderSide(color: c.line2))),
        padding: const EdgeInsets.fromLTRB(98, 3, 12, 3),
        child: Text('${g.lines} unchanged line${g.lines == 1 ? '' : 's'}', style: tBody(c, size: 11.5, color: c.faint)),
      );
}
