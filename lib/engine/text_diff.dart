// What changed between two versions of a file, line by line (History → Compare): the lines taken out and the lines
// put in, with a few unchanged lines around each change.
import 'dart:typed_data';

enum DiffKind { same, removed, added }

class DiffLine {
  const DiffLine(this.kind, this.text, {this.oldNo, this.newNo});
  final DiffKind kind;
  final String text;

  /// Its line number in the old version (same, removed) and in the new one (same, added), from 1.
  final int? oldNo, newNo;
}

/// Unchanged lines left out between two changes.
class DiffGap {
  const DiffGap(this.lines);
  final int lines;
}

List<String> _lines(String s) {
  if (s.isEmpty) return const [];
  final l = s.replaceAll('\r\n', '\n').split('\n');
  if (l.last.isEmpty) l.removeLast(); // the newline at the end of the file
  return l;
}

/// Every line of [before] and [after], each marked same, removed or added (removed lines before added ones).
/// Big files with big changes are shown as all removed, then all added, rather than taking long.
List<DiffLine> diffLines(String before, String after) {
  final a = _lines(before), b = _lines(after);
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var endA = a.length, endB = b.length;
  while (endA > start && endB > start && a[endA - 1] == b[endB - 1]) {
    endA--;
    endB--;
  }
  final out = <DiffLine>[
    for (var i = 0; i < start; i++) DiffLine(DiffKind.same, a[i], oldNo: i + 1, newNo: i + 1),
  ];
  final n = endA - start, m = endB - start;
  if (n * m > 4000000) {
    for (var i = start; i < endA; i++) {
      out.add(DiffLine(DiffKind.removed, a[i], oldNo: i + 1));
    }
    for (var j = start; j < endB; j++) {
      out.add(DiffLine(DiffKind.added, b[j], newNo: j + 1));
    }
  } else {
    // Longest common subsequence of the middle, from the end, so the walk forward can read it.
    final w = m + 1;
    final lcs = Uint16List((n + 1) * w);
    for (var i = n - 1; i >= 0; i--) {
      for (var j = m - 1; j >= 0; j--) {
        lcs[i * w + j] = a[start + i] == b[start + j]
            ? lcs[(i + 1) * w + j + 1] + 1
            : (lcs[(i + 1) * w + j] >= lcs[i * w + j + 1] ? lcs[(i + 1) * w + j] : lcs[i * w + j + 1]);
      }
    }
    var i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a[start + i] == b[start + j]) {
        out.add(DiffLine(DiffKind.same, a[start + i], oldNo: start + i + 1, newNo: start + j + 1));
        i++;
        j++;
      } else if (j >= m || (i < n && lcs[(i + 1) * w + j] >= lcs[i * w + j + 1])) {
        out.add(DiffLine(DiffKind.removed, a[start + i], oldNo: start + i + 1));
        i++;
      } else {
        out.add(DiffLine(DiffKind.added, b[start + j], newNo: start + j + 1));
        j++;
      }
    }
  }
  for (var k = 0; k < a.length - endA; k++) {
    out.add(DiffLine(DiffKind.same, a[endA + k], oldNo: endA + k + 1, newNo: endB + k + 1));
  }
  return out;
}

/// The changes with [context] unchanged lines around each; the rest become [DiffGap]s. Empty when nothing changed.
List<Object> diffWithContext(List<DiffLine> d, {int context = 3}) {
  final keep = List<bool>.filled(d.length, false);
  var any = false;
  for (var i = 0; i < d.length; i++) {
    if (d[i].kind == DiffKind.same) continue;
    any = true;
    for (var k = i - context; k <= i + context; k++) {
      if (k >= 0 && k < d.length) keep[k] = true;
    }
  }
  if (!any) return const [];
  final out = <Object>[];
  var gap = 0;
  for (var i = 0; i < d.length; i++) {
    if (keep[i]) {
      if (gap > 0) out.add(DiffGap(gap));
      gap = 0;
      out.add(d[i]);
    } else {
      gap++;
    }
  }
  if (gap > 0) out.add(DiffGap(gap));
  return out;
}
