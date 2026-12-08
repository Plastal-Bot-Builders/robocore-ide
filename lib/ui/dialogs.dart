// New project, Project settings, Rename and Delete dialogs.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;

import '../data/catalog.dart';
import '../state/models.dart';
import '../theme.dart';
import 'app_scope.dart';
import 'widgets/common.dart';

Future<void> showNewProjectDialog(BuildContext context) => showDialog<void>(
      context: context,
      barrierColor: const Color(0x521B2A41),
      builder: (_) => AppScope(notifier: AppScope.read(context), child: const _NewProjectDialog()),
    );

Future<void> showProjectSettingsDialog(BuildContext context) => showDialog<void>(
      context: context,
      barrierColor: const Color(0x521B2A41),
      builder: (_) => AppScope(notifier: AppScope.read(context), child: const _ProjectSettingsDialog()),
    );

Future<void> showRenameProjectDialog(BuildContext context, Project p) => showDialog<void>(
      context: context,
      barrierColor: const Color(0x521B2A41),
      builder: (_) => AppScope(notifier: AppScope.read(context), child: _RenameDialog(p: p)),
    );

/// “Delete Blink LED?” (PR-08). Deleting removes the project from this device for good.
Future<void> showDeleteProjectDialog(BuildContext context, Project p) => showDialog<void>(
      context: context,
      barrierColor: const Color(0x521B2A41),
      builder: (dctx) {
        final s = AppScope.read(context);
        void delete() {
          Navigator.of(dctx).pop();
          s.deleteProject(p);
        }

        return DialogFrame(
          title: 'Delete ${p.name}?',
          subtitle: s.folder != null
              ? 'Its folder goes to the Trash, so you can still get it back from there.'
              : 'This deletes the project from this device. You can’t undo it.',
          onSubmit: delete,
          actions: [
            Btn('Cancel', kind: BtnKind.plain, onTap: () => Navigator.of(dctx).pop()),
            Btn('Delete project', icon: 'trash', kind: BtnKind.primary, onTap: delete),
          ],
        );
      },
    );

/// Before leaving the editor (Home, the project's ×, New project, Settings): if the project changed since it was
/// opened, ask whether to save the changes. Save keeps them; Don't save puts the project back as it was when
/// opened; Cancel stays. Unchanged, [then] runs straight away.
Future<void> leaveProject(BuildContext context, {required VoidCallback then}) async {
  final s = AppScope.read(context);
  final p = s.cur;
  if (p == null || !s.changedSinceOpened(p)) {
    then();
    return;
  }
  final answer = await showDialog<String>(
    context: context,
    barrierColor: const Color(0x521B2A41),
    builder: (dctx) => DialogFrame(
      title: 'Save changes to ${p.name}?',
      subtitle: 'You changed this project since you opened it. Save keeps your changes. Don’t save puts the project '
          'back the way it was when you opened it.',
      onSubmit: () => Navigator.of(dctx).pop('save'),
      actions: [
        Btn('Cancel', kind: BtnKind.plain, onTap: () => Navigator.of(dctx).pop()),
        Btn('Don’t save', kind: BtnKind.plain, onTap: () => Navigator.of(dctx).pop('discard')),
        Btn('Save', icon: 'save', kind: BtnKind.primary, onTap: () => Navigator.of(dctx).pop('save')),
      ],
    ),
  );
  if (answer == 'save') {
    s.keepChanges(p);
    then();
  } else if (answer == 'discard') {
    s.discardChanges();
    then();
  }
}

class DialogFrame extends StatelessWidget {
  const DialogFrame(
      {super.key, required this.title, this.subtitle, this.body, required this.actions, this.onSubmit, this.width = 500});
  final String title;

  /// Wider for what needs it (History's Compare); never wider than the window.
  final double width;
  final String? subtitle;
  final Widget? body;
  final List<Widget> actions;

  /// Enter runs the main button when no text field takes it (D-01).
  final VoidCallback? onSubmit;

