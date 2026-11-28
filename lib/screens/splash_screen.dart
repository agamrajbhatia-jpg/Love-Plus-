import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../main.dart';
import '../providers/app_state.dart';
import 'home_screen.dart';
import 'onboarding_screen.dart';
import 'auth_screen.dart';
import 'welcome_screen.dart';

/// Artistic, ultra-smooth 1.4-second brand reveal splash screen for Love Plus.
/// Features:
/// 1. Luxurious rose-pink & velvet-berry gradient (#2A081C -> #4A0E31 -> #1F0616)
///    with warm radial center blooms (#FF2E93 at 32%, #FF75A0 at 24%)
/// 2. Floating glassmorphic light motes & micro-hearts in glowing rose-pink
/// 3. Inset circular ClipOval (scale 1.05) with neon rose-pink rim border
///    and dual #FF2E93 / #FF85B3 bloom — ZERO black square box bleed!
/// 4. Minimal, softly glowing tagline ("Two hearts. One space.") in refined sans-serif
/// 5. Non-blocking concurrent auth/data initialization and 300ms silky cross-fade + zoom handoff.
class AnimatedSplashScreen extends StatefulWidget {
  const AnimatedSplashScreen({super.key});

  @override
  State<AnimatedSplashScreen> createState() => _AnimatedSplashScreenState();
}

