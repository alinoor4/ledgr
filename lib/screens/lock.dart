import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../db.dart';

Future<bool> _askPhone() =>
    LocalAuthentication().authenticate(localizedReason: 'Unlock LEDGR', persistAcrossBackgrounding: true);

/// When the user has turned the lock on in Preferences (it is off until then), covers the whole app (it
/// sits above the Navigator) until they unlock with the phone's fingerprint, PIN or pattern. It locks
/// at launch and when the app returns after 60 s away. The app underneath stays alive, so a
/// half-filled form survives a lock. Switching the lock on from Preferences doesn't lock at once: the
/// user is here.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child, this.authenticate = _askPhone});
  final Widget child;

  /// Asks the phone to confirm the user; a parameter so a test can answer for the phone.
  final Future<bool> Function() authenticate;

  /// Lock now (the app bar's lock button, which is only there while the lock is on).
  static void lock(BuildContext context) => context.findAncestorStateOfType<_LockGateState>()!._lockNow();

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  static const _grace = Duration(seconds: 60);
  StreamSubscription<bool>? _setting;
  bool? _enabled; // null until the setting is read: the database can take a moment to open
  bool _locked = true;
  bool _asking = false; // while the system prompt is up, the pauses and resumes it causes are not ours
  bool _noticeShown = false;
  DateTime? _leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // If the setting can't be read, behave as if the lock were on.
    _setting = db.watchLockOn().listen(_onSetting, onError: (_) => _onSetting(true));
  }

  @override
  void dispose() {
    _setting?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onSetting(bool on) {
    if (on == _enabled) return; // a write to any other setting makes the stream fire again
    final first = _enabled == null;
    setState(() {
      _enabled = on;
      if (!on) _locked = false;
    });
    if (on && first) _unlock(); // later, from Preferences: stay unlocked
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_enabled != true || _asking) return;
    if (state == AppLifecycleState.paused) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      _leftAt = null;
      if (!_locked && left != null && DateTime.now().difference(left) > _grace) _lockNow();
      if (_locked) _unlock();
    }
  }

  void _lockNow() {
    if (_enabled != true) return;
    FocusManager.instance.primaryFocus?.unfocus(); // don't leave the keyboard up over the lock screen
    setState(() => _locked = true);
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    try {
      final ok = await widget.authenticate();
      if (ok && mounted) setState(() => _locked = false);
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.noCredentialsSet:
        case LocalAuthExceptionCode.noBiometricsEnrolled:
        case LocalAuthExceptionCode.noBiometricHardware:
          // Nothing to unlock with: a hard lock would make the app unusable on this phone.
          if (!mounted) break;
          setState(() => _locked = false);
          if (!_noticeShown) {
            _noticeShown = true;
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('This phone has no screen lock, so LEDGR is not locked.')));
          }
        default:
          break; // cancelled or failed: stay locked; the button tries again
      }
    } finally {
      _asking = false;
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Offstage(offstage: _locked, child: widget.child),
      if (_locked)
        _enabled == null
            ? const Scaffold() // neither the ledger nor the lock screen until we know which applies
            : AnnotatedRegion(
                value: SystemUiOverlayStyle.light,
                // Dark in both themes (the reference's lock), so the colours are fixed: AppColors follows the theme.
                child: Scaffold(
                  body: DecoratedBox(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF2A2670), Color(0xFF0D111D)],
                      ),
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 88,
                              height: 88,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: const Color(0x1A8B8EF8),
                                border: Border.all(color: const Color(0xFF8B8EF8), width: 1.5),
                              ),
                              child: const Icon(Icons.lock_outline, size: 40, color: Color(0xFF8B8EF8)),
                            ),
                            const SizedBox(height: 24),
                            const Text(
                              'LEDGR is locked',
                              style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: Color(0xFFF3F5FA)),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Your ledger stays on this phone.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 15, color: Color(0xFF97A1B5)),
                            ),
                            const SizedBox(height: 32),
                            FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF5B5FEF),
                                minimumSize: const Size(200, 52),
                              ),
                              onPressed: _unlock,
                              icon: const Icon(Icons.fingerprint),
                              label: const Text('Unlock'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
    ],
  );
}