  @override
  Widget build(BuildContext context) {
    final dialog = _frame(context);
    if (onSubmit == null) return dialog;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): onSubmit!,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): onSubmit!,
      },
      child: Focus(autofocus: true, child: dialog),
    );
  }

  Widget _frame(BuildContext context) {
    final c = RC.of(context);
    // The dialog route fades it in and out; it also settles in from a touch smaller (and goes the same way).
    final route = ModalRoute.of(context)?.animation;
    final dialog = _dialog(context, c);
    if (route == null || MediaQuery.disableAnimationsOf(context)) return dialog;
    return ScaleTransition(
      scale: route.drive(Tween(begin: .96, end: 1.0).chain(CurveTween(curve: Curves.easeOutCubic))),
      child: dialog,
    );
  }

  Widget _dialog(BuildContext context, RC c) {
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(16),
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: c.raised,
          border: Border.all(color: c.line),
          borderRadius: BorderRadius.circular(12),
          boxShadow: modalShadow,
        ),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title.toUpperCase(), style: tH2(c)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(subtitle!, style: tBody(c, size: 13, color: c.muted, height: 18 / 13)),
                  ],
                ]),
              ),
              IconBtn('x', onTap: () => Navigator.of(context).pop(), tip: 'Close'),
            ]),
          ),
          if (body != null)
            Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(24, 16, 24, 20), child: body))
          else
            const SizedBox(height: 12),
          // The design's footer has a divider line above the buttons.
          Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line2))),
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              for (var i = 0; i < actions.length; i++) ...[if (i > 0) const SizedBox(width: 8), actions[i]],
            ]),
          ),
        ]),
      ),
    );
  }
}

class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final c = RC.of(context);
    return Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(text, style: tLabel(c, color: c.muted, w: FontWeight.w500)));
  }
}

List<(String, String)> get _boardItems => [for (final id in kBoardOrder) (id, kBoards[id]!.full)];

class _NewProjectDialog extends StatefulWidget {
  const _NewProjectDialog();
  @override
  State<_NewProjectDialog> createState() => _NewProjectDialogState();
}

class _NewProjectDialogState extends State<_NewProjectDialog> {
  final _name = TextEditingController();
  String mode = 'blocks';
  String? board;
  String? error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _create() {
    final s = AppScope.read(context);
    final e = s.validateName(_name.text);
    if (e != null) {
      setState(() => error = e);
      return;
    }
    Navigator.of(context).pop();
    s.createProject(name: _name.text, mode: mode, boardId: board ?? s.newProjectBoard);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = RC.of(context);
    return DialogFrame(
      title: 'New project',
      subtitle: 'You can switch between Blocks and Code at any time.',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FieldLabel('Project name'),
        RcInput(
          controller: _name,
          hint: 'Obstacle avoider',
          height: 36,
          fontSize: 14,
          autofocus: true,
          error: error != null,
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => _create(),
        ),
        if (error != null) ...[const SizedBox(height: 6), Text(error!, style: tCaption(c, color: c.err, w: FontWeight.w600))],
        const SizedBox(height: 16),
        LayoutBuilder(builder: (context, k) {
          final narrow = k.maxWidth < 360;
          final a = _ModeOption(icon: 'blocks', title: 'Blocks', sub: 'Drag and drop', on: mode == 'blocks', onTap: () => setState(() => mode = 'blocks'));
          final b = _ModeOption(icon: 'code', title: 'C++', sub: 'Arduino-style C++ code', on: mode == 'code', onTap: () => setState(() => mode = 'code'));
          return narrow
              ? Column(children: [a, const SizedBox(height: 12), b])
              : Row(children: [Expanded(child: a), const SizedBox(width: 12), Expanded(child: b)]);
        }),
        const SizedBox(height: 16),
        const FieldLabel('Board'),
        RcSelect<String>(
          value: board ?? s.newProjectBoard,
          height: 36,
          width: double.infinity,
          items: _boardItems,
          label: 'Board',
          onChanged: (v) => setState(() => board = v),
        ),
      ]),
      actions: [
        Btn('Cancel', kind: BtnKind.plain, onTap: () => Navigator.of(context).pop()),
        Btn('Create project', icon: 'plus', kind: BtnKind.primary, onTap: _create),
      ],
    );
  }
}

class _ModeOption extends StatelessWidget {
  const _ModeOption({required this.icon, required this.title, required this.sub, required this.on, required this.onTap});
  final String icon, title, sub;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RC.of(context);
    return Semantics(
      selected: on,
      child: Hover(
        onTap: onTap,
        builder: (context, h) => Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: on ? c.brandSoft : (h ? Color.lerp(c.sunk, c.ink, .06) : c.sunk),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            RcIcon(icon, size: 20, color: c.ink),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: tLabel(c)),
                const SizedBox(height: 2),
                Text(sub, style: tCaption(c)),
              ]),
            ),
            RadioDot(on: on),
          ]),
        ),
      ),
    );
  }
}

