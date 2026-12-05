import 'package:flutter/material.dart';

import 'screens/sms_spike.dart';
import 'theme/app_theme.dart';

void main() => runApp(const LedgrApp());

class LedgrApp extends StatelessWidget {
  const LedgrApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LEDGR',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      home: const SmsSpikeScreen(), // M0 only: M1 puts the lock gate and the five tabs here
    );
  }
}
