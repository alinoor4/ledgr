import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';

import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// Covers the whole app (it sits above the Navigator) until the user unlocks with the phone's
/// fingerprint, PIN or pattern. It locks at launch and when the app returns after 60 s away.
/// The app underneath stays alive, so a half-filled form survives a lock.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child});
  final Widget child;

  /// Lock now (the app bar's lock button).
  static void lock(BuildContext context) => context.findAncestorStateOfType<_LockGateState>()!._lockNow();

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  static const _grace = Duration(seconds: 60);
  final _auth = LocalAuthentication();
  bool _locked = true;
  bool _asking = false; // while the system prompt is up, the pauses and resumes it causes are not ours
  bool _noticeShown = false;
  DateTime? _leftAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _unlock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_asking) return; // the PIN fallback is its own screen: the app pauses and resumes mid-prompt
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
    FocusManager.instance.primaryFocus?.unfocus(); // don't leave the keyboard up over the lock screen
    setState(() => _locked = true);
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    try {
      final ok = await _auth.authenticate(localizedReason: 'Unlock LEDGR', persistAcrossBackgrounding: true);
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
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('This phone has no screen lock, so LEDGR is not locked.')),
            );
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
        Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.lock_outline, size: 64, color: AppColors.accent),
                const SizedBox(height: 16),
                Text('LEDGR is locked', style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 4),
                const Text('Your ledger stays on this phone.', style: AppTheme.paragraph),
                const SizedBox(height: 24),
                OutlinedButton.icon(onPressed: _unlock, icon: const Icon(Icons.lock_open), label: const Text('UNLOCK')),
              ],
            ),
          ),
        ),
    ],
  );
}
