import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:provider/provider.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:device_preview/device_preview.dart';

import 'providers/app_state.dart';
import 'screens/onboarding_screen.dart';
import 'screens/home_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widgets/romantic_loading_overlay.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'screens/auth_screen.dart';
import 'screens/splash_screen.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'services/notification_service.dart';
import 'services/home_widget_service.dart';
import 'services/ad_service.dart';
import 'services/iap_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  if (!kIsWeb) {
    try {
      await HomeWidgetService.init();
    } catch (e) {
      debugPrint("HomeWidgetService init error: $e");
    }
  }

  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
  } catch (e) {
    debugPrint("Firebase initializeApp error: $e");
  }

  try {
    FirebaseFirestore.instance.settings = const Settings(
      persistenceEnabled: true,
      cacheSizeBytes: Settings.CACHE_SIZE_UNLIMITED,
    );
  } catch (e) {
    debugPrint("Firestore settings error: $e");
  }

  if (!kIsWeb) {
    // Register top-level FCM background handler synchronously before runApp
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    // Non-blocking async background services for instant startup UI
    unawaited(Future(() async {
      try {
        await NotificationService.initialize();
        await NotificationService.requestPermissions();
        NotificationService.syncFCMToken();
      } catch (e) {
        debugPrint("NotificationService init error: $e");
      }

      try {
        await AdService.initializeWithConsent();
      } catch (e) {
        debugPrint("AdService init error: $e");
      }

      try {
        await IapService.initialize();
      } catch (e) {
        debugPrint("IapService init error: $e");
      }
    }));
  }

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Scaffold(
      body: RomanticLoadingOverlay(customMessage: "Oops, something broke our heart... \n${details.exceptionAsString()}"),
    );
  };

  final prefs = await SharedPreferences.getInstance();
  final hasSeenWelcome = prefs.getBool('has_seen_welcome') ?? false;

  runApp(
    DevicePreview(
      enabled: false,
      builder: (context) => MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AppState()),
        ],
        child: MyApp(hasSeenWelcome: hasSeenWelcome),
      ),
    ),
  );
}

class MyApp extends StatelessWidget {
  final bool hasSeenWelcome;
  const MyApp({super.key, this.hasSeenWelcome = false});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Love Plus',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFFF6B6B),
          secondary: const Color(0xFF4ECDC4),
          brightness: Brightness.light,
        ),
        textTheme: GoogleFonts.poppinsTextTheme(),
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: CupertinoPageTransitionsBuilder(),
            TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
            TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
          },
        ),
        useMaterial3: true,
      ),
      builder: DevicePreview.appBuilder,
      locale: DevicePreview.locale(context),
      home: const AnimatedSplashScreen(),
    );
  }
}

class RootScreen extends StatelessWidget {
  const RootScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, authSnapshot) {
        if (authSnapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(body: RomanticLoadingOverlay(customMessage: "Warming up..."));
        }
        
        if (!authSnapshot.hasData) {
          return const AuthScreen();
        }
        
        return _DataInitHandler(uid: authSnapshot.data!.uid);
      }
    );
  }
}

class _DataInitHandler extends StatefulWidget {
  final String uid;
  const _DataInitHandler({required this.uid});

  @override
  State<_DataInitHandler> createState() => _DataInitHandlerState();
}

class _DataInitHandlerState extends State<_DataInitHandler> {
  @override
  void initState() {
    super.initState();
    _initializeApp();
  }

  Future<void> _initializeApp() async {
    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(widget.uid).get();
      if (!doc.exists) {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const OnboardingScreen()),
          );
        }
        return;
      }
      
      final data = doc.data() as Map<String, dynamic>? ?? {};
      if (mounted) {
        final appState = context.read<AppState>();
        appState.syncUserFromFirestore(widget.uid, data);
        appState.listenToUserDoc(widget.uid);
        final isLinked = data['coupleId'] != null;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (context) => isLinked ? const HomeScreen() : const OnboardingScreen()),
        );
      }
    } catch (e) {
      print('Loading Error: $e');
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (context) => const OnboardingScreen()),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: RomanticLoadingOverlay(customMessage: "Loading your love story..."));
  }
}







