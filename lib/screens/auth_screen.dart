import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import '../main.dart';
import '../services/auth_service.dart';
import '../widgets/bouncing_button.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> with TickerProviderStateMixin {
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();

  late final AnimationController _backdropController;
  late final AnimationController _orbitController;

  bool _isLogin = true;
  bool _isLoading = false;
  bool _isGoogleLoading = false;
  bool _isAppleLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;
  String? _confirmationBanner;

  bool get _isAnyAuthLoading => _isLoading || _isGoogleLoading || _isAppleLoading;
  bool get _supportsAppleSignIn => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  @override
  void initState() {
    super.initState();
    _backdropController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    )..repeat();

    _orbitController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 26),
    )..repeat();
  }

  @override
  void dispose() {
    _backdropController.dispose();
    _orbitController.dispose();
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submitEmail() async {
    if (_isAnyAuthLoading) return;

    final name = _nameController.text.trim();
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (!_isLogin && name.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter your name.';
        _confirmationBanner = null;
      });
      return;
    }

    if (email.isEmpty || password.isEmpty) {
      setState(() {
        _errorMessage = 'Please fill in your email and password.';
        _confirmationBanner = null;
      });
      return;
    }

    if (!AuthService.isValidEmail(email)) {
      setState(() {
        _errorMessage = 'Please enter a valid email address.';
        _confirmationBanner = null;
      });
      return;
    }

    if (!_isLogin && password.length < 6) {
      setState(() {
        _errorMessage = 'Password must be at least 6 characters.';
        _confirmationBanner = null;
      });
      return;
    }

    final isSignUp = !_isLogin;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _confirmationBanner = null;
    });

    try {
      if (!isSignUp) {
        await AuthService.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
      } else {
        final UserCredential cred = await AuthService.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );

        if (cred.user != null) {
          if (name.isNotEmpty) {
            try {
              await cred.user!.updateDisplayName(name);
            } catch (_) {}
          }
          await _createUserDoc(cred.user!, customName: name);
        }
      }

      // Safety net: if AuthScreen was mounted standalone outside RootScreen,
      // route into RootScreen immediately so the user never stays stuck on AuthScreen.
      if (mounted && context.findAncestorWidgetOfExactType<RootScreen>() == null) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const RootScreen()),
          (route) => false,
        );
      }
    } on FirebaseAuthException catch (e) {
      debugPrint('AuthScreen FirebaseAuthException (${isSignUp ? "sign-up" : "login"}): [${e.code}] ${e.message}');
      if (mounted) {
        setState(() => _errorMessage = _mapAuthError(e, isSignUp: isSignUp));
      }
    } catch (e) {
      debugPrint('AuthScreen unexpected exception (${isSignUp ? "sign-up" : "login"}): $e');
      if (mounted) {
        setState(() {
          _errorMessage = isSignUp
              ? 'Sign-up error (unexpected): $e'
              : 'Login error (unexpected): $e';
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _submitGoogle() async {
    if (_isAnyAuthLoading) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _isGoogleLoading = true;
      _errorMessage = null;
      _confirmationBanner = null;
    });

    try {
      final UserCredential? cred = await AuthService.signInWithGoogle();
      if (cred == null) return;

      if (cred.user != null) {
        await _createUserDoc(cred.user!);
      }

      if (mounted && context.findAncestorWidgetOfExactType<RootScreen>() == null) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const RootScreen()),
          (route) => false,
        );
      }
    } on AuthServiceException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message ?? 'Google sign-in failed. Please try again.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Google sign-in error: $e');
      }
    } finally {
      if (mounted) setState(() => _isGoogleLoading = false);
    }
  }

  Future<void> _submitApple() async {
    if (_isAnyAuthLoading) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _isAppleLoading = true;
      _errorMessage = null;
      _confirmationBanner = null;
    });

    try {
      final AppleSignInResult? result = await AuthService.signInWithApple();
      if (result == null) return;

      final user = result.userCredential.user;
      if (user != null) {
        await _createUserDoc(user, customName: result.displayName);
      }

      if (mounted && context.findAncestorWidgetOfExactType<RootScreen>() == null) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const RootScreen()),
          (route) => false,
        );
      }
    } on AuthServiceException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message);
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        setState(() => _errorMessage = e.message ?? 'Sign in with Apple failed. Please try again.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Apple sign-in error: $e');
      }
    } finally {
      if (mounted) setState(() => _isAppleLoading = false);
    }
  }

  String _mapAuthError(FirebaseAuthException e, {required bool isSignUp}) {
    if (isSignUp) {
      switch (e.code) {
        case 'email-already-in-use':
          return 'An account already exists with this email. Try logging in.';
        case 'invalid-email':
          return 'Please enter a valid email address.';
        case 'weak-password':
          return 'Password is too weak. Use at least 6 characters.';
        case 'operation-not-allowed':
          return 'Email/Password sign-up is not enabled in Firebase.';
        case 'too-many-requests':
          return 'Too many attempts. Please wait a moment and try again.';
        case 'network-request-failed':
          return 'Network error. Check your internet connection.';
        default:
          return 'Sign-up error (${e.code}): ${e.message ?? "Unknown error"}';
      }
    }

    switch (e.code) {
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password. Please try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait a moment and try again.';
      case 'network-request-failed':
        return 'Network error. Check your internet connection.';
      default:
        return 'Login error (${e.code}): ${e.message ?? "Unknown error"}';
    }
  }

  Future<void> _openForgotPasswordSheet() async {
    FocusScope.of(context).unfocus();
    final bool? sent = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.72),
      builder: (context) => _ForgotPasswordSheet(
        initialEmail: _emailController.text.trim(),
      ),
    );

    if (sent == true && mounted) {
      setState(() {
        _errorMessage = null;
        _confirmationBanner =
            'Password reset link sent! Check your inbox (and spam folder) to set a new password.';
      });
    }
  }

  Future<void> _createUserDoc(User user, {String? customName}) async {
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (!doc.exists) {
        final Map<String, dynamic> initialData = {
          'uid': user.uid,
          'email': user.email,
          'phone': user.phoneNumber,
          'createdAt': FieldValue.serverTimestamp(),
        };
        final resolvedName = (customName != null && customName.trim().isNotEmpty)
            ? customName.trim()
            : user.displayName?.trim();
        if (resolvedName != null && resolvedName.isNotEmpty) {
          initialData['name'] = resolvedName;
        }
        if (user.photoURL != null && user.photoURL!.trim().isNotEmpty) {
          initialData['photoUrl'] = user.photoURL!.trim();
        }
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set(initialData);
      }
    } catch (e) {
      debugPrint('Error creating user doc in Firestore: $e');
    }
  }

  void _switchMode(bool toLogin) {
    if (_isLogin == toLogin || _isAnyAuthLoading) return;
    setState(() {
      _isLogin = toLogin;
      _errorMessage = null;
      _confirmationBanner = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070104),
      resizeToAvoidBottomInset: true,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Living Velvet Crimson & Rose-Gold Animated Backdrop
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _backdropController,
              builder: (context, _) {
                return CustomPaint(
                  painter: _VelvetBackdropPainter(progress: _backdropController.value),
                  size: Size.infinite,
                );
              },
            ),
          ),

          // 2. Centered Content: Logo Medallion + LOVE+ Lockup + Frosted Glass Card
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildMedallionHeader(),
                      const SizedBox(height: 26),
                      _buildFrostedAuthCard(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMedallionHeader() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 84x84 Glossy Circular Medallion with Counter-Rotating Rose-Gold Constellation Rings
        SizedBox(
          width: 132,
          height: 132,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Soft Ambient Rose-Pink Aura Behind Medallion
              Container(
                width: 102,
                height: 102,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF4D79).withOpacity(0.42),
                      blurRadius: 34,
                      spreadRadius: 4,
                    ),
                    BoxShadow(
                      color: const Color(0xFFFFD1DC).withOpacity(0.18),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                  ],
                ),
              ),

              // Counter-Rotating Thin Rose-Gold Constellation Rings
              RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _orbitController,
                  builder: (context, _) {
                    return CustomPaint(
                      size: const Size(132, 132),
                      painter: _ConstellationRingsPainter(progress: _orbitController.value),
                    );
                  },
                ),
              ),

              // Glossy 84x84 Circular Rose-Pink Glass Frame + Actual App Icon
              Container(
                width: 84,
                height: 84,
                padding: const EdgeInsets.all(2.2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFFFD1DC),
                      Color(0xFFFF4D79),
                      Color(0xFF9E1F46),
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF4D79).withOpacity(0.45),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Container(
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFF260711),
                  ),
                  child: ClipOval(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Transform.scale(
                          scale: 1.07,
                          child: Image.asset(
                            'assets/images/app_logo.png',
                            fit: BoxFit.cover,
                          ),
                        ),
                        // Subtle Top-Left Specular Glass Sheen
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Colors.white.withOpacity(0.24),
                                Colors.white.withOpacity(0.04),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.38, 0.72],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // Rounded Display "Love Plus" Lockup Flanked by Thin Rose-Gold Shimmer Lines
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: Container(
                height: 1,
                margin: const EdgeInsets.only(right: 14, left: 8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      Colors.transparent,
                      const Color(0xFFFFD1DC).withOpacity(0.55),
                      const Color(0xFFFF4D79).withOpacity(0.75),
                    ],
                  ),
                ),
              ),
            ),
            Stack(
              alignment: Alignment.center,
              children: [
                // Subtle Rose-Pink Outer Glow Layer
                Text(
                  'Love Plus',
                  style: GoogleFonts.nunito(
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: Colors.transparent,
                    shadows: [
                      Shadow(
                        color: const Color(0xFFFF4D79).withOpacity(0.68),
                        blurRadius: 18,
                      ),
                      Shadow(
                        color: const Color(0xFFFF85A2).withOpacity(0.42),
                        blurRadius: 8,
                      ),
                    ],
                  ),
                ),
                // Soft White-to-Blush Gradient Foreground
                ShaderMask(
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Color(0xFFFFFFFF),
                      Color(0xFFFFE5EC),
                      Color(0xFFFFB3C6),
                    ],
                  ).createShader(bounds),
                  child: Text(
                    'Love Plus',
                    style: GoogleFonts.nunito(
                      fontSize: 34,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
            Expanded(
              child: Container(
                height: 1,
                margin: const EdgeInsets.only(left: 14, right: 8),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      const Color(0xFFFF4D79).withOpacity(0.75),
                      const Color(0xFFFFD1DC).withOpacity(0.55),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),

        const SizedBox(height: 6),

        // Slogan Subtitle
        Text(
          'Elevating couples online',
          style: GoogleFonts.nunito(
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
            letterSpacing: 1.2,
            color: const Color(0xFFFFD1DC).withOpacity(0.84),
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _buildFrostedAuthCard() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.55),
            blurRadius: 36,
            offset: const Offset(0, 18),
          ),
          BoxShadow(
            color: const Color(0xFFFF4D79).withOpacity(0.14),
            blurRadius: 28,
            spreadRadius: 1,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(28),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: Container(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 24),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  const Color(0xFF330C1A).withOpacity(0.68),
                  const Color(0xFF19050C).withOpacity(0.78),
                  const Color(0xFF100307).withOpacity(0.84),
                ],
              ),
              border: Border.all(
                color: const Color(0xFFFF4D79).withOpacity(0.32),
                width: 1.2,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Smooth Sliding Pill Mode Switcher
                _buildModeToggle(),

                const SizedBox(height: 22),

                // Confirmation Banner (after password reset email is sent)
                if (_confirmationBanner != null) ...[
                  _buildStatusBanner(
                    message: _confirmationBanner!,
                    isError: false,
                  ),
                  const SizedBox(height: 16),
                ],

                // Your Name Field (smoothly revealed in Create Account mode)
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  child: _isLogin
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: _buildInputField(
                            controller: _nameController,
                            hint: 'Your Name',
                            icon: Icons.person_outline_rounded,
                            textInputAction: TextInputAction.next,
                            textCapitalization: TextCapitalization.words,
                          ),
                        ),
                ),

                // Email Field
                _buildInputField(
                  controller: _emailController,
                  hint: 'Email Address',
                  icon: Icons.mail_outline_rounded,
                  keyboardType: TextInputType.emailAddress,
                  textInputAction: TextInputAction.next,
                ),

                const SizedBox(height: 14),

                // Password Field with Show/Hide Eye Toggle
                _buildInputField(
                  controller: _passwordController,
                  hint: 'Password',
                  icon: Icons.lock_outline_rounded,
                  isPassword: true,
                  obscureText: _obscurePassword,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) {
                    if (!_isLoading) _submitEmail();
                  },
                  suffixIcon: IconButton(
                    onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      color: const Color(0xFFFFD1DC).withOpacity(0.68),
                      size: 20,
                    ),
                    splashRadius: 20,
                  ),
                ),

                // Forgot Password Link (Log In Mode Only)
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: _isLogin
                      ? Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: GestureDetector(
                              onTap: _isAnyAuthLoading ? null : _openForgotPasswordSheet,
                              behavior: HitTestBehavior.opaque,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                child: Text(
                                  'Forgot Password?',
                                  style: GoogleFonts.poppins(
                                    color: const Color(0xFFFFB3C6),
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: 0.2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),

                // Inline Error Message
                if (_errorMessage != null) ...[
                  const SizedBox(height: 14),
                  _buildStatusBanner(
                    message: _errorMessage!,
                    isError: true,
                  ),
                ],

                const SizedBox(height: 22),

                // Primary Warm Rose-Pink Gradient CTA Button
                _buildPrimaryButton(
                  label: _isLogin ? 'Log In' : 'Create Account',
                  isLoading: _isLoading,
                  onTap: _submitEmail,
                ),

                _buildOrDivider(),

                if (_supportsAppleSignIn) ...[
                  _buildAppleButton(),
                  const SizedBox(height: 12),
                ],

                _buildGoogleButton(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildModeToggle() {
    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.38),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: const Color(0xFFFFD1DC).withOpacity(0.14),
          width: 1,
        ),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: _isLogin ? Alignment.centerLeft : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1.0,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF3366), Color(0xFFFF6B8B)],
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF3366).withOpacity(0.42),
                      blurRadius: 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _switchMode(true),
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 200),
                      style: GoogleFonts.poppins(
                        fontSize: 13.5,
                        fontWeight: _isLogin ? FontWeight.w600 : FontWeight.w500,
                        color: _isLogin
                            ? Colors.white
                            : const Color(0xFFFFD1DC).withOpacity(0.65),
                      ),
                      child: const Text('Log In'),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _switchMode(false),
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 200),
                      style: GoogleFonts.poppins(
                        fontSize: 13.5,
                        fontWeight: !_isLogin ? FontWeight.w600 : FontWeight.w500,
                        color: !_isLogin
                            ? Colors.white
                            : const Color(0xFFFFD1DC).withOpacity(0.65),
                      ),
                      child: const Text('Create Account'),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool isPassword = false,
    bool obscureText = false,
    TextInputType? keyboardType,
    TextInputAction? textInputAction,
    TextCapitalization textCapitalization = TextCapitalization.none,
    Widget? suffixIcon,
    ValueChanged<String>? onSubmitted,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF220711).withOpacity(0.65),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFFFD1DC).withOpacity(0.18),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.22),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: TextField(
        controller: controller,
        obscureText: isPassword ? obscureText : false,
        keyboardType: keyboardType,
        textInputAction: textInputAction,
        textCapitalization: textCapitalization,
        autocorrect: !isPassword && keyboardType != TextInputType.emailAddress,
        enabled: !_isAnyAuthLoading,
        onChanged: (_) {
          if (_errorMessage != null || _confirmationBanner != null) {
            setState(() {
              _errorMessage = null;
              _confirmationBanner = null;
            });
          }
        },
        onSubmitted: onSubmitted,
        cursorColor: const Color(0xFFFF6B8B),
        style: GoogleFonts.poppins(
          color: Colors.white,
          fontSize: 14.5,
          fontWeight: FontWeight.w400,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: GoogleFonts.poppins(
            color: const Color(0xFFFFD1DC).withOpacity(0.45),
            fontSize: 14,
          ),
          prefixIcon: Icon(
            icon,
            color: const Color(0xFFFF6B8B),
            size: 20,
          ),
          suffixIcon: suffixIcon,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(18),
            borderSide: BorderSide(
              color: const Color(0xFFFF4D79).withOpacity(0.75),
              width: 1.4,
            ),
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        ),
      ),
    );
  }

  Widget _buildStatusBanner({required String message, required bool isError}) {
    final borderColor = isError
        ? const Color(0xFFFF5E7E).withOpacity(0.55)
        : const Color(0xFF34D399).withOpacity(0.5);
    final bgColor = isError
        ? const Color(0xFFFF3366).withOpacity(0.14)
        : const Color(0xFF10B981).withOpacity(0.14);
    final iconColor = isError ? const Color(0xFFFF85A2) : const Color(0xFF6EE7B7);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1.1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Icon(
              isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
              color: iconColor,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.poppins(
                color: Colors.white.withOpacity(0.94),
                fontSize: 12.5,
                height: 1.4,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrDivider() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        children: [
          Expanded(
            child: Divider(
              color: const Color(0xFFFFD1DC).withOpacity(0.18),
              thickness: 1,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Text(
              'OR',
              style: GoogleFonts.poppins(
                color: const Color(0xFFFFD1DC).withOpacity(0.62),
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.4,
              ),
            ),
          ),
          Expanded(
            child: Divider(
              color: const Color(0xFFFFD1DC).withOpacity(0.18),
              thickness: 1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAppleButton() {
    if (_isAppleLoading) {
      return Container(
        height: 50,
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: Colors.white.withOpacity(0.22),
            width: 1,
          ),
        ),
        alignment: Alignment.center,
        child: const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2.2,
            valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Colors.white.withOpacity(0.2),
          width: 1,
        ),
      ),
      child: SignInWithAppleButton(
        onPressed: _isAnyAuthLoading ? () {} : _submitApple,
        text: 'Continue with Apple',
        height: 50,
        style: SignInWithAppleButtonStyle.black,
        borderRadius: const BorderRadius.all(Radius.circular(15)),
      ),
    );
  }

  Widget _buildGoogleButton() {
    return BouncingButton(
      onTap: _isAnyAuthLoading ? () {} : _submitGoogle,
      child: Container(
        height: 50,
        decoration: BoxDecoration(
          color: const Color(0xF7FFFFFF),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: const Color(0x44FFD1DC),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.18),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: _isGoogleLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF1F1F1F)),
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CustomPaint(
                    size: Size(19, 19),
                    painter: _GoogleGLogoPainter(),
                  ),
                  const SizedBox(width: 11),
                  Text(
                    'Continue with Google',
                    style: GoogleFonts.poppins(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF1F1F1F),
                      letterSpacing: 0.2,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildPrimaryButton({
    required String label,
    required bool isLoading,
    required VoidCallback onTap,
  }) {
    return BouncingButton(
      onTap: _isAnyAuthLoading ? () {} : onTap,
      child: Container(
        height: 54,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(
            colors: [Color(0xFFFF3366), Color(0xFFFF6B8B)],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFFF3366).withOpacity(0.45),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: const Color(0xFFFFD1DC).withOpacity(0.18),
              blurRadius: 8,
              offset: const Offset(0, -1),
            ),
          ],
        ),
        alignment: Alignment.center,
        child: isLoading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : Text(
                label,
                style: GoogleFonts.poppins(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.4,
                  color: Colors.white,
                ),
              ),
      ),
    );
  }
}

/// Velvet-Glass Modal Bottom Sheet for Firebase Password Reset
class _ForgotPasswordSheet extends StatefulWidget {
  final String initialEmail;

  const _ForgotPasswordSheet({required this.initialEmail});

  @override
  State<_ForgotPasswordSheet> createState() => _ForgotPasswordSheetState();
}

class _ForgotPasswordSheetState extends State<_ForgotPasswordSheet> {
  late final TextEditingController _resetEmailController;
  bool _isSending = false;
  bool _isSent = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _resetEmailController = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _resetEmailController.dispose();
    super.dispose();
  }

  Future<void> _sendResetLink() async {
    final email = _resetEmailController.text.trim();
    if (email.isEmpty) {
      setState(() => _errorText = 'Please enter your email address.');
      return;
    }
    if (!AuthService.isValidEmail(email)) {
      setState(() => _errorText = 'Please enter a valid email address.');
      return;
    }

    setState(() {
      _isSending = true;
      _errorText = null;
    });

    try {
      await AuthService.sendPasswordResetEmail(email);
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _isSent = true;
      });
    } on AuthServiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _errorText = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _errorText = 'Could not send reset link. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 28),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF330A18).withOpacity(0.94),
                  const Color(0xFF15040A).withOpacity(0.97),
                ],
              ),
              border: Border(
                top: BorderSide(
                  color: const Color(0xFFFF4D79).withOpacity(0.45),
                  width: 1.3,
                ),
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFFF4D79).withOpacity(0.22),
                  blurRadius: 32,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Rose-Gold Sheet Drag Handle
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: const Color(0xFFFFD1DC).withOpacity(0.35),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF3366), Color(0xFFFF6B8B)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF3366).withOpacity(0.42),
                              blurRadius: 14,
                            ),
                          ],
                        ),
                        child: Icon(
                          _isSent
                              ? Icons.mark_email_read_rounded
                              : Icons.lock_reset_rounded,
                          color: Colors.white,
                          size: 21,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _isSent ? 'Reset Link Sent' : 'Forgot Password?',
                              style: GoogleFonts.poppins(
                                color: Colors.white,
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              _isSent
                                  ? 'Check your email inbox'
                                  : 'We’ll email you a secure reset link',
                              style: GoogleFonts.poppins(
                                color: const Color(0xFFFFD1DC).withOpacity(0.68),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _isSending
                            ? null
                            : () => Navigator.of(context).pop(_isSent),
                        icon: Icon(
                          Icons.close_rounded,
                          color: const Color(0xFFFFD1DC).withOpacity(0.75),
                        ),
                        splashRadius: 20,
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  if (_isSent) ...[
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withOpacity(0.14),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: const Color(0xFF34D399).withOpacity(0.48),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Padding(
                            padding: EdgeInsets.only(top: 2),
                            child: Icon(
                              Icons.check_circle_rounded,
                              color: Color(0xFF6EE7B7),
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Password reset link sent! Check your inbox (and spam folder) to set a new password.',
                              style: GoogleFonts.poppins(
                                color: Colors.white.withOpacity(0.95),
                                fontSize: 13,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    BouncingButton(
                      onTap: () => Navigator.of(context).pop(true),
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF3366), Color(0xFFFF6B8B)],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF3366).withOpacity(0.42),
                              blurRadius: 16,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'Back to Log In',
                          style: GoogleFonts.poppins(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ] else ...[
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF220711).withOpacity(0.75),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: _errorText != null
                              ? const Color(0xFFFF5E7E).withOpacity(0.8)
                              : const Color(0xFFFFD1DC).withOpacity(0.22),
                          width: 1.2,
                        ),
                      ),
                      child: TextField(
                        controller: _resetEmailController,
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.done,
                        autocorrect: false,
                        enabled: !_isSending,
                        cursorColor: const Color(0xFFFF6B8B),
                        onChanged: (_) {
                          if (_errorText != null) {
                            setState(() => _errorText = null);
                          }
                        },
                        onSubmitted: (_) {
                          if (!_isSending) _sendResetLink();
                        },
                        style: GoogleFonts.poppins(color: Colors.white, fontSize: 14.5),
                        decoration: InputDecoration(
                          hintText: 'Enter your account email',
                          hintStyle: GoogleFonts.poppins(
                            color: const Color(0xFFFFD1DC).withOpacity(0.45),
                            fontSize: 14,
                          ),
                          prefixIcon: const Icon(
                            Icons.mail_outline_rounded,
                            color: Color(0xFFFF6B8B),
                            size: 20,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(18),
                            borderSide: BorderSide(
                              color: const Color(0xFFFF4D79).withOpacity(0.75),
                              width: 1.4,
                            ),
                          ),
                          filled: true,
                          fillColor: Colors.transparent,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                        ),
                      ),
                    ),
                    if (_errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _errorText!,
                        style: GoogleFonts.poppins(
                          color: const Color(0xFFFF85A2),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    BouncingButton(
                      onTap: _isSending ? () {} : _sendResetLink,
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF3366), Color(0xFFFF6B8B)],
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF3366).withOpacity(0.44),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: _isSending
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.3,
                                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                ),
                              )
                            : Text(
                                'Send Reset Link',
                                style: GoogleFonts.poppins(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Deep Velvet Crimson-Burgundy Radial Gradient + Drifting Ambient Rose Orbs +
/// Floating Translucent Rose Petals + 4-Point Sparkle Particles
class _VelvetBackdropPainter extends CustomPainter {
  final double progress;

  const _VelvetBackdropPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // 1. Deep Velvet Crimson-Burgundy Radial Gradient (#260711 -> #120308 -> #070104)
    final bgPaint = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0.0, -0.35),
        radius: 1.25,
        colors: [
          Color(0xFF260711),
          Color(0xFF120308),
          Color(0xFF070104),
        ],
        stops: [0.0, 0.55, 1.0],
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    const twoPi = math.pi * 2;
    final t = progress * twoPi;

    // 2. Drifting Rose-Pink (#FF4D79) & Rose-Gold (#FFD1DC) Ambient Glow Orbs
    _drawGlowOrb(
      canvas,
      center: Offset(
        size.width * (0.20 + 0.08 * math.sin(t)),
        size.height * (0.18 + 0.05 * math.cos(t)),
      ),
      radius: size.width * 0.52,
      color: const Color(0xFFFF4D79).withOpacity(0.18),
    );
    _drawGlowOrb(
      canvas,
      center: Offset(
        size.width * (0.82 + 0.07 * math.cos(t * 0.9)),
        size.height * (0.26 + 0.06 * math.sin(t * 1.1)),
      ),
      radius: size.width * 0.44,
      color: const Color(0xFFFFD1DC).withOpacity(0.11),
    );
    _drawGlowOrb(
      canvas,
      center: Offset(
        size.width * (0.50 + 0.10 * math.sin(t + 1.4)),
        size.height * (0.84 + 0.05 * math.cos(t + 0.8)),
      ),
      radius: size.width * 0.62,
      color: const Color(0xFFFF4D79).withOpacity(0.14),
    );

    // 3. Floating Translucent Rose Petals
    for (int i = 0; i < 11; i++) {
      final seed = i * 1.37;
      final cycle = (progress + i / 11.0) % 1.0;
      final x = size.width * ((0.08 + 0.84 * ((math.sin(seed * 7.3) + 1) / 2)) +
          0.045 * math.sin(t + seed));
      final y = size.height * (1.08 - cycle * 1.18);
      final petalSize = 7.0 + (i % 4) * 2.8;
      final angle = math.sin(t * 0.8 + seed) * 0.9 + seed;
      final fade = math.sin(cycle * math.pi).clamp(0.0, 1.0);

      _drawRosePetal(
        canvas,
        center: Offset(x, y),
        size: petalSize,
        angle: angle,
        color: (i.isEven ? const Color(0xFFFF4D79) : const Color(0xFFFFD1DC))
            .withOpacity(0.18 * fade),
      );
    }

    // 4. Twinkling 4-Point Sparkle Particles
    for (int i = 0; i < 16; i++) {
      final seed = i * 2.13;
      final x = size.width * (0.06 + 0.88 * ((math.sin(seed * 4.7) + 1) / 2));
      final y = size.height * (0.05 + 0.88 * ((math.cos(seed * 3.1) + 1) / 2));
      final twinkle = 0.25 + 0.75 * ((math.sin(t * 2.0 + seed * 3.0) + 1) / 2);
      final starRadius = (2.8 + (i % 3) * 1.5) * (0.75 + 0.25 * twinkle);

      _drawFourPointStar(
        canvas,
        center: Offset(x, y),
        radius: starRadius,
        color: (i % 3 == 0 ? const Color(0xFFFFD1DC) : Colors.white)
            .withOpacity(0.45 * twinkle),
      );
    }
  }

  void _drawGlowOrb(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
  }) {
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [color, color.withOpacity(0.0)],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius, paint);
  }

  void _drawRosePetal(
    Canvas canvas, {
    required Offset center,
    required double size,
    required double angle,
    required Color color,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);

    final path = Path()
      ..moveTo(0, -size)
      ..cubicTo(size * 0.85, -size * 0.35, size * 0.65, size * 0.75, 0, size)
      ..cubicTo(-size * 0.65, size * 0.75, -size * 0.85, -size * 0.35, 0, -size)
      ..close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  void _drawFourPointStar(
    Canvas canvas, {
    required Offset center,
    required double radius,
    required Color color,
  }) {
    final inner = radius * 0.24;
    final path = Path()
      ..moveTo(center.dx, center.dy - radius)
      ..quadraticBezierTo(center.dx + inner * 0.4, center.dy - inner * 0.4, center.dx + radius, center.dy)
      ..quadraticBezierTo(center.dx + inner * 0.4, center.dy + inner * 0.4, center.dx, center.dy + radius)
      ..quadraticBezierTo(center.dx - inner * 0.4, center.dy + inner * 0.4, center.dx - radius, center.dy)
      ..quadraticBezierTo(center.dx - inner * 0.4, center.dy - inner * 0.4, center.dx, center.dy - radius)
      ..close();

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _VelvetBackdropPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Two Counter-Rotating Thin Rose-Gold Constellation Rings Around the Logo Medallion
class _ConstellationRingsPainter extends CustomPainter {
  final double progress;

  const _ConstellationRingsPainter({required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const twoPi = math.pi * 2;

    // Inner ring (rotates clockwise)
    _drawOrbitRing(
      canvas: canvas,
      center: center,
      radius: 51,
      rotation: progress * twoPi,
      strokeColor: const Color(0xFFFFD1DC).withOpacity(0.42),
      nodeColor: const Color(0xFFFFD1DC).withOpacity(0.9),
      arcCount: 3,
      nodeAngles: const [0.3, 2.5, 4.7],
    );

    // Outer ring (rotates counter-clockwise)
    _drawOrbitRing(
      canvas: canvas,
      center: center,
      radius: 62,
      rotation: -progress * twoPi * 0.75,
      strokeColor: const Color(0xFFFF4D79).withOpacity(0.36),
      nodeColor: const Color(0xFFFF85A2).withOpacity(0.88),
      arcCount: 4,
      nodeAngles: const [0.9, 2.7, 4.1, 5.6],
    );
  }

  void _drawOrbitRing({
    required Canvas canvas,
    required Offset center,
    required double radius,
    required double rotation,
    required Color strokeColor,
    required Color nodeColor,
    required int arcCount,
    required List<double> nodeAngles,
  }) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    final ringPaint = Paint()
      ..color = strokeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    final segmentSpan = (math.pi * 2) / arcCount;
    for (int i = 0; i < arcCount; i++) {
      final startAngle = rotation + i * segmentSpan;
      canvas.drawArc(rect, startAngle, segmentSpan * 0.72, false, ringPaint);
    }

    final nodePaint = Paint()
      ..color = nodeColor
      ..style = PaintingStyle.fill;
    final haloPaint = Paint()
      ..color = nodeColor.withOpacity(0.32)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    for (final angle in nodeAngles) {
      final a = rotation + angle;
      final pt = Offset(
        center.dx + radius * math.cos(a),
        center.dy + radius * math.sin(a),
      );
      canvas.drawCircle(pt, 3.2, haloPaint);
      canvas.drawCircle(pt, 1.7, nodePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _ConstellationRingsPainter oldDelegate) =>
      oldDelegate.progress != progress;
}


/// Official 4-Color Google 'G' Logo (Blue, Green, Yellow, Red)
class _GoogleGLogoPainter extends CustomPainter {
  const _GoogleGLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = size.width / 24.0;
    canvas.save();
    canvas.scale(scale, scale);

    final Paint paint = Paint()
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    paint.color = const Color(0xFF4285F4);
    final Path bluePath = Path()
      ..moveTo(23.745, 12.27)
      ..cubicTo(23.745, 11.57, 23.685, 10.87, 23.555, 10.2)
      ..lineTo(12.0, 10.2)
      ..lineTo(12.0, 14.71)
      ..lineTo(18.6, 14.71)
      ..cubicTo(18.31, 16.23, 17.46, 17.53, 16.2, 18.39)
      ..lineTo(16.2, 21.44)
      ..lineTo(20.08, 21.44)
      ..cubicTo(22.35, 19.35, 23.745, 16.27, 23.745, 12.27)
      ..close();
    canvas.drawPath(bluePath, paint);

    paint.color = const Color(0xFF34A853);
    final Path greenPath = Path()
      ..moveTo(12.0, 24.0)
      ..cubicTo(15.24, 24.0, 17.95, 22.92, 19.93, 21.09)
      ..lineTo(16.05, 18.04)
      ..cubicTo(14.97, 18.76, 13.6, 19.2, 12.0, 19.2)
      ..cubicTo(8.88, 19.2, 6.23, 17.1, 5.28, 14.27)
      ..lineTo(1.24, 14.27)
      ..lineTo(1.24, 17.42)
      ..cubicTo(3.26, 21.4, 7.33, 24.0, 12.0, 24.0)
      ..close();
    canvas.drawPath(greenPath, paint);

    paint.color = const Color(0xFFFBBC05);
    final Path yellowPath = Path()
      ..moveTo(5.28, 14.27)
      ..cubicTo(5.03, 13.55, 4.9, 12.78, 4.9, 12.0)
      ..cubicTo(4.9, 11.22, 5.03, 10.45, 5.28, 9.73)
      ..lineTo(5.28, 6.58)
      ..lineTo(1.24, 6.58)
      ..cubicTo(0.45, 8.15, 0.0, 9.92, 0.0, 12.0)
      ..cubicTo(0.0, 14.08, 0.45, 15.85, 1.24, 17.42)
      ..lineTo(5.28, 14.27)
      ..close();
    canvas.drawPath(yellowPath, paint);

    paint.color = const Color(0xFFEA4335);
    final Path redPath = Path()
      ..moveTo(12.0, 4.75)
      ..cubicTo(13.77, 4.75, 15.35, 5.36, 16.6, 6.55)
      ..lineTo(20.02, 3.13)
      ..cubicTo(17.95, 1.19, 15.24, 0.0, 12.0, 0.0)
      ..cubicTo(7.33, 0.0, 3.26, 2.6, 1.24, 6.58)
      ..lineTo(5.28, 9.73)
      ..cubicTo(6.23, 6.9, 8.88, 4.75, 12.0, 4.75)
      ..close();
    canvas.drawPath(redPath, paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
