// M0 spike, throwaway: delete in M2 together with the two spike methods in MainActivity.kt.
// Lists every SMS sender so you can copy each wallet's exact address, shows one sender's
// messages, and saves them to a file for the corpus (docs/LEDGR_PLAN_v2.md, M0).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

const _native = MethodChannel('ledgr/native');

class SmsSpikeScreen extends StatefulWidget {
  const SmsSpikeScreen({super.key});

  @override
  State<SmsSpikeScreen> createState() => _SmsSpikeScreenState();
}

class _SmsSpikeScreenState extends State<SmsSpikeScreen> {
  late Future<List<MapEntry<String, int>>> _senders = _loadSenders();

  Future<List<MapEntry<String, int>>> _loadSenders() async {
    final status = await Permission.sms.request();
    if (status.isPermanentlyDenied) await openAppSettings();
    if (!status.isGranted) throw Exception('SMS permission not granted');
    final counts =
        await _native.invokeMapMethod<String, int>('smsSenders') ?? {};
    return counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('SMS spike: senders')),
    body: FutureBuilder(
      future: _senders,
      builder: (context, snap) {
        if (snap.hasError) {
          return Center(
            child: OutlinedButton(
              onPressed: () => setState(() => _senders = _loadSenders()),
              child: Text(
                '${snap.error}\nTap to try again',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        final senders = snap.data;
        if (senders == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (senders.isEmpty) {
          return const Center(child: Text('The SMS inbox is empty'));
        }
        return ListView(
          children: [
            for (final s in senders)
              ListTile(
                title: Text(s.key),
                trailing: Text('${s.value}'),
                onTap: () {
                  final messages = _native.invokeListMethod<Map>('readSms', {
                    'afterMs': 0,
                    'senders': [s.key],
                  });
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => _Messages(s.key, messages),
                    ),
                  );
                },
              ),
          ],
        );
      },
    ),
  );
}

class _Messages extends StatelessWidget {
  const _Messages(this.sender, this.messages);

  final String sender;
  final Future<List<Map>?> messages;

  Future<void> _save(BuildContext context) async {
    final path = await _native.invokeMethod<String>('dumpSms', {
      'sender': sender,
    });
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Saved to $path')));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(sender),
      actions: [
        IconButton(
          onPressed: () => _save(context),
          icon: const Icon(Icons.save_alt),
          tooltip: 'Save to file',
        ),
      ],
    ),
    body: FutureBuilder(
      future: messages,
      builder: (context, snap) {
        if (snap.hasError) return Center(child: Text('${snap.error}'));
        final list = snap.data;
        if (list == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (list.isEmpty) return const Center(child: Text('No messages'));
        return ListView(
          children: [
            for (final m in list.reversed) // newest first
              ListTile(
                title: Text('${m['body']}'),
                subtitle: Text(
                  DateTime.fromMillisecondsSinceEpoch(m['date'] as int)
                      .toString()
                      .substring(0, 16),
                ),
              ),
          ],
        );
      },
    ),
  );
}