class _AnimatedSplashScreenState extends State<AnimatedSplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _mainController;
  late final AnimationController _ambientController;

  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _auraPulse;
  late final Animation<double> _ringScale;
  late final Animation<double> _ringOpacity;
  late final Animation<double> _ringFadeOut;
  late final Animation<double> _textOpacity;
  late final Animation<double> _textSlide;
  late final Animation<double> _letterSpacing;

  Widget? _preloadedTargetRoute;
  bool _isAnimationComplete = false;
  bool _isDisposed = false;
  bool _hasHandedOff = false;

  @override
  void initState() {
    super.initState();

    // 1. Main 1.4-second reveal sequence
    _mainController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    // 2. Ambient continuous breathing & motes loop (3.6s loop)
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();

    // Logo entrance: smooth scale emergence 0.88 -> 1.0 (0ms to 700ms)
    _logoScale = Tween<double>(begin: 0.88, end: 1.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.0, 0.50, curve: Curves.easeOutCubic),
      ),
    );

    // Logo opacity: 0.0 -> 1.0 (0ms to 380ms)
    _logoOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.0, 0.27, curve: Curves.easeOut),
      ),
    );

    // Aura backlight emergence: (100ms to 650ms)
    _auraPulse = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.07, 0.46, curve: Curves.easeOutQuad),
      ),
    );

    // Expanding delicate glass light-ring: 0.88 -> 1.50
    _ringScale = Tween<double>(begin: 0.88, end: 1.50).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.12, 0.72, curve: Curves.easeOutCubic),
      ),
    );

    _ringOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.12, 0.38, curve: Curves.easeOut),
      ),
    );

    _ringFadeOut = Tween<double>(begin: 1.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.38, 0.72, curve: Curves.easeIn),
      ),
    );

    // Staggered tagline opacity: (500ms to 920ms)
    _textOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.35, 0.65, curve: Curves.easeOut),
      ),
    );

    // Staggered tagline slide: Offset(0, 8) -> Offset.zero (500ms to 980ms)
    _textSlide = Tween<double>(begin: 8.0, end: 0.0).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.35, 0.70, curve: Curves.easeOutCubic),
      ),
    );

    // Subtitle letter spacing expansion: 2.2 -> 3.4 (500ms to 1150ms)
    _letterSpacing = Tween<double>(begin: 2.2, end: 3.4).animate(
      CurvedAnimation(
        parent: _mainController,
        curve: const Interval(0.35, 0.80, curve: Curves.easeOutCubic),
      ),
    );

    // Start 1.4-second reveal animation
    _mainController.forward().then((_) {
      if (!_isDisposed && mounted) {
        setState(() {
          _isAnimationComplete = true;
        });
        _attemptHandoff();
      }
    });

    // Run background auth and data init concurrently
    _initializeTargetRoute();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _mainController.dispose();
    _ambientController.dispose();
    super.dispose();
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
        _setTargetRoute(const AuthScreen());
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
    return Scaffold(
      backgroundColor: const Color(0xFF2A081C),
      body: RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Lush Romantic Rose-Pink & Velvet-Berry Backdrop with Warm Radial Center Blooms
            AnimatedBuilder(
              animation: _ambientController,
              builder: (context, child) {
                return CustomPaint(
                  painter: _AuroraBackdropPainter(
                    ambientProgress: _ambientController.value,
                  ),
                  size: Size.infinite,
                );
              },
            ),

            // 2. Floating Glassmorphic Light Motes & Micro-Hearts in Glowing Rose-Pink
            AnimatedBuilder(
              animation: _ambientController,
              builder: (context, child) {
                return CustomPaint(
                  painter: _LightMotesPainter(
                    progress: _ambientController.value,
                  ),
                  size: Size.infinite,
                );
              },
            ),

            // 3. Hero Emblem & Minimal Tagline
            Center(
              child: AnimatedBuilder(
                animation: _mainController,
                builder: (context, child) {
                  final scale = _logoScale.value;
                  final opacity = _logoOpacity.value;
                  final aura = _auraPulse.value;
                  final rScale = _ringScale.value;
                  final rAlpha = (_ringOpacity.value * _ringFadeOut.value).clamp(0.0, 1.0);
                  final textAlpha = _textOpacity.value;
                  final textDy = _textSlide.value;
                  final spacing = _letterSpacing.value;

                  return Opacity(
                    opacity: opacity,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Logo Orb Stack with Expanding Dissolving Light-Ring
                        SizedBox(
                          width: 176,
                          height: 176,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              // Expanding delicate rose-pink glass light-ring
                              if (rAlpha > 0.01)
                                Transform.scale(
                                  scale: rScale,
                                  child: Opacity(
                                    opacity: rAlpha,
                                    child: Container(
                                      width: 154,
                                      height: 154,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: const Color(0xFFFF7EB3).withOpacity(0.55),
                                          width: 1.5,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: const Color(0xFFFF2E93).withOpacity(0.38),
                                            blurRadius: 20,
                                            spreadRadius: 2,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),

                              // Full-size Love+ Plus neon glass orb
                              // Circular ClipOval (scale 1.05) ensures ZERO black corners ever bleed through
                              Transform.scale(
                                scale: scale,
                                child: Container(
                                  width: 154,
                                  height: 154,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: const Color(0xFFFF7EB3).withOpacity(0.45),
                                      width: 1.5,
                                    ),
                                    boxShadow: [
                                      // Primary neon magenta bloom
                                      BoxShadow(
                                        color: const Color(0xFFFF2E93).withOpacity(0.50 * aura),
                                        blurRadius: 42 * aura + 10,
                                        spreadRadius: 3 * aura,
                                      ),
                                      // Secondary soft rose halo
                                      BoxShadow(
                                        color: const Color(0xFFFF85B3).withOpacity(0.35 * aura),
                                        blurRadius: 26 * aura + 6,
                                        spreadRadius: 1 * aura,
                                      ),
                                    ],
                                  ),
                                  child: ClipOval(
                                    child: Transform.scale(
                                      scale: 1.05, // Inset by 2-3px so zero black square edges bleed
                                      child: Image.asset(
                                        'assets/logo.png',
                                        width: 154,
                                        height: 154,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Sleek, minimal softly glowing tagline
                        Transform.translate(
                          offset: Offset(0, textDy),
                          child: Opacity(
                            opacity: textAlpha,
                            child: Text(
                              'Two hearts. One space.',
                              style: GoogleFonts.poppins(
                                fontSize: 14.0,
                                fontWeight: FontWeight.w400,
                                color: Colors.white.withOpacity(0.90),
                                letterSpacing: spacing,
                                shadows: [
                                  Shadow(
                                    color: const Color(0xFFFF2E93).withOpacity(0.60),
                                    blurRadius: 18,
                                  ),
                                  Shadow(
                                    color: const Color(0xFFFF85B3).withOpacity(0.40),
                                    blurRadius: 28,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lush romantic rose-pink & velvet-berry gradient (#2A081C -> #4A0E31 -> #1F0616)
/// with warm radial center blooms (#FF2E93 at 32% opacity, #FF75A0 at 24% opacity)
class _AuroraBackdropPainter extends CustomPainter {
  final double ambientProgress;

  const _AuroraBackdropPainter({required this.ambientProgress});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. Romantic rose-pink & velvet-berry base gradient (#2A081C -> #4A0E31 -> #1F0616)
    const baseGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Color(0xFF2A081C),
        Color(0xFF4A0E31),
        Color(0xFF1F0616),
      ],
      stops: [0.0, 0.48, 1.0],
    );

    final basePaint = Paint()..shader = baseGradient.createShader(rect);
    canvas.drawRect(rect, basePaint);

    // Dynamic subtle breathing phase
    final t = ambientProgress * 2 * math.pi;

    // 2. Warm radial center bloom of #FF2E93 at 32% opacity
    final centerBloom1 = Offset(
      size.width * 0.50 + math.sin(t) * 14,
      size.height * 0.46 + math.cos(t) * 12,
    );
    final radius1 = size.width * 0.75;
    final paint1 = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFF2E93).withOpacity(0.32),
          const Color(0xFFFF2E93).withOpacity(0.12),
          Colors.transparent,
        ],
        stops: const [0.0, 0.50, 1.0],
      ).createShader(
        Rect.fromCircle(center: centerBloom1, radius: radius1),
      );
    canvas.drawCircle(centerBloom1, radius1, paint1);

    // 3. Warm radial center bloom of #FF75A0 at 24% opacity
    final centerBloom2 = Offset(
      size.width * 0.52 - math.cos(t) * 16,
      size.height * 0.48 - math.sin(t) * 14,
    );
    final radius2 = size.width * 0.70;
    final paint2 = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFFFF75A0).withOpacity(0.24),
          const Color(0xFFFF75A0).withOpacity(0.08),
          Colors.transparent,
        ],
        stops: const [0.0, 0.55, 1.0],
      ).createShader(
        Rect.fromCircle(center: centerBloom2, radius: radius2),
      );
    canvas.drawCircle(centerBloom2, radius2, paint2);
  }

  @override
  bool shouldRepaint(covariant _AuroraBackdropPainter oldDelegate) {
    return oldDelegate.ambientProgress != ambientProgress;
  }
}

/// Delicate luminous bokeh motes and micro-hearts drifting upward smoothly
class _LightMotesPainter extends CustomPainter {
  final double progress;

  // 10 deterministic particles (x-factor, speed, size, isHeart, phase, colorIndex)
  static const List<_MoteConfig> _motes = [
    _MoteConfig(0.18, 0.12, 3.2, false, 0.2, 0),
    _MoteConfig(0.32, 0.16, 5.0, true, 1.4, 0), // micro-heart
    _MoteConfig(0.48, 0.09, 2.8, false, 2.7, 1),
    _MoteConfig(0.65, 0.14, 5.5, true, 3.8, 1), // micro-heart
    _MoteConfig(0.82, 0.11, 3.5, false, 4.9, 0),
    _MoteConfig(0.24, 0.18, 2.5, false, 0.8, 2),
    _MoteConfig(0.52, 0.13, 4.8, true, 2.2, 2), // micro-heart
    _MoteConfig(0.74, 0.15, 3.0, false, 3.5, 0),
    _MoteConfig(0.38, 0.10, 2.4, false, 5.1, 1),
    _MoteConfig(0.88, 0.17, 3.2, false, 1.1, 2),
  ];

  static const List<Color> _colors = [
    Color(0xFFFF2E93), // Vivid Neon Pink
    Color(0xFFFF75A0), // Romantic Rose Pink
    Color(0xFFFF85B3), // Soft Luminous Pink
  ];

  const _LightMotesPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    for (final mote in _motes) {
      // Upward smooth continuous wrapping position
      final y = ((1.0 - (progress * mote.speedFactor + mote.phase / (2 * math.pi))) % 1.0) * size.height;
      // Soft sinusoidal horizontal drift
      final drift = math.sin(progress * 2 * math.pi + mote.phase) * 14.0;
      final x = mote.xRel * size.width + drift;

      // Soft vertical fade near edges
      final verticalFade = math.sin((y / size.height).clamp(0.0, 1.0) * math.pi);
      final alpha = (verticalFade * 0.45).clamp(0.0, 1.0);
      final color = _colors[mote.colorIndex];

      if (mote.isHeart) {
        _drawMicroHeart(canvas, Offset(x, y), mote.size, color.withOpacity(alpha));
      } else {
        // Glowing luminous circle
        final glowPaint = Paint()
          ..color = color.withOpacity(alpha * 0.45)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
        canvas.drawCircle(Offset(x, y), mote.size * 1.6, glowPaint);

        final corePaint = Paint()..color = color.withOpacity(alpha * 0.95);
        canvas.drawCircle(Offset(x, y), mote.size * 0.8, corePaint);
      }
    }
  }

  void _drawMicroHeart(Canvas canvas, Offset center, double size, Color color) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final path = Path();
    final s = size * 0.8;
    final ox = center.dx;
    final oy = center.dy;

    path.moveTo(ox, oy + s * 0.35);
    path.cubicTo(
      ox - s * 0.8, oy - s * 0.5,
      ox - s * 0.8, oy - s * 1.0,
      ox, oy - s * 0.5,
    );
    path.cubicTo(
      ox + s * 0.8, oy - s * 1.0,
      ox + s * 0.8, oy - s * 0.5,
      ox, oy + s * 0.35,
    );
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _LightMotesPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}

class _MoteConfig {
  final double xRel;
  final double speedFactor;
  final double size;
  final bool isHeart;
  final double phase;
  final int colorIndex;

  const _MoteConfig(
    this.xRel,
    this.speedFactor,
    this.size,
    this.isHeart,
    this.phase,
    this.colorIndex,
  );
}
