// The update notice people see: the banner's What's new opens the notes with Skip this version / Not now / Download,
// Settings → General has Check for updates, and About has Check for updates and What's new (lib/ui/update_dialog.dart).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robocore_ide/hw/update_check.dart';
import 'package:robocore_ide/main.dart';
import 'package:robocore_ide/state/app_state.dart';
import 'package:robocore_ide/ui/account.dart' show showAboutRoboCoreDialog;
import 'package:shared_preferences/shared_preferences.dart';

const _notes = UpdateInfo(version: '1.0.15', url: kDownloadPage, releases: [
  ReleaseNotes(version: '1.0.15', date: '2026-12-20', added: ['Sonar blocks.']),
  ReleaseNotes(version: '1.0.14', date: '2026-12-10', fixed: ['The Uno upload no longer stops at 99 %.']),
  ReleaseNotes(version: '1.0.13', date: '2026-12-03', fixed: ['Cog answers in blocks again.']),
]);

Future<AppState> _start(WidgetTester tester, {UpdateInfo? latest = _notes}) async {
  SharedPreferences.setMockInitialValues({});
  await tester.binding.setSurfaceSize(const Size(1800, 1000));
  late AppState state;
  await tester.runAsync(() async {
    state = AppState();
    await state.load();
  });
  state.setProfile(name: 'Thandi Mokoena', school: 'Grade 7B');
  // As main.dart sets up the installed apps.
  state.appVersion = '1.0.13';
  state.fetchLatest = () async => latest;
  await tester.pumpWidget(RoboCoreApp(state: state));
  await tester.pump(const Duration(milliseconds: 100));
  return state;
}

Future<void> _stop(WidgetTester tester, AppState state) async {
  state.sim.stop();
  state.closeToast();
  await tester.pump(const Duration(seconds: 5));
  await tester.binding.setSurfaceSize(null);
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(const Duration(milliseconds: 50));

void main() {
  testWidgets('the banner\'s What\'s new shows the notes of every newer version; Skip this version hides it for good', (tester) async {
    final state = await _start(tester);
    await state.checkForUpdate('1.0.13', state.fetchLatest!);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('RoboCore 1.0.15 is ready'), findsOneWidget, reason: 'the banner');
    expect(find.text('Download'), findsOneWidget, reason: 'the Mac app opens the download page');

    await tester.tap(find.text('What’s new'));
    await _settle(tester);
    expect(find.text('ROBOCORE 1.0.15 IS READY'), findsOneWidget, reason: 'the dialog');
    expect(find.text('1.0.15 · 20 December 2026'), findsOneWidget);
    expect(find.text('1.0.14 · 10 December 2026'), findsOneWidget);
    expect(find.text('Sonar blocks.'), findsOneWidget);
    expect(find.text('The Uno upload no longer stops at 99 %.'), findsOneWidget);
    expect(find.text('Cog answers in blocks again.'), findsNothing, reason: 'this app already has 1.0.13');
    expect(find.text('NEW'), findsOneWidget);
    expect(find.text('FIXED'), findsOneWidget);
    for (final b in ['Skip this version', 'Not now']) {
      expect(find.text(b), findsOneWidget);
    }

    await tester.tap(find.text('Skip this version'));
    await _settle(tester);
    expect(find.text('ROBOCORE 1.0.15 IS READY'), findsNothing);
    expect(find.text('RoboCore 1.0.15 is ready'), findsNothing, reason: 'the banner has gone');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('rc-skipped-update'), '1.0.15');

    await _stop(tester, state);
  });

  testWidgets('Not now closes the notes and hides the banner until the next start', (tester) async {
    final state = await _start(tester);
    await state.checkForUpdate('1.0.13', state.fetchLatest!);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('What’s new'));
    await _settle(tester);
    await tester.tap(find.text('Not now'));
    await _settle(tester);
    expect(state.updateDismissed, isTrue);
    expect(state.updateVersion, '1.0.15', reason: 'still offered, from the small top-bar button');
    expect(find.text('RoboCore 1.0.15 is ready'), findsNothing);

    await _stop(tester, state);
  });

  testWidgets('Settings: Check for updates says this is the latest', (tester) async {
    final state = await _start(tester, latest: const UpdateInfo(version: '1.0.13', url: kDownloadPage));
    state.go(Screen.settings);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('You have RoboCore 1.0.13. It looks for a newer one when it starts.'), findsOneWidget);
    await tester.ensureVisible(find.text('Check for updates'));
    await tester.pump();
    await tester.tap(find.text('Check for updates'));
    await tester.pump();
    await tester.pump();
    expect(state.toast, 'You have the latest version');
    expect(state.toastBody, 'RoboCore 1.0.13 is the newest.');

    await _stop(tester, state);
  });

  testWidgets('Settings: Check for updates finds a newer version, even a skipped one, and shows its notes', (tester) async {
    final state = await _start(tester);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('rc-skipped-update', '1.0.15');
    state.go(Screen.settings);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(find.text('Check for updates'));
    await tester.pump();
    await tester.tap(find.text('Check for updates'));
    await _settle(tester);
    expect(find.text('ROBOCORE 1.0.15 IS READY'), findsOneWidget);
    expect(find.text('Sonar blocks.'), findsOneWidget);
    await tester.tap(find.text('Not now'));
    await _settle(tester);

    await _stop(tester, state);
  });

  testWidgets('Settings: Check for updates says when it could not ask', (tester) async {
    final state = await _start(tester, latest: null);
    state.go(Screen.settings);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.ensureVisible(find.text('Check for updates'));
    await tester.pump();
    await tester.tap(find.text('Check for updates'));
    await tester.pump();
    await tester.pump();
    expect(state.toast, 'Couldn’t check for updates');
    expect(state.toastError, isTrue);

    await _stop(tester, state);
  });

  testWidgets('About: What\'s new shows this version\'s notes', (tester) async {
    final state = await _start(tester);
    showAboutRoboCoreDialog(tester.element(find.byType(Scaffold).first));
    await _settle(tester);
    expect(find.text('Designed and built in Zambia by Plastal-Bot Builders.'), findsOneWidget);
    expect(find.text('Check for updates'), findsOneWidget);
    state.appVersion = '1.0.14';
    await tester.tap(find.text('What’s new'));
    await _settle(tester);
    expect(find.text('WHAT’S NEW IN ROBOCORE 1.0.14'), findsOneWidget);
    expect(find.text('Released 10 December 2026.'), findsOneWidget);
    expect(find.text('The Uno upload no longer stops at 99 %.'), findsOneWidget);
    expect(find.text('Sonar blocks.'), findsNothing, reason: 'only this version');
    await tester.tap(find.text('Done').last);
    await _settle(tester);

    await _stop(tester, state);
  });

  testWidgets('the web app has no Check for updates (it is always the latest)', (tester) async {
    final state = await _start(tester);
    state.fetchLatest = null;
    state.go(Screen.settings);
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Check for updates'), findsNothing);
    expect(find.text('Updates'), findsNothing);

    await _stop(tester, state);
  });
}
