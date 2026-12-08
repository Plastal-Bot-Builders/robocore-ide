// "A new version is out": comparing versions, reading RoboCore's latest.json (and GitHub's latest release when it
// can't be read), the notes in plain words, Skip this version, Check for updates, and the notice in the app.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:robocore_ide/hw/update_check.dart';
import 'package:robocore_ide/state/app_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A latest.json as the website serves it.
String _file({String latest = '1.0.15', String page = kDownloadPage, List<Object?>? releases}) => jsonEncode({
      'schema': 1,
      'latest': latest,
      'page': page,
      'releases': releases ??
          [
            {
              'version': '1.0.14',
              'date': '2026-12-10',
              'new': ['Check for updates in Settings.'],
              'fixed': ['The Uno upload no longer stops at 99 %.'],
            },
            {
              'version': '1.0.15',
              'date': '2026-12-20',
              'new': ['Sonar blocks.'],
              'changed': ['Bigger blocks on small screens.'],
            },
            {
              'version': '1.0.13',
              'date': '2026-12-03',
              'fixed': ['Cog answers in blocks again.'],
            },
          ],
    });

UpdateInfo _info(String version, {String url = kDownloadPage, List<ReleaseNotes> releases = const []}) =>
    UpdateInfo(version: version, url: url, releases: releases);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('versions compare part by part, and anything else is never newer', () {
    expect(isNewerVersion('1.0.2', '1.0.1'), isTrue);
    expect(isNewerVersion('1.1.0', '1.0.9'), isTrue);
    expect(isNewerVersion('1.0.10', '1.0.9'), isTrue);
    expect(isNewerVersion('2.0.0', '1.9.9'), isTrue);
    expect(isNewerVersion('1.0.1', '1.0.1'), isFalse);
    expect(isNewerVersion('1.0.0', '1.0.1'), isFalse);
    expect(isNewerVersion('1.0.2+5', '1.0.1'), isTrue);
    expect(isNewerVersion('nightly', '1.0.1'), isFalse);
    expect(isNewerVersion('1.0', '1.0.1'), isFalse);
  });

  group('latest.json', () {
    test('is read with its notes, newest first', () {
      final info = parseUpdateInfo(_file())!;
      expect(info.version, '1.0.15');
      expect(info.url, kDownloadPage);
      expect([for (final r in info.releases) r.version], ['1.0.15', '1.0.14', '1.0.13']);
      final r14 = info.notesFor('1.0.14')!;
      expect(r14.date, '2026-12-10');
      expect(r14.added, ['Check for updates in Settings.']);
      expect(r14.changed, isEmpty);
      expect(r14.fixed, ['The Uno upload no longer stops at 99 %.']);
      expect(info.notesFor('1.0.9'), isNull);
    });

    test('someone a few versions behind sees every newer release; someone up to date sees none', () {
      final info = parseUpdateInfo(_file())!;
      expect([for (final r in info.notesSince('1.0.13')) r.version], ['1.0.15', '1.0.14']);
      expect([for (final r in info.notesSince('1.0.14')) r.version], ['1.0.15']);
      expect(info.notesSince('1.0.15'), isEmpty);
    });

    test('anything that is not that file is ignored', () {
      expect(parseUpdateInfo('not json'), isNull);
      expect(parseUpdateInfo('[]'), isNull);
      expect(parseUpdateInfo(jsonEncode({'latest': '1.0.14'})), isNull, reason: 'no schema');
      expect(parseUpdateInfo(jsonEncode({'schema': 2, 'latest': '1.0.14'})), isNull, reason: 'a later format');
      expect(parseUpdateInfo(jsonEncode({'schema': 1, 'latest': 'soon'})), isNull);
      // No releases is still a version to offer, just without notes.
      final bare = parseUpdateInfo(jsonEncode({'schema': 1, 'latest': '1.0.14'}))!;
      expect(bare.version, '1.0.14');
      expect(bare.url, kDownloadPage);
      expect(bare.releases, isEmpty);
    });

    test('a damaged file cannot send people elsewhere or flood the dialog', () {
      // Download links only lead to RoboCore's website or its GitHub releases.
      for (final page in [
        'https://example.com/robocore.dmg',
        'http://www.plastalbotbuilders.com/robocore/download',
        'https://github.com/someone/else/releases',
        'javascript:alert(1)',
      ]) {
        expect(parseUpdateInfo(_file(page: page))!.url, kDownloadPage, reason: page);
      }
      expect(parseUpdateInfo(_file(page: 'https://github.com/$kReleasesRepo/releases/tag/v1.0.15'))!.url, endsWith('/v1.0.15'));

      final long = 'x' * 1000;
      final info = parseUpdateInfo(_file(releases: [
        {
          'version': '1.0.15',
          'date': 'next week',
          'new': [long, 42, '', '  ', for (var i = 0; i < 50; i++) 'item $i'],
        },
        {
          'version': 'beta',
          'new': ['ignored'],
        },
        'not a release',
        for (var i = 0; i < 40; i++)
          {
            'version': '0.0.$i',
            'fixed': ['old'],
          },
      ]))!;
      final r = info.notesFor('1.0.15')!;
      expect(r.date, '', reason: 'a date that is not like 2026-12-20 is dropped');
      expect(r.added.first.length, 401, reason: '400 characters and an ellipsis');
      expect(r.added.length, lessThanOrEqualTo(30));
      expect(r.added, isNot(contains('')));
      expect(info.notesFor('beta'), isNull);
      expect(info.releases.length, lessThanOrEqualTo(20));
    });

    test('the release day reads as words', () {
      expect(releaseDay('2026-12-10'), '10 December 2026');
      expect(releaseDay('2027-01-03'), '3 January 2027');
      expect(releaseDay('2026-13-01'), '');
      expect(releaseDay(''), '');
    });

    test('is asked first; GitHub only when it cannot be read', () async {
      final asked = <String>[];
      final ok = MockClient((r) async {
        asked.add(r.url.host);
        return http.Response(_file(), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final own = await fetchUpdateInfo(client: ok);
      expect(own?.version, '1.0.15');
      expect(own?.releases, hasLength(3));
      expect(asked, ['www.plastalbotbuilders.com']);

      asked.clear();
      final fallback = MockClient((r) async {
        asked.add(r.url.host);
        if (r.url.host == 'www.plastalbotbuilders.com') return http.Response('missing', 404);
        return http.Response(jsonEncode({'tag_name': 'v1.0.14', 'html_url': 'https://github.com/$kReleasesRepo/releases/tag/v1.0.14'}), 200);
      });
      final gh = await fetchUpdateInfo(client: fallback);
      expect(asked, ['www.plastalbotbuilders.com', 'api.github.com']);
      expect(gh?.version, '1.0.14');
      expect(gh?.url, endsWith('/v1.0.14'));
      expect(gh?.releases, isEmpty, reason: 'GitHub has no plain-words notes for the dialog');

      expect(await fetchUpdateInfo(client: MockClient((_) async => throw http.ClientException('offline'))), isNull);
      expect(await fetchUpdateInfo(client: MockClient((_) async => http.Response('{}', 200))), isNull);
    });
  });

  test('the latest release is read from GitHub without its "v"', () async {
    final client = MockClient((r) async {
      expect(r.url.path, '/repos/$kReleasesRepo/releases/latest');
      return http.Response(
          jsonEncode({'tag_name': 'v1.0.2', 'html_url': 'https://github.com/$kReleasesRepo/releases/tag/v1.0.2', 'draft': false}), 200);
    });
    final r = await fetchLatestRelease(client: client);
    expect(r?.version, '1.0.2');
    expect(r?.url, 'https://github.com/$kReleasesRepo/releases/tag/v1.0.2');
  });

  test('offline, rate-limited or odd answers from GitHub give no update', () async {
    expect(await fetchLatestRelease(client: MockClient((_) async => http.Response('limit', 403))), isNull);
    expect(await fetchLatestRelease(client: MockClient((_) async => throw http.ClientException('offline'))), isNull);
    expect(await fetchLatestRelease(client: MockClient((_) async => http.Response('not json', 200))), isNull);
    expect(await fetchLatestRelease(client: MockClient((_) async => http.Response(jsonEncode({'tag_name': 'latest'}), 200))), isNull);
    // A link that isn't GitHub's falls back to the releases page.
    final r = await fetchLatestRelease(
        client: MockClient((_) async => http.Response(jsonEncode({'tag_name': 'v9.0.0', 'html_url': 'https://example.com/x'}), 200)));
    expect(r?.url, kReleasesPage);
  });

  test('a newer release shows the update banner with its notes; the same version shows nothing', () async {
    final s = AppState();
    expect(await s.checkForUpdate('1.0.1', () async => _info('1.0.1')), 'latest');
    expect(s.updateVersion, isNull);
    expect(s.toast, isNull);

    expect(await s.checkForUpdate('1.0.1', () async => null), 'failed');
    expect(s.updateVersion, isNull);
    expect(s.toast, isNull, reason: 'the check at start fails quietly');

    const notes = [
      ReleaseNotes(version: '1.0.3', added: ['C']),
      ReleaseNotes(version: '1.0.2', fixed: ['B']),
      ReleaseNotes(version: '1.0.1', fixed: ['A']),
    ];
    final answer = await s.checkForUpdate(
        '1.0.1', () async => _info('1.0.3', url: 'https://github.com/$kReleasesRepo/releases/tag/v1.0.3', releases: notes));
    expect(answer, 'newer');
    expect(s.updateVersion, '1.0.3');
    expect(s.updateUrl, endsWith('/v1.0.3'));
    expect([for (final n in s.updateNotes) n.version], ['1.0.3', '1.0.2'], reason: 'what this app has not got yet');
    expect(s.updateDismissed, isFalse, reason: 'the banner shows');
    expect(s.appVersion, '1.0.1');

    String? opened;
    s.openUrl = (url) async {
      opened = url;
      return true;
    };
    await s.openUpdate();
    expect(opened, s.updateUrl);
    s.closeToast();
  });

  test('Skip this version: the start check keeps quiet about it, Check for updates still finds it, the next one shows', () async {
    SharedPreferences.setMockInitialValues({});
    final s = AppState();
    await s.load();
    s.sim.stop();

    expect(await s.checkForUpdate('1.0.13', () async => _info('1.0.14')), 'newer');
    await s.skipUpdate();
    expect(s.updateVersion, isNull);
    expect(s.updateNotes, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('rc-skipped-update'), '1.0.14');

    // The next start: nothing.
    expect(await s.checkForUpdate('1.0.13', () async => _info('1.0.14')), 'skipped');
    expect(s.updateVersion, isNull);

    // Check for updates (Settings or About) asks anyway.
    s.fetchLatest = () async => _info('1.0.14');
    expect(await s.checkForUpdateNow(), 'newer');
    expect(s.updateVersion, '1.0.14');
    expect(s.checkingUpdate, isFalse);

    // A later version is not the skipped one.
    await s.skipUpdate();
    expect(await s.checkForUpdate('1.0.13', () async => _info('1.0.15')), 'newer');
    expect(s.updateVersion, '1.0.15');
  });

  test('Check for updates says whether this is the latest, or that it could not ask', () async {
    final s = AppState();
    expect(await s.checkForUpdateNow(), 'latest', reason: 'the web app has nothing to ask (and is always the latest)');

    s.appVersion = '1.0.13';
    var calls = 0;
    s.fetchLatest = () async {
      calls++;
      return calls == 1 ? null : _info('1.0.13');
    };
    expect(await s.checkForUpdateNow(), 'failed');
    expect(await s.checkForUpdateNow(), 'latest');
    expect(s.updateVersion, isNull);
  });

  test('What is new in this version: the notes already read, or read now', () async {
    final s = AppState();
    expect(await s.notesForThisVersion(), isNull, reason: 'no version known');

    s.appVersion = '1.0.14';
    var asked = 0;
    s.fetchLatest = () async {
      asked++;
      return parseUpdateInfo(_file());
    };
    final n = await s.notesForThisVersion();
    expect(n?.version, '1.0.14');
    expect(n?.added, ['Check for updates in Settings.']);
    expect(asked, 1);
    await s.notesForThisVersion();
    expect(asked, 1, reason: 'kept from the first answer');

    s.appVersion = '1.0.2';
    expect(await s.notesForThisVersion(), isNull, reason: 'the file has no notes for it');
  });

  test('Update now: where the app cannot update itself it opens the download page', () async {
    final s = AppState();
    await s.checkForUpdate('1.0.5', () async => _info('1.0.6', url: 'https://github.com/$kReleasesRepo/releases/tag/v1.0.6'));
    String? opened;
    s.openUrl = (url) async {
      opened = url;
      return true;
    };
    await s.updateNow();
    expect(opened, endsWith('/v1.0.6'));
    expect(s.updatePhase, '');
  });

  test('Update now downloads, then Restart and update runs the installer; Later hides the banner', () async {
    SharedPreferences.setMockInitialValues({});
    final s = AppState();
    await s.load();
    s.sim.stop();
    await s.checkForUpdate('1.0.5', () async => _info('1.0.6', url: kReleasesPage));
    s.dismissUpdate();
    expect(s.updateDismissed, isTrue);
    s.showUpdate();
    expect(s.updateDismissed, isFalse);

    final seen = <double?>[];
    s.downloadUpdate = (v, onProgress, {cancelled}) async {
      expect(v, '1.0.6');
      onProgress(5, 10);
      seen.add(s.updateProgress);
      onProgress(10, 10);
      return r'C:\Temp\RoboCore-Setup-1.0.6.exe';
    };
    String? ran;
    s.installUpdate = (path) async => ran = path;
    await s.updateNow();
    expect(seen, [0.5]);
    expect(s.updatePhase, 'ready');
    await s.restartAndUpdate();
    expect(ran, endsWith('RoboCore-Setup-1.0.6.exe'));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('rc-updating-to'), '1.0.6');

    // The next start, on 1.0.6: "You're up to date" once.
    s.checkJustUpdated('1.0.6');
    expect(s.justUpdated, '1.0.6');
    expect(prefs.getString('rc-updating-to'), isNull);
  });

  test('a failed download says so and can be tried again', () async {
    final s = AppState();
    await s.checkForUpdate('1.0.5', () async => _info('1.0.6', url: kReleasesPage));
    s.downloadUpdate = (v, onProgress, {cancelled}) async => null;
    await s.updateNow();
    expect(s.updatePhase, 'failed');
  });
}
