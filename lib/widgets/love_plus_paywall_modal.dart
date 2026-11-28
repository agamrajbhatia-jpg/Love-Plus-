import 'package:flutter/material.dart';
import '../screens/love_plus_premium_screen.dart';

export '../screens/love_plus_premium_screen.dart';

/// Legacy helper to smoothly route callers to the full-page LovePlusPremiumScreen
class LovePlusPaywallModal {
  static Future<void> show(BuildContext context) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const LovePlusPremiumScreen()),
    );
  }
}
