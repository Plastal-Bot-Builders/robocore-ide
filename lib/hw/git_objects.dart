// Git's own format, written by RoboCore itself so nobody needs git installed: SHA-1, blobs, trees, commits and the
// index. A project's checkpoints (lib/state/history.dart) are then a real git history in its folder, which GitHub
// Desktop, VS Code or git open as they would any other. No file access here: lib/hw/git_history_native.dart reads
// and writes the .git folder.
import 'dart:convert';
import 'dart:typed_data';

/// The SHA-1 of [data] as 40 hex digits (git names every object by it).
String sha1Hex(List<int> data) => hexOf(sha1(data));

/// The SHA-1 of [data] (FIPS 180-4).
Uint8List sha1(List<int> data) {
  final h = Uint32List.fromList([0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]);
  final len = data.length;
  final total = ((len + 8) ~/ 64 + 1) * 64;
  final msg = Uint8List(total)..setRange(0, len, data);
  msg[len] = 0x80;
  final bd = ByteData.sublistView(msg);
  // The length in bits, 64 bits big-endian (split: the web's integers are 32-bit in bit operations).
  bd.setUint32(total - 8, (len ~/ 0x20000000) & 0xFFFFFFFF);
  bd.setUint32(total - 4, (len * 8) & 0xFFFFFFFF);
  final w = Uint32List(80);
  for (var off = 0; off < total; off += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = bd.getUint32(off + i * 4);
    }
    for (var i = 16; i < 80; i++) {
      w[i] = _rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
    }
    var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
    for (var i = 0; i < 80; i++) {
      final int f, k;
      if (i < 20) {
        f = (b & c) | ((~b & 0xFFFFFFFF) & d);
        k = 0x5A827999;
      } else if (i < 40) {
        f = b ^ c ^ d;
        k = 0x6ED9EBA1;
      } else if (i < 60) {
        f = (b & c) | (b & d) | (c & d);
        k = 0x8F1BBCDC;
      } else {
        f = b ^ c ^ d;
        k = 0xCA62C1D6;
      }
      final t = (_rotl(a, 5) + f + e + k + w[i]) & 0xFFFFFFFF;
      e = d;
      d = c;
      c = _rotl(b, 30);
      b = a;
      a = t;
    }
    h[0] += a;
    h[1] += b;
    h[2] += c;
    h[3] += d;
    h[4] += e;
  }
  final out = ByteData(20);
  for (var i = 0; i < 5; i++) {
    out.setUint32(i * 4, h[i]);
  }
  return out.buffer.asUint8List();
}

int _rotl(int x, int n) => ((x << n) & 0xFFFFFFFF) | (x >> (32 - n));

String hexOf(List<int> bytes) => [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

Uint8List bytesOfHex(String hex) =>
    Uint8List.fromList([for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);

/// An object as git stores it, `<type> <size>\0<body>` (before compressing), and its id: the SHA-1 of exactly that.
({String id, Uint8List raw}) gitObject(String type, List<int> body) {
  final head = utf8.encode('$type ${body.length}\u0000');
  final raw = Uint8List(head.length + body.length)
    ..setRange(0, head.length, head)
    ..setRange(head.length, head.length + body.length, body);
  return (id: sha1Hex(raw), raw: raw);
}

/// Splits a stored object (after decompressing) into its type and body; null if it isn't one.
({String type, Uint8List body})? parseObject(Uint8List raw) {
  final nul = raw.indexOf(0);
  if (nul < 0) return null;
  final head = latin1.decode(raw.sublist(0, nul)).split(' ');
  if (head.length != 2) return null;
  final size = int.tryParse(head[1]);
  final body = Uint8List.sublistView(raw, nul + 1);
  if (size == null || size != body.length) return null;
  return (type: head[0], body: body);
}

int _byBytes(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i] - y[i];
  }
  return x.length - y.length;
}

/// A tree of plain files (name → blob id), in git's order. Projects have no sub-folders.
Uint8List treeBody(Map<String, String> blobs) {
  final b = BytesBuilder(copy: false);
  for (final n in blobs.keys.toList()..sort(_byBytes)) {
    b.add(utf8.encode('100644 $n\u0000'));
    b.add(bytesOfHex(blobs[n]!));
  }
  return b.toBytes();
}

