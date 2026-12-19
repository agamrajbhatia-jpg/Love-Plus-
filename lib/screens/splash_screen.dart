import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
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

/// "Rose dusk" animated opening intro for Love Plus (about 2.6 s).
///
/// 1. Blush sky fades in and a soft white light blooms in the middle.
/// 2. A frosted glass disc pops in; the logo rises into it from a blur and
///    settles inside a pearl rim (the round-cropped logo, no black corners).
/// 3. A light sweep crosses the logo while two ripples spread out.
/// 4. "Love Plus" writes in letter by letter in a plum-to-rose serif.
/// 5. A thin rose line draws, the tagline eases open and hearts drift up.
/// Auth and data load in parallel; the app opens once both are done.
class AnimatedSplashScreen extends StatefulWidget {
  const AnimatedSplashScreen({super.key});

  @override
  State<AnimatedSplashScreen> createState() => _AnimatedSplashScreenState();
}

class _AnimatedSplashScreenState extends State<AnimatedSplashScreen>
    with TickerProviderStateMixin {
  static const _introMs = 2600;
  static const _plum = Color(0xFF7A1048);
  static const _rose = Color(0xFFC2185B);

  late final AnimationController _intro;
  late final AnimationController _ambient;

  Widget? _preloadedTargetRoute;
  bool _isAnimationComplete = false;
  bool _isDisposed = false;
  bool _hasHandedOff = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.dark);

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
    final heroSize = math.min(size.width * 0.58, 300.0);

    return Scaffold(
      backgroundColor: const Color(0xFFFFF5F8),
      body: AnimatedBuilder(
        animation: Listenable.merge([_intro, _ambient]),
        builder: (context, _) {
          final sky = _seg(0, 700, Curves.easeOut);
          final bloom = _seg(150, 1350);
          final disc = _seg(350, 1150, Curves.easeOutBack);
          final logo = _seg(550, 1450, Curves.easeOutBack);
          final logoFade = _seg(550, 1100, Curves.easeOut);
          final sweep = _seg(1350, 2250, Curves.easeInOut);
          final ripple1 = _seg(1050, 2450, Curves.easeOut);
          final ripple2 = _seg(1300, 2600, Curves.easeOut);
          final rule = _seg(2050, 2600);
          final tag = _seg(2150, 2600, Curves.easeOut);

          return Stack(
            fit: StackFit.expand,
            children: [
              // 1. Blush sky + soft centre bloom.
              Opacity(
                opacity: sky,
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xFFFFF7F3),
                        Color(0xFFFFE6EE),
                        Color(0xFFF8C9DE),
                        Color(0xFFEAA6CB),
                      ],
                      stops: [0.0, 0.42, 0.76, 1.0],
                    ),
                  ),
                ),
              ),
              Align(
                alignment: const Alignment(0, -0.18),
                child: Opacity(
                  opacity: bloom,
                  child: Transform.scale(
                    scale: 0.6 + 0.4 * bloom,
                    child: Container(
                      width: size.width * 1.15,
                      height: size.width * 1.15,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            Color(0xF2FFFFFF),
                            Color(0x80FFFFFF),
                            Color(0x00FFFFFF),
                          ],
                          stops: [0.0, 0.35, 0.66],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // 5b. Hearts drifting up after the name lands.
              if (_intro.value > 0.8)
                CustomPaint(
                  painter: _RisingHeartsPainter(
                    progress: _ambient.value,
                    fadeIn: _seg(2100, 2600),
                  ),
                ),

              // Centre column: hero, name, rule, tagline.
              Align(
                alignment: const Alignment(0, -0.12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: heroSize,
                      height: heroSize,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Ripples.
                          for (final (r, c) in [
                            (ripple1, Colors.white),
                            (ripple2, const Color(0xFFEC407A)),
                          ])
                            if (r > 0 && r < 1)
                              Transform.scale(
                                scale: 1 + 0.45 * r,
                                child: Container(
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: c.withOpacity(0.9 * (1 - r)),
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                          // 2. Frosted glass disc.
                          Opacity(
                            opacity: disc.clamp(0.0, 1.0),
                            child: Transform.scale(
                              scale: 0.8 + 0.2 * disc,
                              child: ClipOval(
                                child: BackdropFilter(
                                  filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          Colors.white.withOpacity(0.75),
                                          Colors.white.withOpacity(0.12),
                                          Colors.white.withOpacity(0.30),
                                        ],
                                        stops: const [0.0, 0.6, 1.0],
                                      ),
                                      border: Border.all(
                                        color: Colors.white.withOpacity(0.85),
                                        width: 1,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          // Logo rising in from a blur, with a pearl rim and light sweep.
                          Opacity(
                            opacity: logoFade,
                            child: Transform.translate(
                              offset: Offset(0, 18 * (1 - logo)),
                              child: Transform.scale(
                                scale: 0.7 + 0.3 * logo,
                                child: ImageFiltered(
                                  imageFilter: ui.ImageFilter.blur(
                                    sigmaX: 8 * (1 - logoFade) + 0.001,
                                    sigmaY: 8 * (1 - logoFade) + 0.001,
                                  ),
                                  child: Container(
                                    width: heroSize * 0.74,
                                    height: heroSize * 0.74,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        const BoxShadow(color: Colors.white, spreadRadius: 3),
                                        BoxShadow(
                                          color: Colors.white.withOpacity(0.35),
                                          spreadRadius: 9,
                                        ),
                                        BoxShadow(
                                          color: const Color(0xFF96145A).withOpacity(0.35),
                                          blurRadius: 44,
                                          offset: const Offset(0, 22),
                                        ),
                                      ],
                                    ),
                                    child: ClipOval(
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.asset(
                                            'assets/logo_round.png',
                                            fit: BoxFit.cover,
                                            filterQuality: FilterQuality.high,
                                          ),
                                          if (sweep > 0 && sweep < 1)
                                            FractionalTranslation(
                                              translation: Offset(-1.2 + 2.6 * sweep, 0),
                                              child: Transform.rotate(
                                                angle: 0.35,
                                                child: Container(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      colors: [
                                                        Colors.white.withOpacity(0),
                                                        Colors.white.withOpacity(0.6),
                                                        Colors.white.withOpacity(0),
                                                      ],
                                                      stops: const [0.35, 0.5, 0.65],
                                                    ),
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
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 34),

                    // 4. Name, letter by letter.
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < 'Love Plus'.length; i++)
                          _letter('Love Plus'[i], _seg(1450 + i * 70, 2000 + i * 70)),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // 5. Rose rule + tagline.
                    Container(
                      width: size.width * 0.38 * rule,
                      height: 1,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0x00C2185B), _rose, Color(0x00C2185B)],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Opacity(
                      opacity: tag,
                      child: Text(
                        'TWO HEARTS Â· ONE SPACE',
                        style: GoogleFonts.poppins(
                          fontSize: 11,
                          fontWeight: FontWeight.w400,
                          color: const Color(0xFF8E4A6E),
                          letterSpacing: 1 + 3 * tag,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Loader + footer.
              Positioned(
                left: 0,
                right: 0,
                bottom: size.height * 0.11,
                child: Opacity(
                  opacity: _seg(2400, 2600),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < 3; i++)
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.symmetric(horizontal: 3.5),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _rose.withOpacity(
                              0.25 + 0.75 * (0.5 + 0.5 * math.sin((_ambient.value * 3 - i * 0.17) * 2 * math.pi)).clamp(0.0, 1.0),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: size.height * 0.055,
                child: Opacity(
                  opacity: _seg(2450, 2600),
                  child: Text(
                    'FOR THE TWO OF YOU',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.poppins(
                      fontSize: 9.5,
                      letterSpacing: 2.5,
                      color: const Color(0xFF5A0F38).withOpacity(0.45),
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

  Widget _letter(String ch, double t) {
    if (ch == ' ') return const SizedBox(width: 10);
    return Opacity(
      opacity: t,
      child: Transform.translate(
        offset: Offset(0, 14 * (1 - t)),
        child: ShaderMask(
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_plum, _rose],
          ).createShader(rect),
          blendMode: BlendMode.srcIn,
          child: Text(
            ch,
            style: GoogleFonts.playfairDisplay(
              fontSize: 40,
              fontWeight: FontWeight.w700,
              height: 1.0,
              letterSpacing: 0.5,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}

/// Small rose hearts drifting up from the bottom edge.
class _RisingHeartsPainter extends CustomPainter {
  _RisingHeartsPainter({required this.progress, required this.fadeIn});

  final double progress;
  final double fadeIn;

  static const _hearts = [
    [0.14, 0.00, 10.0],
    [0.78, 0.28, 8.0],
    [0.30, 0.52, 7.0],
    [0.66, 0.71, 11.0],
    [0.48, 0.40, 6.0],
  ];

  @override
  void paint(Canvas canvas, Size size) {
    for (final h in _hearts) {
      final t = (progress + h[1]) % 1.0;
      final y = size.height * (1.04 - 0.62 * t);
      final x = size.width * h[0] + math.sin(t * math.pi * 2) * 8;
      final alpha = (t < 0.15 ? t / 0.15 : 1 - (t - 0.15) / 0.85) * 0.7 * fadeIn;
      final s = h[2] * (0.8 + 0.4 * t);
      final paint = Paint()..color = const Color(0xFFEC6FA0).withOpacity(alpha.clamp(0.0, 1.0));
      final path = Path()
        ..moveTo(x, y + s * 0.35)
        ..cubicTo(x - s, y - s * 0.3, x - s * 0.45, y - s, x, y - s * 0.45)
        ..cubicTo(x + s * 0.45, y - s, x + s, y - s * 0.3, x, y + s * 0.35)
        ..close();
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_RisingHeartsPainter old) =>
      old.progress != progress || old.fadeIn != fadeIn;
}
