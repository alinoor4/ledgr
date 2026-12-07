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

  // Copies of the listener's queue (one JSON line per notification or screen), read as _drainNotifs reads them.
  final queues = [
    if (Directory('private').existsSync())
      for (final f in Directory('private').listSync(recursive: true))
        if (f is File && f.path.endsWith('.jsonl')) f,
  ];

  test('how the parser reads the queued notifications and screens', () {
    for (final f in queues) {
      // ignore: avoid_print
      print(f.uri.pathSegments.last);
      final read = <({String key, Parsed r})>[];
      for (final (i, line) in f.readAsLinesSync().indexed) {
        final Map o;
        try {
          o = jsonDecode(line) as Map;
        } on FormatException {
          // ignore: avoid_print
          print('  ${i + 1}: half-written, skipped'); // a copy taken mid-write
          continue;
        }
        final body = [o['title'], o['text']].whereType<String>().where((s) => s.isNotEmpty).join('\n');
        final p = providerFor(o['package'] as String);
        final parsed = p == null ? null : parse(p, body);
        // As importMessages: a screen without its payment's date (an inbox, a list) is not taken as read.
        final r = o['source'] == 'screen' && parsed?.kind != 'ignore' && parsed?.at == null ? null : parsed;
        final at = DateTime.fromMillisecondsSinceEpoch(o['time'] as int);
        if (r != null && r.kind != 'ignore') read.add((key: p!.key, r: r));
        // ignore: avoid_print
        print(
          '  ${i + 1}: ${o['source']} ${p?.key} → ${r?.kind ?? (mentionsAmount(body) ? 'review' : 'dropped')}'
          '${r == null ? '' : ', amount = first figure: ${r.amountMinor == findAmount(body)}, '
                    'named: ${r.counterparty != null}, own date minus queue time: ${r.at?.difference(at).inMinutes} min'}',
        );
      }
      // A payment out to a name and one in from the same name, in two wallets: the user moving their own money.
      final pairs = [
        for (final a in read)
          for (final b in read)
            if (a.r.kind == 'debit' &&
                b.r.kind == 'credit' &&
                a.key != b.key &&
                a.r.amountMinor == b.r.amountMinor &&
                a.r.counterparty != null &&
                a.r.counterparty!.toLowerCase() == b.r.counterparty?.toLowerCase())
              1,
      ];
      // ignore: avoid_print
      print('  same name out of one wallet and into another: ${pairs.length}');
    }
  }, skip: queues.isEmpty ? 'no queue copies in private/' : null);
}
