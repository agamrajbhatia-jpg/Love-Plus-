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

  /// Monetization > Ad Units: the Android rewarded ad unit. Watching one to
  /// the end skips the Game Zone 5-minute cooldown (never the daily limit).
  static const String unityAndroidRewardedId = 'BP_Rewarded_Android';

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

  /// Extra space the banner takes above the bottom nav bar while it is
  /// showing (50 dp banner + 8 dp margin). Use [BannerAwareBottom] rather
  /// than reading this directly.
  static const double bannerReservedHeight = 58.0;

  /// True while a rewarded ad is loaded and ready to show.
  static final ValueNotifier<bool> isRewardedReady = ValueNotifier<bool>(false);
  static bool _rewardedLoading = false;

  /// Loads a rewarded ad in the background (no-op for Premium users).
  static void loadRewarded() {
    if (!adsEnabled || isUserPremium || !isSdkReady.value) return;
    if (isRewardedReady.value || _rewardedLoading) return;
    _rewardedLoading = true;
    UnityAds.load(
      placementId: unityAndroidRewardedId,
      onComplete: (placementId) {
        _rewardedLoading = false;
        isRewardedReady.value = true;
        debugPrint('Unity Ads: rewarded loaded ($placementId)');
      },
      onFailed: (placementId, error, message) {
        _rewardedLoading = false;
        isRewardedReady.value = false;
        debugPrint('Unity Ads: rewarded failed to load: $error $message');
        // Try again later (e.g. no fill or offline).
        Future.delayed(const Duration(seconds: 30), loadRewarded);
      },
    );
  }

  /// Shows the rewarded ad. Completes true only if the user watched it to the
  /// end; false if they skipped it or it failed to show.
  static Future<bool> showRewarded() async {
    if (!adsEnabled || isUserPremium || !isRewardedReady.value) return false;
    final completer = Completer<bool>();
    void finish(bool rewarded) {
      if (completer.isCompleted) return;
      isRewardedReady.value = false;
      completer.complete(rewarded);
      loadRewarded();
    }

    try {
      await UnityAds.showVideoAd(
        placementId: unityAndroidRewardedId,
        onComplete: (placementId) {
          debugPrint('Unity Ads: rewarded completed ($placementId)');
          finish(true);
        },
        onSkipped: (placementId) {
          debugPrint('Unity Ads: rewarded skipped ($placementId)');
          finish(false);
        },
        onFailed: (placementId, error, message) {
          debugPrint('Unity Ads: rewarded failed to show: $error $message');
          finish(false);
        },
      );
    } catch (e) {
      debugPrint('Unity Ads: rewarded show error: $e');
      finish(false);
    }
    return completer.future;
  }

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
          loadRewarded();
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

/// Keeps bottom-anchored content (floating buttons, list ends) clear of the
/// banner ad that sits above the bottom nav bar on the Home tabs.
///
/// [builder] gets the extra bottom space to add: [AdService.bannerReservedHeight]
/// while the banner is showing, 0 when it isn't (Premium, no fill, iOS).
class BannerAwareBottom extends StatelessWidget {
  final Widget Function(BuildContext context, double bannerInset, Widget? child) builder;
  final Widget? child;

  const BannerAwareBottom({super.key, required this.builder, this.child});

  /// Animated bottom padding of [bottom] plus the banner inset around [child].
  static Widget padding({Key? key, required double bottom, required Widget child}) {
    return BannerAwareBottom(
      key: key,
      child: child,
      builder: (context, inset, child) => AnimatedPadding(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: bottom + inset),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AdService.isBannerVisible,
      child: child,
      builder: (context, visible, child) =>
          builder(context, visible ? AdService.bannerReservedHeight : 0.0, child),
    );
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

  /// How many banner widgets currently hold their 58 dp slot on screen.
  static int _slotsInUse = 0;
  bool _holdsSlot = false;

  /// isBannerVisible follows whether the banner's space is actually on screen
  /// (UnityBannerAd reserves its 50 dp as soon as it's mounted, loaded or
  /// not), so content moves above it the moment it appears and back down when
  /// it goes (Premium, no fill, nav bar collapsed). The notifier is updated
  /// after the frame, never while the tree is building or unmounting.
  void _setHoldsSlot(bool holds) {
    if (holds == _holdsSlot) return;
    _holdsSlot = holds;
    _slotsInUse += holds ? 1 : -1;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => AdService.isBannerVisible.value = _slotsInUse > 0,
    );
  }

  Future<void> _checkPremium() async {
    if (!AdService.adsEnabled) return;
    final premium = AdService.isUserPremium || await PremiumGateService.isPremium();
    if (mounted && premium != _isPremium) setState(() => _isPremium = premium);
  }

  @override
  void dispose() {
    _setHoldsSlot(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!AdService.adsEnabled ||
        AdService.bannerAdUnitId.isEmpty ||
        _isPremium ||
        AdService.isUserPremium ||
        _failed) {
      _setHoldsSlot(false);
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<bool>(
      valueListenable: AdService.isSdkReady,
      builder: (context, ready, _) {
        _setHoldsSlot(ready);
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
            },
            onFailed: (placementId, error, message) {
              debugPrint('Unity Ads: banner failed: $error $message');
              // Rebuild returns SizedBox.shrink and releases the slot.
              if (mounted) setState(() => _failed = true);
            },
          ),
        );
      },
    );
  }
}