/// A tree's entries: mode, name and object id. Folders (mode 40000) are listed too; callers skip them.
List<({String mode, String name, String id})> parseTree(Uint8List body) {
  final out = <({String mode, String name, String id})>[];
  var i = 0;
  while (i < body.length) {
    final sp = body.indexOf(0x20, i);
    final nul = sp < 0 ? -1 : body.indexOf(0, sp + 1);
    if (sp < 0 || nul < 0 || nul + 21 > body.length) break;
    out.add((
      mode: latin1.decode(body.sublist(i, sp)),
      name: utf8.decode(body.sublist(sp + 1, nul), allowMalformed: true),
      id: hexOf(body.sublist(nul + 1, nul + 21)),
    ));
    i = nul + 21;
  }
  return out;
}

/// `Name <email> 1733650000 +0200`: who, and when in their time zone.
String gitSignature(String name, String email, DateTime when) {
  final off = when.timeZoneOffset;
  final m = off.inMinutes.abs();
  final tz = '${off.isNegative ? '-' : '+'}${(m ~/ 60).toString().padLeft(2, '0')}${(m % 60).toString().padLeft(2, '0')}';
  final clean = name.replaceAll(RegExp(r'[<>\n]'), '').trim();
  return '${clean.isEmpty ? 'RoboCore' : clean} <$email> ${when.millisecondsSinceEpoch ~/ 1000} $tz';
}

/// A commit: the files ([tree]), the one before ([parent]), who and when, and the message.
Uint8List commitBody({required String tree, String? parent, required String author, required String committer, required String message}) {
  final m = message.endsWith('\n') ? message : '$message\n';
  return Uint8List.fromList(utf8.encode([
    'tree $tree',
    if (parent != null) 'parent $parent',
    'author $author',
    'committer $committer',
    '',
    m,
  ].join('\n')));
}

class GitCommit {
  const GitCommit({required this.tree, required this.parents, required this.time, required this.message});
  final String tree;
  final List<String> parents;

  /// When it was committed.
  final DateTime time;
  final String message;
}

/// A commit's tree, parents, time and message; null if it isn't a commit.
GitCommit? parseCommit(Uint8List body) {
  final text = utf8.decode(body, allowMalformed: true);
  final split = text.indexOf('\n\n');
  final head = split < 0 ? text : text.substring(0, split);
  String? tree;
  final parents = <String>[];
  var time = DateTime.fromMillisecondsSinceEpoch(0);
  for (final line in head.split('\n')) {
    if (line.startsWith('tree ')) tree = line.substring(5).trim();
    if (line.startsWith('parent ')) parents.add(line.substring(7).trim());
    if (line.startsWith('committer ')) {
      final m = RegExp(r'> (\d+) [+-]\d{4}$').firstMatch(line);
      if (m != null) time = DateTime.fromMillisecondsSinceEpoch(int.parse(m[1]!) * 1000);
    }
  }
  if (tree == null) return null;
  return GitCommit(tree: tree, parents: parents, time: time, message: split < 0 ? '' : text.substring(split + 2));
}

/// The index (.git/index, version 2) for a folder whose files are exactly [files] (name → blob id and size), so git
/// sees the working folder as matching the last commit. The file times are left at 0: git then checks the files'
/// contents once, and finds them the same.
Uint8List indexBody(Map<String, ({String id, int size})> files) {
  final b = BytesBuilder(copy: false);
  final head = ByteData(12)
    ..setUint32(0, 0x44495243) // DIRC
    ..setUint32(4, 2)
    ..setUint32(8, files.length);
  b.add(head.buffer.asUint8List());
  for (final n in files.keys.toList()..sort(_byBytes)) {
    final name = utf8.encode(n);
    final e = Uint8List(62);
    final fixed = ByteData.sublistView(e)
      ..setUint32(24, 0x81A4) // mode 100644
      ..setUint32(36, files[n]!.size & 0xFFFFFFFF);
    e.setRange(40, 60, bytesOfHex(files[n]!.id));
    fixed.setUint16(60, name.length < 0xFFF ? name.length : 0xFFF);
    b.add(e);
    b.add(name);
    // At least one NUL after the name, and the entry a multiple of 8 bytes long.
    b.add(Uint8List(8 - (62 + name.length) % 8));
  }
  final body = b.toBytes();
  return Uint8List.fromList([...body, ...sha1(body)]);
}
