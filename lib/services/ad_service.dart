import 'dart:io';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart'
    show ConsentForm, ConsentInformation, ConsentRequestParameters, FormError;
import 'package:unity_ads_plugin/unity_ads_plugin.dart';
import 'premium_gate_service.dart';

/// Ads for Love Plus.
///
/// Banners are served by Unity Ads, because the AdMob account was never
/// approved. The google_mobile_ads package stays only for Google's consent
/// form (UMP), which EEA/UK users see before any ad loads; Unity Ads reads the
/// consent it saves (IAB TCF). Premium subscribers never see ads.
class AdService {
  // ---------------------------------------------------------------------------
  // IDs from the Unity dashboard (cloud.unity.com > Monetization). Until the
  // Game ID is filled in, ads stay switched off and the app runs without ads.
  // ---------------------------------------------------------------------------

  /// Monetization > Apps > Love Plus > Android "Game ID" (digits only).
  static const String unityAndroidGameId = '800542984';

  /// Monetization > Ad Units: the Android banner ad unit ("BP_Banner_Android"
  /// unless you renamed it).
  static const String unityAndroidBannerId = 'BP_Banner_Android';

  /// Check if the current user is premium (and therefore should see no ads)
  static bool isUserPremium = false;

  /// Ads run on Android only. They stay off on iOS until the iOS app has its
  /// own ad setup, App Tracking Transparency prompt and updated privacy labels.
  static bool get adsEnabled =>
      !kIsWeb && Platform.isAndroid && unityAndroidGameId.isNotEmpty;

  /// True once Unity Ads has finished initializing (banners wait for it).
  static final ValueNotifier<bool> isSdkReady = ValueNotifier<bool>(false);

  /// Global notifier tracking whether a banner ad is actively loaded and visible
  static final ValueNotifier<bool> isBannerVisible = ValueNotifier<bool>(false);

  /// Synchronize premium status from local persistent storage (SharedPreferences)
  static Future<bool> syncPremiumStatus() async {
    try {
      isUserPremium = await PremiumGateService.isPremium();
    } catch (e) {
      debugPrint('AdService.syncPremiumStatus error: $e');
    }
    return isUserPremium;
  }

  static String get bannerAdUnitId {
    if (kIsWeb) return '';
    if (Platform.isAndroid) return unityAndroidBannerId;
    return '';
  }

  /// Shows Google's consent form where the law requires it (EEA/UK), then
  /// starts Unity Ads. Never blocks startup for more than ~3 seconds.
  static Future<void> initializeWithConsent() async {
    if (!adsEnabled) return;

    // Pre-cache premium status from storage so ads are suppressed from launch
    await syncPremiumStatus();

    if (!kDebugMode) {
      await _requestConsent();
    }
    await _initUnityAds();
  }

  /// Google User Messaging Platform (UMP) consent. Failures (no form set up,
  /// offline) never stop ads from initializing.
  static Future<void> _requestConsent() async {
    final completer = Completer<void>();
    void done() {
      if (!completer.isCompleted) completer.complete();
    }

    try {
      ConsentInformation.instance.requestConsentInfoUpdate(
        ConsentRequestParameters(),
        () {
          ConsentForm.loadAndShowConsentFormIfRequired((FormError? formError) {
            if (formError != null) {
              debugPrint('Ads: UMP consent form error: ${formError.message}');
            }
            done();
          });
        },
        (FormError error) {
          debugPrint('Ads: UMP consent info update error: ${error.message}');
          done();
        },
      );
    } catch (e) {
      debugPrint('Ads: consent error: $e');
      done();
    }

    // Do not block startup more than 3 seconds if UMP is offline/unresponsive.
    // (If the form is on screen, it stays up; ads just start behind it.)
    await completer.future.timeout(const Duration(seconds: 3), onTimeout: () {
      debugPrint('Ads: UMP timed out; starting Unity Ads anyway');
    });
  }

  static Future<void> _initUnityAds() async {
    if (isSdkReady.value) return;
    try {
      await UnityAds.init(
        gameId: unityAndroidGameId,
        // Debug builds get Unity test ads, so it's safe to tap them.
        testMode: kDebugMode,
        onComplete: () {
          isSdkReady.value = true;
          debugPrint(
            'Unity Ads: initialized (Debug: $kDebugMode, '
            'Banner: $bannerAdUnitId, isPremium: $isUserPremium)',
          );
        },
        onFailed: (error, message) =>
            debugPrint('Unity Ads: initialization failed: $error $message'),
      );
    } catch (e) {
      debugPrint('Unity Ads: initialization error: $e');
    }
  }

  /// Check whether an ad should be displayed, considering premium subscription
  static Future<bool> shouldShowAd() async {
    if (!adsEnabled) return false;
    await syncPremiumStatus();
    return !isUserPremium;
  }
}

/// Reusable banner ad widget that automatically hides itself for Premium users
class LovePlusBannerAdWidget extends StatefulWidget {
  const LovePlusBannerAdWidget({super.key});

  @override
  State<LovePlusBannerAdWidget> createState() => _LovePlusBannerAdWidgetState();
}

class _LovePlusBannerAdWidgetState extends State<LovePlusBannerAdWidget> {
  bool _isPremium = AdService.isUserPremium;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _checkPremium();
  }

  Future<void> _checkPremium() async {
    if (!AdService.adsEnabled) return;
    final premium = AdService.isUserPremium || await PremiumGateService.isPremium();
    if (premium) AdService.isBannerVisible.value = false;
    if (mounted && premium != _isPremium) setState(() => _isPremium = premium);
  }

  @override
  void dispose() {
    AdService.isBannerVisible.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AdService.adsEnabled ||
        AdService.bannerAdUnitId.isEmpty ||
        _isPremium ||
        AdService.isUserPremium ||
        _failed) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<bool>(
      valueListenable: AdService.isSdkReady,
      builder: (context, ready, _) {
        if (!ready) return const SizedBox.shrink();
        return Container(
          alignment: Alignment.center,
          margin: const EdgeInsets.only(bottom: 8.0),
          // Standard 320x50 banner, same size as the old AdMob banner.
          child: UnityBannerAd(
            placementId: AdService.bannerAdUnitId,
            size: BannerSize.standard,
            onLoad: (placementId) {
              debugPrint('Unity Ads: banner loaded ($placementId)');
              AdService.isBannerVisible.value = true;
            },
            onFailed: (placementId, error, message) {
              debugPrint('Unity Ads: banner failed: $error $message');
              AdService.isBannerVisible.value = false;
              if (mounted) setState(() => _failed = true);
            },
          ),
        );
      },
    );
  }
}
