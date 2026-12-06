// Local check, not part of the report: runs parse() over the raw exports in private/ (git-ignored)
// and prints how each sender's messages came out. It never prints message text: for a message left
// in review, whose amount differs from the first figure in it, or that repeats an earlier payment, it
// prints the SMS id. Read those through the masking script. Skipped on a machine without exports.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ledgr/parser.dart';

void main() {
  final files = [
    if (Directory('private').existsSync())
      for (final f in Directory('private').listSync(recursive: true))
        if (f is File && RegExp(r'sms_[^/\\]*\.json$').hasMatch(f.path)) f,
  ];

  test('how the parser reads the real exports', () {
    for (final f in files) {
      final counts = <String, int>{};
      final look = <String, List<Object?>>{};
      final firstWith = <String, Map>{}; // payment key -> the first message that had it
      for (final m in (jsonDecode(f.readAsStringSync()) as List).cast<Map>()) {
        final p = providerFor(m['sender'] as String);
        final body = (m['body'] as String?) ?? '';
        final r = p == null ? null : parse(p, body);
        final outcome = p == null ? 'not read' : r?.kind ?? (mentionsAmount(body) ? 'review' : 'dropped');
        counts[outcome] = (counts[outcome] ?? 0) + 1;
        if (outcome == 'review') (look['review'] ??= []).add(m['id']);
        if (r != null && r.kind != 'ignore') {
          // The key importMessages stores: a payment texted twice shows up as a pair here.
          final key = r.ref == null ? null : '${p!.key}:${r.kind}:${r.ref}';
          if (key == null) {
            if (RegExp(r'\btid\b', caseSensitive: false).hasMatch(body)) (look['TID but no ref'] ??= []).add(m['id']);
          } else if (firstWith[key] != null) {
            final same = firstWith[key]!['body'] == body ? 'same text' : 'TEXT DIFFERS';
            (look['one payment twice (first id, repeat id)'] ??= []).add('${firstWith[key]!['id']}, ${m['id']}: $same');
          } else {
            firstWith[key] = m;
          }
        }
        // parse() reads the first rupee figure plus any fee, so a difference is a fee or a wrong template.
        if (r != null && r.kind != 'ignore' && r.amountMinor != findAmount(body)) {
          (look['amount differs'] ??= []).add(m['id']);
        }
      }
      // ignore: avoid_print
      print('${f.uri.pathSegments.last}: $counts');
      look.forEach((why, ids) {
        // ignore: avoid_print
        print('  $why: $ids');
      });
    }
  }, skip: files.isEmpty ? 'no exports in private/' : null);
}