class RadioDot extends StatelessWidget {
  const RadioDot({super.key, required this.on});
  final bool on;
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        border: Border.all(color: on ? kNavy : RC.paper.field, width: on ? 1.5 : 1),
      ),
      alignment: Alignment.center,
      child: on ? Container(width: 9, height: 9, decoration: const BoxDecoration(color: kNavy, shape: BoxShape.circle)) : null,
    );
  }
}

class _ProjectSettingsDialog extends StatefulWidget {
  const _ProjectSettingsDialog();
  @override
  State<_ProjectSettingsDialog> createState() => _ProjectSettingsDialogState();
}

class _ProjectSettingsDialogState extends State<_ProjectSettingsDialog> {
  late final TextEditingController _name;
  late String board;
  late bool autosave;
  String? error;

  @override
  void initState() {
    super.initState();
    final p = AppScope.read(context).cur!;
    _name = TextEditingController(text: p.name);
    board = p.board;
    autosave = p.autosave;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final s = AppScope.read(context);
    final p = s.cur;
    if (p == null) return;
    final e = s.validateName(_name.text, except: p);
    if (e != null) {
      setState(() => error = e);
      return;
    }
    Navigator.of(context).pop();
    s.saveProjectSettings(p, name: _name.text, boardId: board, autosave: autosave);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = RC.of(context);
    final p = s.cur;
    if (p == null) return const SizedBox.shrink();
    return DialogFrame(
      title: 'Project settings',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FieldLabel('Name'),
        RcInput(controller: _name, height: 36, fontSize: 14, error: error != null, onSubmitted: (_) => _save()),
        const SizedBox(height: 6),
        Text(error ?? 'Letters, numbers and spaces.',
            style: tCaption(c, color: error != null ? c.err : c.faint, w: error != null ? FontWeight.w600 : FontWeight.w400)),
        const SizedBox(height: 16),
        const FieldLabel('Board'),
        RcSelect<String>(value: board, height: 36, width: double.infinity, items: _boardItems, onChanged: (v) => setState(() => board = v)),
        const SizedBox(height: 16),
        // A setting row as in the design: a divider line above it.
        Container(
          decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line2))),
          padding: const EdgeInsets.only(top: 12),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Auto-save', style: tLabel(c, w: FontWeight.w500)),
                const SizedBox(height: 2),
                Text('Saves a moment after each change and before upload.', style: tCaption(c)),
              ]),
            ),
            RcSwitch(value: autosave, onChanged: (v) => setState(() => autosave = v), label: 'Auto-save'),
          ]),
        ),
      ]),
      actions: [
        Btn('Delete project', icon: 'trash', kind: BtnKind.plain, onTap: () {
          final nav = Navigator.of(context);
          nav.pop();
          showDeleteProjectDialog(nav.context, p);
        }),
        const Spacer(),
        // Secondary (outlined) here, as in the design: next to the ghost Delete project.
        Btn('Cancel', onTap: () => Navigator.of(context).pop()),
        Btn('Save', kind: BtnKind.primary, onTap: _save),
      ],
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.p});
  final Project p;
  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  // The name starts selected, so typing replaces it (PR-05).
  late final _name = TextEditingController(text: widget.p.name)
    ..selection = TextSelection(baseOffset: 0, extentOffset: widget.p.name.length);
  String? error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    final s = AppScope.read(context);
    final e = s.validateName(_name.text, except: widget.p);
    if (e != null) {
      setState(() => error = e);
      return;
    }
    Navigator.of(context).pop();
    if (_name.text.trim() != widget.p.name) s.renameProject(widget.p, _name.text);
  }

  @override
  Widget build(BuildContext context) {
    final c = RC.of(context);
    return DialogFrame(
      title: 'Rename project',
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const FieldLabel('Name'),
        RcInput(
          controller: _name,
          height: 36,
          fontSize: 14,
          autofocus: true,
          error: error != null,
          onChanged: (_) => setState(() => error = null),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 6),
        Text(error ?? 'Letters, numbers and spaces.',
            style: tCaption(c, color: error != null ? c.err : c.faint, w: error != null ? FontWeight.w600 : FontWeight.w400)),
      ]),
      actions: [
        Btn('Cancel', kind: BtnKind.plain, onTap: () => Navigator.of(context).pop()),
        Btn('Rename', kind: BtnKind.primary, onTap: _save),
      ],
    );
  }
}
