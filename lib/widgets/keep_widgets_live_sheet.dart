import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android only: explains how to stop the phone from shutting Love Plus down
/// in the background, which is what keeps the home screen widgets (Status &
/// Distance, ScribblePlus) updating without opening the app.
///
/// Some phones (OnePlus, Oppo, Realme, Xiaomi, Vivo...) force-stop an app when
/// it is swiped out of recents. A force-stopped app receives no pushes and runs
/// no background work, so the partner's status and scribbles only arrive the
/// next time the app is opened. Only the user can switch that off, in the
/// phone's settings; this sheet takes them there.
///
/// It uses no special permission: it only opens Love Plus's own settings page.
class KeepWidgetsLive {
  KeepWidgetsLive._();

  static const MethodChannel _channel = MethodChannel('com.agam.loveplus/background');

  /// Lets the sheet be shown on app resume, when no screen hands us a context.
  static final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

  static const String _prefDone = 'kwl_done';
  static const String _prefSnoozedUntil = 'kwl_snoozed_until';
  static const Duration _snooze = Duration(days: 7);

  static bool _shownThisSession = false;
  static bool _showing = false;

  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  static Future<T?> _invoke<T>(String method) async {
    try {
      return await _channel.invokeMethod<T>(method);
    } catch (e) {
      debugPrint('KeepWidgetsLive.$method error: $e');
      return null;
    }
  }

  static Future<String> manufacturer() async =>
      ((await _invoke<String>('manufacturer')) ?? '').toLowerCase();

  static Future<bool> isIgnoringBatteryOptimizations() async =>
      (await _invoke<bool>('isIgnoringBatteryOptimizations')) ?? false;

  static Future<int> installedWidgetCount() async =>
      (await _invoke<int>('installedWidgetCount')) ?? 0;

  static Future<bool> openAppDetails() async => (await _invoke<bool>('openAppDetails')) ?? false;

  static Future<bool> openAutoStart() async => (await _invoke<bool>('openAutoStart')) ?? false;

  /// Shows the sheet on its own, at most once per app session, unless the user
  /// already said they've done it or snoozed it recently.
  /// [fromWidgetsHub]: the Widgets hub was opened. Otherwise it is only offered
  /// once a Love Plus widget is on the home screen (checked on app resume).
  static Future<void> maybeShow({BuildContext? context, bool fromWidgetsHub = false}) async {
    if (!isSupported || _shownThisSession || _showing) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_prefDone) == true) return;
      final snoozedUntil = prefs.getInt(_prefSnoozedUntil) ?? 0;
      if (DateTime.now().millisecondsSinceEpoch < snoozedUntil) return;

      if (!fromWidgetsHub && await installedWidgetCount() == 0) return;

      final brand = _BrandGuide.forManufacturer(await manufacturer());
      // Stock Android with battery optimisation already off needs nothing more.
      // Phone makers with their own background killer can't be checked, so ask.
      if (!brand.hasOwnBackgroundKiller && await isIgnoringBatteryOptimizations()) return;

      final ctx = context ?? navigatorKey.currentState?.overlay?.context;
      if (ctx == null || !ctx.mounted) return;
      _shownThisSession = true;
      await show(ctx);
    } catch (e) {
      debugPrint('KeepWidgetsLive.maybeShow error: $e');
    }
  }

  /// Always shows the sheet (the Widgets hub's "Keep widgets live" row).
  static Future<void> show(BuildContext context) async {
    if (!isSupported || _showing) return;
    _showing = true;
    try {
      final brand = _BrandGuide.forManufacturer(await manufacturer());
      final unrestricted = await isIgnoringBatteryOptimizations();
      if (!context.mounted) return;
      final choice = await showModalBottomSheet<_SheetChoice>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        barrierColor: Colors.black.withOpacity(0.6),
        builder: (_) => _KeepWidgetsLiveSheet(brand: brand, unrestricted: unrestricted),
      );
      final prefs = await SharedPreferences.getInstance();
      if (choice == _SheetChoice.done) {
        await prefs.setBool(_prefDone, true);
        await prefs.remove(_prefSnoozedUntil);
      } else {
        // "Maybe later", a swipe down or a tap outside: ask again in a week.
        await prefs.setInt(
          _prefSnoozedUntil,
          DateTime.now().add(_snooze).millisecondsSinceEpoch,
        );
      }
    } finally {
      _showing = false;
    }
  }
}

enum _SheetChoice { done, later }

/// Where each phone maker hides the "let this app run in the background" switch.
class _BrandGuide {
  final String name;
  final bool hasOwnBackgroundKiller;
  final bool hasAutoStartScreen;
  final List<String> steps;

  const _BrandGuide({
    required this.name,
    required this.hasOwnBackgroundKiller,
    required this.hasAutoStartScreen,
    required this.steps,
  });

