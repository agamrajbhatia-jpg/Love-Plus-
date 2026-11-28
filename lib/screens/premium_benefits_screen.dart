import 'package:flutter/material.dart';
import 'love_plus_premium_screen.dart';

export 'love_plus_premium_screen.dart';

/// Legacy forwarder to the official Google Play LovePlusPremiumScreen
class PremiumBenefitsScreen extends StatelessWidget {
  const PremiumBenefitsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const LovePlusPremiumScreen();
  }
}
