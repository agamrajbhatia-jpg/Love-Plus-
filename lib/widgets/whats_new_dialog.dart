import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One-time glassmorphic "What's New" popup for version 1.0.7.
///
/// Shown once after installing / updating to 1.0.7 (flag persisted in
/// SharedPreferences as `seen_whats_new_1_0_7`). It can also be re-opened
/// manually from Settings via [WhatsNewDialog.show].
class WhatsNewDialog {
  static const String prefsKey = 'seen_whats_new_1_0_7';

  /// Shows the popup only if the user has not seen it yet.
  static Future<void> showIfNeeded(BuildContext context) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(prefsKey) ?? false) return;
      // Persist immediately so it never spams, even if the app is killed.
      await prefs.setBool(prefsKey, true);
      if (!context.mounted) return;
      await show(context);
    } catch (e) {
      debugPrint('WhatsNewDialog.showIfNeeded error: $e');
    }
  }

  /// Always shows the popup (used for manual re-open from Settings).
  static Future<void> show(BuildContext context) async {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'WhatsNew',
      barrierColor: Colors.black.withOpacity(0.55),
      transitionDuration: const Duration(milliseconds: 380),
      pageBuilder: (ctx, _, __) => const _WhatsNewCard(),
      transitionBuilder: (ctx, anim, _, child) {
        final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }
}

class _WhatsNewCard extends StatelessWidget {
  const _WhatsNewCard();

  static const Color _pink = Color(0xFFFF85B3);
  static const Color _softPink = Color(0xFFFFB6D9);

  Future<void> _dismiss(BuildContext context) async {
    // 1. Immediately persist seen flag
    try {
      SharedPreferences.getInstance().then((prefs) {
        prefs.setBool(WhatsNewDialog.prefsKey, true);
        prefs.setBool('seen_whats_new_1_0_7', true);
      });
    } catch (_) {}

    // 2. Cleanly pop with rootNavigator: true
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.of(context).size.height * 0.84;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 440, maxHeight: maxHeight),
            child: Material(
              color: Colors.transparent,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          const Color(0xFF2A1238).withOpacity(0.80),
                          const Color(0xFF140A1E).withOpacity(0.86),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: _softPink.withOpacity(0.38),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _pink.withOpacity(0.28),
                          blurRadius: 30,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(24, 26, 24, 8),
                            physics: const BouncingScrollPhysics(),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Center(
                                  child: Text(
                                    "What's New in Love Plus ✨",
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.poppins(
                                      color: Colors.white,
                                      fontSize: 21,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: _softPink.withOpacity(0.14),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                          color: _softPink.withOpacity(0.35)),
                                    ),
                                    child: Text(
                                      'Version 1.0.7',
                                      style: GoogleFonts.poppins(
                                        color: const Color(0xFFFFD6E8),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 22),
                                _sectionTitle('💌  Always on their mind'),
                                const SizedBox(height: 8),
                                Text(
                                  'Meet the new Love Plus Status & Scribble Widgets. '
                                  'Even when life gets busy or you are miles apart, '
                                  "your partner's live mood, status and little doodles "
                                  'now sit right on your home and lock screen. Every '
                                  'glance at your phone becomes a quiet reminder that '
                                  'they are thinking of you.',
                                  style: GoogleFonts.poppins(
                                    color: Colors.white.withOpacity(0.86),
                                    fontSize: 13.5,
                                    height: 1.55,
                                  ),
                                ),
                                const SizedBox(height: 22),
                                _sectionTitle('🪄  How to add the widget'),
                                const SizedBox(height: 12),
                                _step(
                                  1,
                                  RichText(
                                    text: TextSpan(
                                      style: _stepStyle,
                                      children: [
                                        const TextSpan(
                                            text: 'Long-press an empty space on your phone\'s '),
                                        TextSpan(
                                            text: 'Home Screen',
                                            style: _stepBold),
                                        const TextSpan(text: ' (or Lock Screen).'),
                                      ],
                                    ),
                                  ),
                                ),
                                _step(
                                  2,
                                  RichText(
                                    text: TextSpan(
                                      style: _stepStyle,
                                      children: [
                                        const TextSpan(text: 'Tap '),
                                        TextSpan(text: 'Widgets', style: _stepBold),
                                        const TextSpan(text: ' and search for '),
                                        TextSpan(text: 'Love Plus', style: _stepBold),
                                        const TextSpan(text: '.'),
                                      ],
                                    ),
                                  ),
                                ),
                                _step(
                                  3,
                                  RichText(
                                    text: TextSpan(
                                      style: _stepStyle,
                                      children: [
                                        const TextSpan(text: 'Drag the '),
                                        TextSpan(
                                            text: 'Love Plus Status Widget',
                                            style: _stepBold),
                                        const TextSpan(text: ' (or '),
                                        TextSpan(
                                            text: 'Scribble Plus', style: _stepBold),
                                        const TextSpan(
                                            text:
                                                ') onto your screen and stay connected in real time.'),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                              ],
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
                          child: _CtaButton(onTap: () => _dismiss(context)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static final TextStyle _stepStyle = GoogleFonts.poppins(
    color: Colors.white.withOpacity(0.86),
    fontSize: 13.5,
    height: 1.45,
  );

  static final TextStyle _stepBold = GoogleFonts.poppins(
    color: Colors.white,
    fontSize: 13.5,
    height: 1.45,
    fontWeight: FontWeight.w700,
  );

  Widget _sectionTitle(String text) {
    return Text(
      text,
      style: GoogleFonts.poppins(
        color: _softPink,
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.1,
      ),
    );
  }

  Widget _step(int n, Widget content) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _softPink.withOpacity(0.16),
              border: Border.all(color: _softPink.withOpacity(0.45)),
            ),
            child: Text(
              '$n',
              style: GoogleFonts.poppins(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 3),
              child: content,
            ),
          ),
        ],
      ),
    );
  }
}

class _CtaButton extends StatelessWidget {
  final VoidCallback onTap;
  const _CtaButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFF2A6D), Color(0xFFC026D3)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0x66FFB6D9), width: 1),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFFF2A6D).withOpacity(0.40),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Center(
          child: Text(
            "Got it, let's go 💕",
            style: GoogleFonts.poppins(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }
}
