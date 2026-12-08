// History in the project menu (lib/ui/history_dialog.dart): Save checkpoint with a note, the list, Compare (lines taken
// out and put in) and Go back with its confirm dialog.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:robocore_ide/data/catalog.dart';
import 'package:robocore_ide/main.dart';
import 'package:robocore_ide/state/app_state.dart';
import 'package:robocore_ide/state/history.dart';
import 'package:robocore_ide/state/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<AppState> _start(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  await tester.binding.setSurfaceSize(const Size(1800, 1000));
  late AppState state;
  await tester.runAsync(() async {
    state = AppState();
    await state.load();
  });
  state.setProfile(name: 'Thandi Mokoena', school: 'Grade 7B');
  final p = projectFrom(exampleById('blink'), name: 'Blink LED', mode: 'code')..codeEdited = true;
  state.projects.add(p);
  await tester.pumpWidget(RoboCoreApp(state: state));
  await tester.pump(const Duration(milliseconds: 100));
  state.openProject(p.id);
  await _settle(tester);
  return state;
}

Future<void> _stop(WidgetTester tester, AppState state) async {
  state.sim.stop();
  state.closeToast();
  await tester.pump(const Duration(seconds: 5));
  await tester.binding.setSurfaceSize(null);
}

Future<void> _settle(WidgetTester tester) => tester.pumpAndSettle(const Duration(milliseconds: 50));

Future<void> _openHistory(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Project menu'));
  await _settle(tester);
  await tester.tap(find.text('History…'));
  await _settle(tester);
}

void main() {
  testWidgets('History: save a checkpoint with a note, compare it with now, go back to it', (tester) async {
    final s = await _start(tester);
    final p = s.cur!;
    final original = p.files.first.content;
    await _openHistory(tester);
    expect(find.text('HISTORY'), findsOneWidget);
    expect(find.text('No checkpoints yet. Upload your project, or save one above.'), findsOneWidget);
    expect(find.textContaining('Kept in the app on this computer'), findsOneWidget, reason: 'no projects folder here');

    await tester.enterText(find.byType(TextField).last, 'LED blinks every second');
    await tester.tap(find.text('Save checkpoint'));
    await _settle(tester);
    expect(find.text('LED blinks every second'), findsOneWidget);
    expect(find.textContaining('Today, '), findsOneWidget);
    expect(find.text('No checkpoints yet. Upload your project, or save one above.'), findsNothing);
    await tester.tap(find.text('Done'));
    await _settle(tester);

    // A change after the checkpoint.
    p.files.first.content = original.replaceFirst('delay(1000);', 'delay(200);');
    expect(p.files.first.content, isNot(original), reason: 'the example has delay(1000)');
    s.touch(p, immediate: true);
    await _settle(tester);

    await _openHistory(tester);
    await tester.tap(find.text('Compare'));
    await _settle(tester);
    expect(find.text('COMPARE'), findsOneWidget);
    expect(find.text(p.files.first.name), findsWidgets);
    expect(find.text('1 put in, 1 taken out'), findsOneWidget);
    expect(find.textContaining('delay(1000);'), findsWidgets, reason: 'the line taken out');
    expect(find.textContaining('delay(200);'), findsWidgets, reason: 'the line put in');
    expect(find.text('−'), findsWidgets);
    expect(find.text('+'), findsWidgets);

    await tester.tap(find.text('Go back to this'));
    await _settle(tester);
    expect(find.text('GO BACK?'), findsOneWidget);
    await tester.tap(find.text('Go back').last); // the confirm dialog's, on top
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await _settle(tester);
    expect(s.cur!.files.first.content, original);
    expect(find.text('COMPARE'), findsNothing);
    expect(find.text('HISTORY'), findsNothing);

    final titles = [for (final c in await tester.runAsync(() => s.checkpoints(s.cur!)) ?? <Checkpoint>[]) c.title];
    expect(titles.length, 3);
    expect(titles[1], 'Before going back');
    expect(titles[2], 'LED blinks every second');
    await _stop(tester, s);
  });

  testWidgets('Compare says so when nothing changed', (tester) async {
    final s = await _start(tester);
    await tester.runAsync(() => s.checkpoint(s.cur!, note: 'Same'));
    await _openHistory(tester);
    await tester.tap(find.text('Compare'));
    await _settle(tester);
    expect(find.text('Nothing has changed since this checkpoint.'), findsOneWidget);
    await _stop(tester, s);
  });
}