  static _BrandGuide forManufacturer(String m) {
    if (m.contains('oneplus') || m.contains('oppo') || m.contains('realme')) {
      final name = m.contains('oneplus')
          ? 'OnePlus'
          : (m.contains('realme') ? 'Realme' : 'Oppo');
      return _BrandGuide(
        name: name,
        hasOwnBackgroundKiller: true,
        hasAutoStartScreen: true,
        steps: const [
          'Tap "Open Love Plus settings" below',
          'Open "Battery usage"',
          'Turn on "Allow background activity"',
          'Turn on "Allow auto launch"',
          'In recent apps, long-press Love Plus and tap "Lock"',
        ],
      );
    }
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return const _BrandGuide(
        name: 'Xiaomi',
        hasOwnBackgroundKiller: true,
        hasAutoStartScreen: true,
        steps: [
          'Tap "Open Love Plus settings" below',
          'Turn on "Autostart"',
          'Open "Battery saver" and pick "No restrictions"',
          'In recent apps, long-press Love Plus and tap the lock',
        ],
      );
    }
    if (m.contains('vivo') || m.contains('iqoo')) {
      return const _BrandGuide(
        name: 'Vivo',
        hasOwnBackgroundKiller: true,
        hasAutoStartScreen: true,
        steps: [
          'Tap "Open Love Plus settings" below',
          'Open "Battery" and allow high background power use',
          'Tap "Open auto-start settings" and turn Love Plus on',
          'In recent apps, swipe Love Plus down to lock it',
        ],
      );
    }
    if (m.contains('samsung')) {
      return const _BrandGuide(
        name: 'Samsung',
        hasOwnBackgroundKiller: true,
        hasAutoStartScreen: false,
        steps: [
          'Tap "Open Love Plus settings" below',
          'Open "Battery" and pick "Unrestricted"',
          'Make sure Love Plus isn\'t in "Sleeping apps" (Settings → Battery → Background usage limits)',
        ],
      );
    }
    if (m.contains('huawei') || m.contains('honor')) {
      return const _BrandGuide(
        name: 'Huawei',
        hasOwnBackgroundKiller: true,
        hasAutoStartScreen: false,
        steps: [
          'Tap "Open Love Plus settings" below',
          'Open "Battery" → "App launch"',
          'Turn off "Manage automatically" and allow all three switches',
        ],
      );
    }
    return const _BrandGuide(
      name: 'Android',
      hasOwnBackgroundKiller: false,
      hasAutoStartScreen: false,
      steps: [
        'Tap "Open Love Plus settings" below',
        'Open "Battery" (or "App battery usage")',
        'Pick "Unrestricted"',
      ],
    );
  }
}

const Color _kPink = Color(0xFFFF2A6D);
const Color _kPinkSoft = Color(0xFFFF7597);
const Color _kViolet = Color(0xFF9B51E0);
const Color _kCyan = Color(0xFF00F5D4);

class _KeepWidgetsLiveSheet extends StatelessWidget {
  final _BrandGuide brand;
  final bool unrestricted;

  const _KeepWidgetsLiveSheet({required this.brand, required this.unrestricted});

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xF2301034), Color(0xF7170819)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        border: Border.all(color: _kPinkSoft.withOpacity(0.35), width: 1),
        boxShadow: [
          BoxShadow(color: _kPink.withOpacity(0.28), blurRadius: 40, spreadRadius: -6),
        ],
      ),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(22, 12, 22, 18 + bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 42,
                height: 4.5,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.28),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [_kPink, _kViolet],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(15),
                    boxShadow: [BoxShadow(color: _kPink.withOpacity(0.5), blurRadius: 16)],
                  ),
                  child: const Icon(CupertinoIcons.heart_circle_fill, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Keep your widgets live',
                        style: GoogleFonts.poppins(
                          color: Colors.white,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.4,
                        ),
                      ),
                      Text(
                        'One setting on your ${brand.name} phone',
                        style: GoogleFonts.poppins(color: Colors.white60, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              'Your phone shuts Love Plus down when you swipe it away, so your '
              'partner\'s status and scribbles only reach your home screen the next '
              'time you open the app. Let Love Plus run in the background and they '
              'arrive within seconds.',
              style: GoogleFonts.poppins(
                color: Colors.white.withOpacity(0.82),
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            if (unrestricted && !brand.hasOwnBackgroundKiller) ...[
              const SizedBox(height: 12),
              _statusPill('Battery is already unrestricted ✓', _kCyan),
            ],
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.07),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withOpacity(0.16), width: 1),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < brand.steps.length; i++) _step(i + 1, brand.steps[i]),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _primaryButton(
              label: 'Open Love Plus settings',
              icon: CupertinoIcons.gear_alt_fill,
              onTap: () {
                HapticFeedback.lightImpact();
                KeepWidgetsLive.openAppDetails();
              },
            ),
            if (brand.hasAutoStartScreen) ...[
              const SizedBox(height: 10),
              _secondaryButton(
                label: 'Open auto-start settings',
                icon: CupertinoIcons.play_circle,
                onTap: () {
                  HapticFeedback.lightImpact();
                  KeepWidgetsLive.openAutoStart();
                },
              ),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(_SheetChoice.later),
                    child: Text(
                      'Maybe later',
                      style: GoogleFonts.poppins(
                        color: Colors.white60,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(_SheetChoice.done),
                    child: Text(
                      'I\'ve done it ✨',
                      style: GoogleFonts.poppins(
                        color: _kPinkSoft,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusPill(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.5), width: 1),
      ),
      child: Text(
        text,
        style: GoogleFonts.poppins(color: color, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _step(int n, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(colors: [_kPink, _kPinkSoft]),
              boxShadow: [BoxShadow(color: _kPink.withOpacity(0.45), blurRadius: 8)],
            ),
            child: Text(
              '$n',
              style: GoogleFonts.poppins(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                text,
                style: GoogleFonts.poppins(color: Colors.white, fontSize: 13.5, height: 1.35),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _primaryButton({required String label, required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 52,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [_kPink, Color(0xFFFF4F8B), _kViolet],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(26),
          boxShadow: [
            BoxShadow(color: _kPink.withOpacity(0.5), blurRadius: 18, offset: const Offset(0, 6)),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 19),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.poppins(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _secondaryButton({required String label, required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.08),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _kPinkSoft.withOpacity(0.45), width: 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: _kPinkSoft, size: 18),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.poppins(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
