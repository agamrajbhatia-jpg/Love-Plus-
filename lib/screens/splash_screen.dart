import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../main.dart';
import '../providers/app_state.dart';
import 'home_screen.dart';
import 'onboarding_screen.dart';
import 'welcome_screen.dart';

/// "Orbit" opening intro for Love Plus (about 3 s, then the app).
///
/// A pink light and a blue light (the two of you) orbit in and meet; the logo
/// blooms out of the spark, then the name lights up like a neon sign in the
/// logo's own rounded lettering ("L♡ve+" pink, "Plus" orange).
/// Auth and data load in parallel; the app opens once both are done.
const _pink = Color(0xFFFF4F8B);
const _blue = Color(0xFF5B7CFF);

class AnimatedSplashScreen extends StatefulWidget {
  const AnimatedSplashScreen({super.key});

  @override
  State<AnimatedSplashScreen> createState() => _AnimatedSplashScreenState();
}

class _AnimatedSplashScreenState extends State<AnimatedSplashScreen>
    with TickerProviderStateMixin {
  static const _introMs = 3050;

  /// Night (neon on dark plum) or light (pearl white) version.
  static const _night = true;

  late final AnimationController _intro;
  late final AnimationController _ambient;

  Widget? _preloadedTargetRoute;
  bool _isAnimationComplete = false;
  bool _isDisposed = false;
  bool _hasHandedOff = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(_night ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark);

    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _introMs),
    );
    _ambient = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4200),
    )..repeat();

    _intro.forward().then((_) {
      if (!_isDisposed && mounted) {
        _isAnimationComplete = true;
        _attemptHandoff();
      }
    });

    _initializeTargetRoute();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _intro.dispose();
    _ambient.dispose();
    super.dispose();
  }

  /// Progress (0..1) of the intro between [startMs] and [endMs].
  double _seg(int startMs, int endMs, [Curve curve = Curves.easeOutCubic]) {
    final t = _intro.value * _introMs;
    if (t <= startMs) return 0;
    if (t >= endMs) return 1;
    return curve.transform((t - startMs) / (endMs - startMs));
  }

  /// Concurrent non-blocking auth & target route pre-resolution
  Future<void> _initializeTargetRoute() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasSeenWelcome = prefs.getBool('has_seen_welcome') ?? false;

      if (!hasSeenWelcome) {
        _setTargetRoute(const WelcomeScreen());
        return;
      }

      // Check current user with quick fallback to first authState event
      User? currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser == null) {
        try {
          currentUser = await FirebaseAuth.instance
              .authStateChanges()
              .first
              .timeout(const Duration(milliseconds: 650));
        } catch (_) {
          currentUser = FirebaseAuth.instance.currentUser;
        }
      }

      if (currentUser == null) {
        _setTargetRoute(const RootScreen());
        return;
      }

      // Pre-fetch user document
      try {
        final doc = await FirebaseFirestore.instance
            .collection('users')
            .doc(currentUser.uid)
            .get();

        if (!doc.exists) {
          _setTargetRoute(const OnboardingScreen());
          return;
        }

        final data = doc.data() ?? {};
        if (mounted) {
          final appState = Provider.of<AppState>(context, listen: false);
          appState.syncUserFromFirestore(currentUser.uid, data);
          appState.listenToUserDoc(currentUser.uid);
        }

        final isLinked = data['coupleId'] != null;
        _setTargetRoute(isLinked ? const HomeScreen() : const OnboardingScreen());
      } catch (e) {
        debugPrint("Splash background doc fetch error: $e");
        _setTargetRoute(const RootScreen());
      }
    } catch (e) {
      debugPrint("Splash auth resolution error: $e");
      _setTargetRoute(const RootScreen());
    }
  }

  void _setTargetRoute(Widget route) {
    if (_isDisposed) return;
    _preloadedTargetRoute = route;
    if (_isAnimationComplete && mounted) {
      _attemptHandoff();
    }
  }

  /// Silky 300ms cross-fade + gentle zoom (1.0 -> 1.03) into the resolved screen
  void _attemptHandoff() {
    if (_preloadedTargetRoute == null || !mounted || _isDisposed || _hasHandedOff) return;
    _hasHandedOff = true;
    // The rest of the app is dark/pink: back to light status bar icons.
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);

    final target = _preloadedTargetRoute!;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (context, animation, secondaryAnimation) => target,
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          final curvedFade = CurvedAnimation(
            parent: animation,
            curve: Curves.easeInOut,
          );
          final curvedScale = Tween<double>(begin: 1.0, end: 1.03).animate(
            CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
          );

          return FadeTransition(
            opacity: curvedFade,
            child: ScaleTransition(
              scale: curvedScale,
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final stage = math.min(size.width * 0.5, 260.0);

    return Scaffold(
      backgroundColor: _night ? const Color(0xFF0B0410) : const Color(0xFFFBF6FA),
      body: AnimatedBuilder(
        animation: Listenable.merge([_intro, _ambient]),
        builder: (context, _) {
          final orbit = _seg(0, 1200, const Cubic(0.5, 0, 0.3, 1));
          final haze = _seg(1150, 2350, Curves.easeOut);
          final flash = _seg(1100, 1850, Curves.easeOut);
          final logo = _seg(1150, 2000, Curves.easeOutBack);
          final logoFade = _seg(1150, 1500, Curves.easeOut);
          final love = _neon(_seg(1650, 2650, Curves.linear));
          final plus = _neon(_seg(1850, 2850, Curves.linear));
          final tag = _seg(2350, 3050, Curves.easeOut);
          final loader = _seg(2500, 2900);

          return Stack(
            fit: StackFit.expand,
            children: [
              // Background.
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0, -0.24),
                    radius: 1.2,
                    colors: _night
                        ? const [Color(0xFF2A0B2C), Color(0xFF170718), Color(0xFF0B0410)]
                        : const [Color(0xFFFFFFFF), Color(0xFFFBF6FA), Color(0xFFF3E9F1)],
                    stops: const [0.0, 0.45, 1.0],
                  ),
                ),
              ),
              // Pink/blue haze that appears with the spark.
              Align(
                alignment: const Alignment(0, -0.3),
                child: Opacity(
                  opacity: haze,
                  child: Container(
                    width: size.width * 1.3,
                    height: size.width * 1.3,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: [
                          _pink.withOpacity(_night ? 0.28 : 0.16),
                          _blue.withOpacity(_night ? 0.14 : 0.10),
                          _blue.withOpacity(0),
                        ],
                        stops: const [0.0, 0.38, 0.62],
                      ),
                    ),
                  ),
                ),
              ),

              Align(
                alignment: const Alignment(0, -0.16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: stage,
                      height: stage,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          // Two lights (the two of you) orbit in and meet.
                          if (orbit < 1)
                            CustomPaint(
                              size: Size.square(stage),
                              painter: _OrbitPainter(orbit, night: _night),
                            ),
                          // Spark.
                          if (flash > 0 && flash < 1)
                            Transform.scale(
                              scale: 0.4 + 2.8 * flash,
                              child: Opacity(
                                opacity: flash < 0.4 ? flash / 0.4 : 1 - (flash - 0.4) / 0.6,
                                child: Container(
                                  width: stage * 0.24,
                                  height: stage * 0.24,
                                  decoration: const BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [Colors.white, Color(0xB3FF78AA), Color(0x00FF78AA)],
                                      stops: [0.0, 0.4, 0.7],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          // Logo blooms out of the spark.
                          Opacity(
                            opacity: logoFade,
                            child: Transform.scale(
                              scale: 0.2 + 0.8 * logo,
                              child: Container(
                                width: stage,
                                height: stage,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: _night
                                      ? [
                                          BoxShadow(color: const Color(0xFFFF2E93).withOpacity(0.45), blurRadius: 40),
                                          BoxShadow(color: const Color(0xFFFF2E93).withOpacity(0.25), blurRadius: 90),
                                        ]
                                      : [
                                          BoxShadow(
                                            color: const Color(0xFFDC286E).withOpacity(0.45),
                                            blurRadius: 44,
                                            spreadRadius: -10,
                                            offset: const Offset(0, 22),
                                          ),
                                        ],
                                ),
                                child: ClipOval(
                                  child: Image.asset(
                                    'assets/logo_round.png',
                                    fit: BoxFit.cover,
                                    filterQuality: FilterQuality.high,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 30),

                    // Wordmark cut from the logo artwork itself ("L♡ve+" and
                    // "Plus"), lit like a neon sign.
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Opacity(
                          opacity: love,
                          child: _glowingArt('assets/wordmark_love.png', 50, _loveGlow, 0.45),
                        ),
                        const SizedBox(width: 12),
                        Opacity(
                          opacity: plus,
                          child: _glowingArt('assets/wordmark_plus.png', 46, _plusGlow, 0.6),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Opacity(
                      opacity: tag,
                      child: Text(
                        'Two hearts. One space.',
                        style: GoogleFonts.quicksand(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.6,
                          color: _night ? const Color(0xB3FFD7E8) : const Color(0xFF9A7F92),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Pink-to-blue loader.
              Positioned(
                left: 0,
                right: 0,
                bottom: size.height * 0.1,
                child: Opacity(
                  opacity: loader,
                  child: Center(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: SizedBox(
                        width: 44,
                        height: 3,
                        child: Stack(
                          children: [
                            Container(color: _night ? Colors.white.withOpacity(0.1) : const Color(0xFFEFE6EE)),
                            FractionalTranslation(
                              translation: Offset(-1 + 3.3 * ((_ambient.value * 3) % 1.0), 0),
                              child: FractionallySizedBox(
                                widthFactor: 0.45,
                                child: Container(
                                  decoration: const BoxDecoration(
                                    gradient: LinearGradient(colors: [_pink, _blue]),
                                  ),
                                ),
                              ),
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
        },
      ),
    );
  }

  static const _loveGlow = Color(0xFFFF2E86);
  // "Plus": a richer orange glow, slightly stronger than "Love".
  static const _plusGlow = Color(0xFFFF641E);

  /// Neon-sign flicker: on, off, on, dim, on.
  double _neon(double t) {
    if (t <= 0) return 0;
    if (t < 0.10) return 0.9;
    if (t < 0.20) return 0.15;
    if (t < 0.32) return 1;
    if (t < 0.44) return 0.35;
    return 1;
  }

  /// The logo lettering with a soft coloured neon glow behind it.
  Widget _glowingArt(String asset, double height, Color glow, double strength) {
    Widget art({Color? tint}) => Image.asset(
          asset,
          height: height,
          filterQuality: FilterQuality.high,
          color: tint,
          colorBlendMode: tint == null ? null : BlendMode.srcIn,
        );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        if (_night)
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
              child: art(tint: glow.withOpacity(strength)),
            ),
          ),
        if (_night)
          Positioned.fill(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
              child: art(tint: glow.withOpacity(strength + 0.2)),
            ),
          ),
        ColorFiltered(
          // A touch brighter and more saturated, like the lit logo.
          colorFilter: const ColorFilter.matrix([
            1.15, 0, 0, 0, 6,
            0, 1.12, 0, 0, 4,
            0, 0, 1.12, 0, 4,
            0, 0, 0, 1, 0,
          ]),
          child: art(),
        ),
      ],
    );
  }
}

/// The two orbiting lights with short light trails.
class _OrbitPainter extends CustomPainter {
  _OrbitPainter(this.t, {required this.night});
  final double t;
  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final maxR = size.width * 0.62;
    for (final (start, color) in [(0.0, _pink), (math.pi, _blue)]) {
      // Trail: a few fading dots behind the light.
      for (var k = 6; k >= 0; k--) {
        final tt = (t - k * 0.025).clamp(0.0, 1.0);
        final a = start + tt * 3 * math.pi;
        final r = maxR * (1 - tt);
        final p = c + Offset(math.cos(a), math.sin(a)) * r;
        final isHead = k == 0;
        final alpha = isHead ? 1.0 : (night ? 0.45 : 0.25) * (1 - k / 7);
        if (isHead) {
          canvas.drawCircle(
            p,
            16,
            Paint()
              ..color = color.withOpacity(0.55)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12),
          );
        }
        canvas.drawCircle(p, isHead ? 7 : 5.5 - k * 0.5, Paint()..color = color.withOpacity(alpha));
      }
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter old) => old.t != t;
}
