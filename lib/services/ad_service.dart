import 'dart:io';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'premium_gate_service.dart';

/// Service managing AdMob configuration, safe Test vs. Release ad unit IDs,
/// Google User Messaging Platform (UMP) consent prior to MobileAds initialization,
/// and complete suppression of passive ads for Premium subscribers.
class AdService {
  /// Check if the current user is premium (and therefore should see fewer/no ads)
  static bool isUserPremium = false;
  static bool _isMobileAdsInitialized = false;

  /// Ads are off on iOS until the iOS app is approved in AdMob with its own
  /// ad unit IDs: App Review rejects builds that serve Google test ads, and
  /// personalised ads there would also need an App Tracking Transparency prompt.
  static bool get adsEnabled => !kIsWeb && !Platform.isIOS;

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

  /// Banner Ad Unit ID
  /// Strictly returns official Google test ad unit ID in debug (kDebugMode)
  /// and live AdMob keys in release/profile (!kDebugMode).
  static String get bannerAdUnitId {
    if (kIsWeb) return '';
    if (kDebugMode) {
      // Official Google Android Test Banner Ad Unit ID
      return 'ca-app-pub-3940256099942544/6300978111';
    }
    if (Platform.isAndroid) {
      return 'ca-app-pub-6648975790026244/4758613362';
    } else if (Platform.isIOS) {
      return 'ca-app-pub-3940256099942544/2934735716';
    }
    return '';
  }

  /// Rewarded Ad Unit ID
  /// Strictly returns official Google test ad unit ID in debug (kDebugMode)
  /// and live AdMob keys in release/profile (!kDebugMode).
  static String get rewardedAdUnitId {
    if (kIsWeb) return '';
    if (kDebugMode) {
      // Official Google Android Test Rewarded Ad Unit ID
      return 'ca-app-pub-3940256099942544/5224354917';
    }
    if (Platform.isAndroid) {
      return 'ca-app-pub-6648975790026244/7005055648';
    } else if (Platform.isIOS) {
      return 'ca-app-pub-3940256099942544/1712485313';
    }
    return '';
  }

  /// Initialize MobileAds SDK cleanly
  static Future<void> _initMobileAds() async {
    if (_isMobileAdsInitialized) return;
    try {
      await MobileAds.instance.initialize();
      _isMobileAdsInitialized = true;
      debugPrint(
        'AdMob: MobileAds initialized successfully (Debug: $kDebugMode, '
        'Banner: $bannerAdUnitId, Rewarded: $rewardedAdUnitId, isPremium: $isUserPremium)',
      );
    } catch (e) {
      debugPrint('AdMob: MobileAds initialization error: $e');
    }
  }

  /// Request Google User Messaging Platform (UMP) consent information update
  /// and ensure MobileAds.instance.initialize() runs cleanly without letting UMP
  /// block or skip MobileAds if UMP fails, is unconfigured, or offline.
  static Future<void> initializeWithConsent() async {
    if (!adsEnabled) return;

    // Pre-cache premium status from storage so ads are suppressed from launch
    await syncPremiumStatus();

    if (kDebugMode) {
      // In debug mode, initialize MobileAds immediately with test unit IDs
      await _initMobileAds();
      return;
    }

    final completer = Completer<void>();
    try {
      final ConsentRequestParameters params = ConsentRequestParameters();
      ConsentInformation.instance.requestConsentInfoUpdate(
        params,
        () {
          ConsentForm.loadAndShowConsentFormIfRequired((FormError? formError) async {
            if (formError != null) {
              debugPrint('AdMob: UMP Consent form error: ${formError.message}');
            }
            await _initMobileAds();
            if (!completer.isCompleted) completer.complete();
          });
        },
        (FormError error) async {
          debugPrint('AdMob: UMP Consent info update error: ${error.message}');
          await _initMobileAds();
          if (!completer.isCompleted) completer.complete();
        },
      );
    } catch (e) {
      debugPrint('AdMob: consent initialization caught error: $e');
      await _initMobileAds();
      if (!completer.isCompleted) completer.complete();
    }

    // Safety timeout: do not block startup more than 3 seconds if UMP is offline/unresponsive
    await completer.future.timeout(const Duration(seconds: 3), onTimeout: () async {
      debugPrint('AdMob: UMP timed out; proceeding with MobileAds initialization');
      await _initMobileAds();
    });
  }

  /// Helper to create and configure a BannerAd.
  /// Returns `null` if the user is a Premium subscriber, enforcing "Fewer Ads".
  static BannerAd? createBannerAd({
    required void Function(Ad ad) onAdLoaded,
    required void Function(Ad ad, LoadAdError error) onAdFailedToLoad,
  }) {
    if (!adsEnabled) return null;
    if (isUserPremium) {
      debugPrint('AdService: Suppressed BannerAd because user is Premium ✨');
      return null;
    }
    return BannerAd(
      adUnitId: bannerAdUnitId,
      size: AdSize.banner,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: onAdLoaded,
        onAdFailedToLoad: onAdFailedToLoad,
      ),
    );
  }

  /// Helper to load a RewardedAd.
  /// Suppresses ad request if the user is a Premium subscriber.
  static void loadRewardedAd({
    required void Function(RewardedAd ad) onAdLoaded,
    required void Function(LoadAdError error) onAdFailedToLoad,
  }) {
    if (!adsEnabled) return;
    if (isUserPremium) {
      debugPrint('AdService: Suppressed RewardedAd because user is Premium ✨');
      return;
    }
    RewardedAd.load(
      adUnitId: rewardedAdUnitId,
      request: const AdRequest(),
      rewardedAdLoadCallback: RewardedAdLoadCallback(
        onAdLoaded: onAdLoaded,
        onAdFailedToLoad: onAdFailedToLoad,
      ),
    );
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
  BannerAd? _bannerAd;
  bool _isLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadBanner();
  }

  Future<void> _loadBanner() async {
    if (!AdService.adsEnabled) {
      AdService.isBannerVisible.value = false;
      return;
    }
    if (AdService.isUserPremium || await PremiumGateService.isPremium()) {
      AdService.isBannerVisible.value = false;
      return; // Skip loading banner ad for premium members
    }
    _bannerAd = AdService.createBannerAd(
      onAdLoaded: (ad) {
        final banner = ad as BannerAd;
        debugPrint('AdMob: BannerAd loaded successfully! (adUnit: ${banner.adUnitId}, width: ${banner.size.width}, height: ${banner.size.height})');
        AdService.isBannerVisible.value = true;
        if (mounted) setState(() => _isLoaded = true);
      },
      onAdFailedToLoad: (ad, error) {
        debugPrint('AdMob: BannerAd failed to load! Code: ${error.code}, Message: ${error.message}, Domain: ${error.domain}');
        ad.dispose();
        _bannerAd = null;
        AdService.isBannerVisible.value = false;
        if (mounted) setState(() => _isLoaded = false);
      },
    );
    _bannerAd?.load();
  }

  @override
  void dispose() {
    _bannerAd?.dispose();
    AdService.isBannerVisible.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (AdService.isUserPremium || !_isLoaded || _bannerAd == null) {
      return const SizedBox.shrink();
    }
    return Container(
      alignment: Alignment.center,
      margin: const EdgeInsets.only(bottom: 8.0),
      child: SizedBox(
        width: _bannerAd!.size.width.toDouble(),
        height: _bannerAd!.size.height.toDouble(),
        child: AdWidget(ad: _bannerAd!),
      ),
    );
  }
}
