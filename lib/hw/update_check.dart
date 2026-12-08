// "A new version is out": the desktop and Android apps ask, once when they start (and when someone presses "Check
// for updates"), for the latest version. They read RoboCore's own small file on the website first
// (www.plastalbotbuilders.com/robocore/latest.json, written for each release with notes in plain words), and only if
// that can't be read, GitHub's latest release. The web app needs no check (it is always the latest), and a failed
// automatic check is silent: the app works the same, it just doesn't mention an update.
import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// The repository whose releases the apps come from.
const kReleasesRepo = 'Plastal-Bot-Builders/robocore-ide';

/// The page people download a release from.
const kReleasesPage = 'https://github.com/$kReleasesRepo/releases/latest';

/// RoboCore's own "latest version" file (the website repo's public/robocore/latest.json). Served by Cloudflare, so a
/// school lab of many computers on one connection never meets GitHub's limit of 60 questions an hour.
const kLatestInfoUrl = 'https://www.plastalbotbuilders.com/robocore/latest.json';

/// The website's download page: it offers the right file for each computer.
const kDownloadPage = 'https://www.plastalbotbuilders.com/robocore/download';

/// What changed in one release, in plain words: what is new, what works differently, what was fixed.
class ReleaseNotes {
  const ReleaseNotes({required this.version, this.date = '', this.added = const [], this.changed = const [], this.fixed = const []});
  final String version;

  /// The release day as written in the file (2026-12-10), or ''.
  final String date;
  final List<String> added;
  final List<String> changed;
  final List<String> fixed;

  bool get isEmpty => added.isEmpty && changed.isEmpty && fixed.isEmpty;
}

/// The newest version, where to get it, and the notes of the releases the file lists (newest first).
class UpdateInfo {
  const UpdateInfo({required this.version, required this.url, this.releases = const []});
  final String version;
  final String url;
  final List<ReleaseNotes> releases;

  /// The notes of every release newer than [current] (someone who skipped a few sees them all), newest first.
  List<ReleaseNotes> notesSince(String current) => [for (final r in releases) if (isNewerVersion(r.version, current)) r];

  /// The notes of exactly [version], or null.
  ReleaseNotes? notesFor(String version) {
    for (final r in releases) {
      if (r.version == version) return r;
    }
    return null;
  }
}

/// The newest version: RoboCore's own file first ([kLatestInfoUrl]), then GitHub's latest release (no notes).
/// Null when neither can be read.
Future<UpdateInfo?> fetchUpdateInfo({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final own = await _fetchOwnInfo(c);
    if (own != null) return own;
    final gh = await fetchLatestRelease(client: c);
    return gh == null ? null : UpdateInfo(version: gh.version, url: gh.url);
  } finally {
    if (client == null) c.close();
  }
}

Future<UpdateInfo?> _fetchOwnInfo(http.Client c) async {
  try {
    final r = await c.get(Uri.parse(kLatestInfoUrl), headers: const {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    return parseUpdateInfo(utf8.decode(r.bodyBytes));
  } catch (_) {
    return null;
  }
}

/// Reads latest.json: {"schema": 1, "latest": "1.0.14", "page": "https://…", "releases": [{"version": "1.0.14",
/// "date": "2026-12-10", "new": ["…"], "changed": ["…"], "fixed": ["…"]}, …]}. Null if it isn't that. The text is only
/// ever shown as plain text, and is kept to a sensible size, so a damaged file can't flood the dialog.
UpdateInfo? parseUpdateInfo(String body) {
  try {
    final j = jsonDecode(body);
    if (j is! Map || j['schema'] != 1) return null;
    final latest = '${j['latest'] ?? ''}'.trim();
    if (parseVersion(latest) == null) return null;
    final page = '${j['page'] ?? ''}';
    final url = _trustedPage(page) ? page : kDownloadPage;
    final releases = <ReleaseNotes>[];
    final list = j['releases'];
    if (list is List) {
      for (final e in list.take(20)) {
        if (e is! Map) continue;
        final v = '${e['version'] ?? ''}'.trim();
        if (parseVersion(v) == null) continue;
        List<String> items(Object? x) => x is List
            ? [for (final t in x.take(30)) if (t is String && t.trim().isNotEmpty) t.trim().length > 400 ? '${t.trim().substring(0, 400)}…' : t.trim()]
            : const [];
        final date = '${e['date'] ?? ''}'.trim();
        releases.add(ReleaseNotes(
          version: v,
          date: RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ? date : '',
          added: items(e['new']),
          changed: items(e['changed']),
          fixed: items(e['fixed']),
        ));
      }
    }
    releases.sort((a, b) => isNewerVersion(a.version, b.version) ? -1 : (isNewerVersion(b.version, a.version) ? 1 : 0));
    return UpdateInfo(version: latest, url: url, releases: releases);
  } catch (_) {
    return null;
  }
}

/// Download links may only lead to RoboCore's website or its GitHub releases.
bool _trustedPage(String url) {
  final u = Uri.tryParse(url);
  if (u == null || u.scheme != 'https') return false;
  return u.host == 'www.plastalbotbuilders.com' || u.host == 'plastalbotbuilders.com' || (u.host == 'github.com' && u.path.startsWith('/$kReleasesRepo/'));
}

/// 2026-12-10 → "10 December 2026"; anything else → ''.
String releaseDay(String date) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(date);
  if (m == null) return '';
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  final month = int.parse(m[2]!), day = int.parse(m[3]!);
  if (month < 1 || month > 12) return '';
  return '$day ${months[month - 1]} ${m[1]}';
}

/// The newest published release: its version without the "v" (1.0.2) and its page, or null when it can't be read.
Future<({String version, String url})?> fetchLatestRelease({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(Uri.parse('https://api.github.com/repos/$kReleasesRepo/releases/latest'),
            headers: const {'Accept': 'application/vnd.github+json'})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    final j = jsonDecode(r.body);
    if (j is! Map || j['draft'] == true || j['prerelease'] == true) return null;
    final tag = '${j['tag_name'] ?? ''}'.trim();
    final v = tag.startsWith('v') ? tag.substring(1) : tag;
    if (parseVersion(v) == null) return null;
    final url = '${j['html_url'] ?? ''}';
    return (version: v, url: url.startsWith('https://github.com/') ? url : kReleasesPage);
  } catch (_) {
    return null;
  } finally {
    if (client == null) c.close();
  }
}

/// 1.0.2 → [1, 0, 2]; anything else (a build number after "+" is ignored) → null.
List<int>? parseVersion(String v) {
  final parts = v.split('+').first.split('.');
  if (parts.length != 3) return null;
  final n = parts.map(int.tryParse).toList();
  return n.contains(null) ? null : n.cast<int>();
}

/// Whether [latest] is newer than [current] (both like 1.0.2).
bool isNewerVersion(String latest, String current) {
  final a = parseVersion(latest), b = parseVersion(current);
  if (a == null || b == null) return false;
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}
