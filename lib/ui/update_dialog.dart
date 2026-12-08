// "What's new" in plain words, as the Arduino IDE shows it: the notes of a newer version with Skip this version /
// Not now / Update now, the notes of the version just installed, and "Check for updates" for Settings and About.
// The notes come from RoboCore's latest.json (lib/hw/update_check.dart).
import 'package:flutter/material.dart';

import '../hw/update_check.dart' show ReleaseNotes, releaseDay;
import '../state/app_state.dart';
import '../theme.dart';
import 'app_scope.dart';
import 'dialogs.dart' show DialogFrame;
import 'widgets/common.dart';

const _barrier = Color(0x521B2A41);

/// A newer version is out: its notes (and those of any version in between), then Skip this version, Not now and
/// Update now (the Windows app downloads it in the app) or Download (the others open the download page).
Future<void> showUpdateDialog(BuildContext context) {
  final s = AppScope.read(context);
  final v = s.updateVersion;
  if (v == null) return Future.value();
  final selfUpdate = s.downloadUpdate != null;
  return showDialog<void>(
    context: context,
    barrierColor: _barrier,
    builder: (dctx) => DialogFrame(
      title: 'RoboCore $v is ready',
      subtitle: 'You have ${s.appVersion ?? 'an older version'}. Your projects and settings stay as they are.',
      body: ReleaseNotesView(notes: s.updateNotes, onOpenPage: s.openUpdate),
      onSubmit: () {
        Navigator.of(dctx).pop();
        s.updateNow();
      },
      // Skip this version on the left, Not now and the main button on the right (as the Arduino IDE has them); on a
      // phone they take two lines rather than run off the dialog.
      actions: [
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            children: [
              Btn('Skip this version', kind: BtnKind.plain, onTap: () {
                Navigator.of(dctx).pop();
                s.skipUpdate();
              }),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Btn('Not now', onTap: () {
                  Navigator.of(dctx).pop();
                  s.dismissUpdate();
                }),
                const SizedBox(width: 8),
                Btn(selfUpdate ? 'Update now' : 'Download', icon: 'download', kind: BtnKind.primary, onTap: () {
                  Navigator.of(dctx).pop();
                  s.updateNow();
                }),
              ]),
            ],
          ),
        ),
      ],
    ),
  );
}

/// The notes of the version this app is ("What's new" after an update, and in About). Without notes it opens the
/// download page, which says what changed.
Future<void> showThisVersionNotes(BuildContext context) async {
  final s = AppScope.read(context);
  final notes = await s.notesForThisVersion();
  if (!context.mounted) return;
  if (notes == null || notes.isEmpty) {
    await s.openUrl?.call(s.whatsNewUrl);
    return;
  }
  await showDialog<void>(
    context: context,
    barrierColor: _barrier,
    builder: (dctx) => DialogFrame(
      title: 'What’s new in RoboCore ${notes.version}',
      subtitle: releaseDay(notes.date).isEmpty ? null : 'Released ${releaseDay(notes.date)}.',
      body: ReleaseNotesView(notes: [notes], showVersion: false),
      onSubmit: () => Navigator.of(dctx).pop(),
      actions: [Btn('Done', kind: BtnKind.primary, onTap: () => Navigator.of(dctx).pop())],
    ),
  );
}

/// "Check for updates": shows the newer version's notes, or says this is the latest, or that it couldn't check.
Future<void> checkForUpdatesNow(BuildContext context) async {
  final s = AppScope.read(context);
  final answer = await s.checkForUpdateNow();
  if (!context.mounted) return;
  switch (answer) {
    case 'newer':
      await showUpdateDialog(context);
    case 'failed':
      s.showToast('Couldn’t check for updates', body: 'Check the internet connection and try again.', error: true);
    default:
      s.showToast('You have the latest version', body: 'RoboCore ${s.appVersion ?? ''} is the newest.', info: true);
  }
}

/// The notes, newest version first: New, Changed and Fixed under each. Scrolls when long.
class ReleaseNotesView extends StatelessWidget {
  const ReleaseNotesView({super.key, required this.notes, this.showVersion = true, this.onOpenPage});
  final List<ReleaseNotes> notes;
  final bool showVersion;

  /// Shown as "See what's new on the download page" when there are no notes (GitHub was asked instead).
  final VoidCallback? onOpenPage;

  @override
  Widget build(BuildContext context) {
    final c = RC.of(context);
    final shown = [for (final n in notes) if (!n.isEmpty) n];
    if (shown.isEmpty) {
      return Row(children: [
        Flexible(child: Text('The download page says what’s new in this version.', style: tBody(c, size: 13, color: c.muted, height: 18 / 13))),
        if (onOpenPage != null) ...[
          const SizedBox(width: 8),
          Btn('Open it', icon: 'arrow', kind: BtnKind.plain, onTap: onOpenPage),
        ],
      ]);
    }

    Widget section(String title, List<String> items) => Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title.toUpperCase(), style: tOverline(c)),
            const SizedBox(height: 4),
            for (final t in items)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 7, right: 10, left: 2),
                    child: Container(width: 5, height: 5, decoration: BoxDecoration(color: c.muted, shape: BoxShape.circle)),
                  ),
                  Expanded(child: Text(t, style: tBody(c, size: 13.5, height: 19 / 13.5))),
                ]),
              ),
          ]),
        );

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360, maxWidth: 560),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < shown.length; i++) ...[
            if (i > 0) const SizedBox(height: 16),
            if (showVersion)
              Text(
                [shown[i].version, if (releaseDay(shown[i].date).isNotEmpty) releaseDay(shown[i].date)].join(' · '),
                style: tLabel(c).copyWith(fontSize: 15, height: 20 / 15),
              ),
            if (shown[i].added.isNotEmpty) section('New', shown[i].added),
            if (shown[i].changed.isNotEmpty) section('Changed', shown[i].changed),
            if (shown[i].fixed.isNotEmpty) section('Fixed', shown[i].fixed),
          ],
        ]),
      ),
    );
  }
}

/// Settings → General: "Check for updates", with this version beside it. Not in the web app (always the latest).
class CheckForUpdatesButton extends StatelessWidget {
  const CheckForUpdatesButton({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Btn(s.checkingUpdate ? 'Checking…' : 'Check for updates',
        icon: 'repeat', busy: s.checkingUpdate, onTap: s.checkingUpdate ? null : () => checkForUpdatesNow(context));
  }
}

/// For callers that only have the state (tests): whether a Check for updates button belongs on this device.
bool canCheckForUpdates(AppState s) => s.fetchLatest != null;
