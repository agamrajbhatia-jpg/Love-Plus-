import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import '../config/features.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart' as iap_android;
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/ad_service.dart';
import '../config/legal_links.dart';

/// Extension to extract offerToken from SubscriptionOfferDetailsWrapper
extension SubscriptionOfferDetailsWrapperOfferExtension on SubscriptionOfferDetailsWrapper {
  String get offerToken => offerIdToken;
}

/// Custom GooglePlayPurchaseParam accepting offerToken for explicit subscription purchases
class GooglePlayPurchaseParam extends iap_android.GooglePlayPurchaseParam {
  GooglePlayPurchaseParam({
    required super.productDetails,
    this.offerToken,
    super.applicationUserName,
    super.changeSubscriptionParam,
  });

  final String? offerToken;
}

/// Dedicated, full-screen Love Plus Premium paywall with signature
/// light-pink glassmorphic aesthetic over a deep obsidian/plum canvas.
class LovePlusPremiumScreen extends StatefulWidget {
  const LovePlusPremiumScreen({super.key});

  @override
  State<LovePlusPremiumScreen> createState() => _LovePlusPremiumScreenState();
}

class _LovePlusPremiumScreenState extends State<LovePlusPremiumScreen> {
  final InAppPurchase _inAppPurchase = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  Timer? _purchaseTimeoutTimer;

  int _selectedPlanIndex = 1; // 0 = Monthly, 1 = Annual (Best Value)
  bool _isPurchasing = false;
  String _monthlyPrice = '£3.99 / month';
  String _annualPrice = '£29.99 / year';
  ProductDetails? _monthlyProduct;
  ProductDetails? _annualProduct;
  String? _lastDiagCode;

  String get _storeName => Platform.isIOS ? 'The App Store' : 'Google Play';

  @override
  void initState() {
    super.initState();
    _initBillingStream();
    _fetchProducts();
  }

  void _initBillingStream() {
    try {
      _purchaseSubscription = InAppPurchase.instance.purchaseStream.listen(
        _listenToPurchaseUpdated,
        onError: (error) {
          debugPrint("Purchase stream error in screen: $error");
          _purchaseTimeoutTimer?.cancel();
          if (mounted) {
            setState(() => _isPurchasing = false);
            _showBillingSnackBar("Billing service error (err=$error).");
          }
        },
      );
    } catch (e) {
      debugPrint("IAP Stream setup failed in screen: $e");
    }
  }

  Future<void> _fetchProducts() async {
    try {
      final isAvailable = await _inAppPurchase.isAvailable().timeout(
        const Duration(seconds: 4),
        onTimeout: () => false,
      );
      if (!isAvailable) {
        _lastDiagCode = 'avail=false';
        debugPrint("In-app purchase not available on this device");
        return;
      }

      const Set<String> productIds = {
        'loveplus_premium_monthly',
        'loveplus_premium_annual',
      };

      final response = await _inAppPurchase.queryProductDetails(productIds).timeout(
        const Duration(seconds: 5),
        onTimeout: () => ProductDetailsResponse(
          productDetails: [],
          notFoundIDs: productIds.toList(),
          error: null,
        ),
      );
      if (response.error != null) {
        _lastDiagCode = 'err=${response.error?.code}: ${response.error?.message}';
        debugPrint("Error querying product details: $_lastDiagCode");
      }
      if (response.notFoundIDs.isNotEmpty) {
        _lastDiagCode = 'notFound=${response.notFoundIDs.join(',')}';
        debugPrint("Products not found: $_lastDiagCode");
      }

      if (response.productDetails.isNotEmpty && mounted) {
        setState(() {
          _lastDiagCode = null;
          for (final p in response.productDetails) {
            if (p.id == 'loveplus_premium_monthly') {
              _monthlyProduct = p;
              _monthlyPrice = '${p.price} / month';
            } else if (p.id == 'loveplus_premium_annual') {
              _annualProduct = p;
              _annualPrice = '${p.price} / year';
            }
          }
        });
      }
    } catch (e) {
      _lastDiagCode = 'err=$e';
      debugPrint("Error fetching IAP products: $e");
    }
  }

  Future<void> _listenToPurchaseUpdated(List<PurchaseDetails> purchaseDetailsList) async {
    for (final purchase in purchaseDetailsList) {
      debugPrint("Screen: purchase updated status: ${purchase.status}, pendingComplete: ${purchase.pendingCompletePurchase}");

      // Cancel the 6-second timeout timer immediately on any stream event
      _purchaseTimeoutTimer?.cancel();

      if (mounted) {
        setState(() => _isPurchasing = false);
      }

      if (purchase.status == PurchaseStatus.error) {
        debugPrint("Purchase error: ${purchase.error}");
        _showBillingSnackBar(
          purchase.error?.message ?? 'Subscription checkout could not be completed. Please try again.',
        );
      } else if (purchase.status == PurchaseStatus.canceled) {
        debugPrint("Purchase canceled by user");
        _showBillingSnackBar('Payment canceled.', isError: false);
      } else if (purchase.status == PurchaseStatus.purchased ||
          purchase.status == PurchaseStatus.restored) {
        // Unlock premium immediately in persistent storage and AdService
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('is_premium_user', true);
        AdService.isUserPremium = true;

        final user = FirebaseAuth.instance.currentUser;
        if (user != null) {
          try {
            await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
              'isPremium': true,
              'hasPurchasedIap': true,
            }, SetOptions(merge: true));
          } catch (e) {
            debugPrint("Screen: Firestore sync error: $e");
          }
        }

        if (mounted) {
          Navigator.pop(context, true);
          _showBillingSnackBar('✨ Welcome to Love Plus Premium! All perks unlocked.', isError: false);
        }
      }

      // Always complete purchase if pendingCompletePurchase is true
      if (purchase.pendingCompletePurchase) {
        try {
          await _inAppPurchase.completePurchase(purchase);
          debugPrint("Screen: completePurchase completed for ${purchase.productID}");
        } catch (e) {
          debugPrint("Screen: completePurchase error: $e");
        }
      }
    }
  }

  Future<void> _handleBuy() async {
    if (_isPurchasing) return;

    // Start failsafe timer immediately upon tapping. On iOS the App Store sheet
    // stays open while the user confirms with Face ID or a password, so allow
    // much longer there before giving up.
    _purchaseTimeoutTimer?.cancel();
    _purchaseTimeoutTimer = Timer(Duration(seconds: Platform.isIOS ? 120 : 6), () {
      if (mounted && _isPurchasing) {
        setState(() => _isPurchasing = false);
        _showBillingSnackBar(
          "$_storeName didn't respond in time. Please check your connection and try again.",
        );
      }
    });

    setState(() => _isPurchasing = true);

    try {
      final available = await _inAppPurchase.isAvailable().timeout(
        const Duration(seconds: 4),
        onTimeout: () => false,
      );

      if (!available) {
        _purchaseTimeoutTimer?.cancel();
        if (mounted) {
          setState(() => _isPurchasing = false);
          _showBillingSnackBar(
            '$_storeName purchases are currently unavailable on this device.',
          );
        }
        return;
      }

      ProductDetails? targetProduct = _selectedPlanIndex == 0 ? _monthlyProduct : _annualProduct;

      if (targetProduct == null) {
        const Set<String> productIds = {'loveplus_premium_monthly', 'loveplus_premium_annual'};
        final response = await _inAppPurchase.queryProductDetails(productIds).timeout(
          const Duration(seconds: 5),
          onTimeout: () => ProductDetailsResponse(
            productDetails: [],
            notFoundIDs: productIds.toList(),
            error: null,
          ),
        );

        if (response.error != null) {
          _purchaseTimeoutTimer?.cancel();
          if (mounted) {
            setState(() => _isPurchasing = false);
            _showBillingSnackBar(
              'Unable to load subscription details from the store. Please try again.',
            );
          }
          return;
        }

        if (response.productDetails.isEmpty) {
          _purchaseTimeoutTimer?.cancel();
          if (mounted) {
            setState(() => _isPurchasing = false);
            final notFound = response.notFoundIDs.isNotEmpty
                ? response.notFoundIDs.join(',')
                : (_lastDiagCode ?? 'empty');
            _showBillingSnackBar(
              'Subscriptions are temporarily unavailable. Please try again later.',
            );
          }
          return;
        }

        for (final p in response.productDetails) {
          if (p.id == 'loveplus_premium_monthly') {
            _monthlyProduct = p;
            _monthlyPrice = '${p.price} / month';
          } else if (p.id == 'loveplus_premium_annual') {
            _annualProduct = p;
            _annualPrice = '${p.price} / year';
          }
        }

        targetProduct = _selectedPlanIndex == 0 ? _monthlyProduct : _annualProduct;
        targetProduct ??= response.productDetails.firstOrNull;
      }

      if (targetProduct == null) {
        _purchaseTimeoutTimer?.cancel();
        if (mounted) {
          setState(() => _isPurchasing = false);
          _showBillingSnackBar('That plan is not available right now. Please try again later.');
        }
        return;
      }

      // Step 4: Extract offerToken for Google Play Billing 5+ / 6+
      String? offerToken;
      if (Platform.isAndroid && targetProduct is iap_android.GooglePlayProductDetails) {
        offerToken = targetProduct.productDetails.subscriptionOfferDetails?.firstOrNull?.offerToken ?? targetProduct.offerToken;
      }

      final PurchaseParam purchaseParam = (Platform.isAndroid && targetProduct is iap_android.GooglePlayProductDetails)
          ? GooglePlayPurchaseParam(productDetails: targetProduct, offerToken: offerToken)
          : PurchaseParam(productDetails: targetProduct);

      final bool started = await _inAppPurchase.buyNonConsumable(purchaseParam: purchaseParam);

      if (!started) {
        _purchaseTimeoutTimer?.cancel();
        if (mounted) {
          setState(() => _isPurchasing = false);
          _showBillingSnackBar('$_storeName could not start the checkout. Please try again.');
        }
        return;
      }
    } catch (e) {
      _purchaseTimeoutTimer?.cancel();
      debugPrint("Error starting purchase: $e");
      if (mounted) {
        setState(() => _isPurchasing = false);
        _showBillingSnackBar('Something went wrong while opening checkout. Please try again.');
      }
    }
  }

  void _showBillingSnackBar(String message, {bool isError = true}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E1035),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 18, right: 18, bottom: 20),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: isError ? const Color(0x80FF2A6D) : const Color(0x80FFB6D9),
            width: 1.2,
          ),
        ),
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
              color: isError ? const Color(0xFFFF2A6D) : const Color(0xFFFFB3C6),
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.poppins(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Future<void> _handleRestore() async {
    setState(() => _isPurchasing = true);
    try {
      final isAvailable = await _inAppPurchase.isAvailable();
      if (!isAvailable) {
        if (mounted) {
          _showBillingSnackBar('$_storeName purchases are currently unavailable on this device.');
        }
        return;
      }
      await _inAppPurchase.restorePurchases();
      if (mounted) {
        _showBillingSnackBar('Purchases restored successfully! ✨', isError: false);
      }
    } catch (e) {
      if (mounted) {
        _showBillingSnackBar("We couldn't restore your purchases. Please try again.");
      }
    } finally {
      if (mounted) {
        setState(() => _isPurchasing = false);
      }
    }
  }

  Future<void> _launchUrl(String url) async {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  void dispose() {
    _purchaseTimeoutTimer?.cancel();
    _purchaseSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0C0714),
      body: Stack(
        children: [
          // Ambient soft delicate rose-pink & light-pink radial glow effects
          Positioned(
            top: 10,
            left: -40,
            child: Container(
              width: 320,
              height: 320,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFFFF85B3).withOpacity(0.18),
                    const Color(0xFFFFB6D9).withOpacity(0.06),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 240,
            right: -60,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFFFF85B3).withOpacity(0.14),
                    const Color(0xFFC026D3).withOpacity(0.09),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 40,
            left: -40,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFFFFB6D9).withOpacity(0.12),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),

          // Main scrollable content
          SafeArea(
            child: Column(
              children: [
                // Top App Bar with clean back button and Restore link
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withOpacity(0.08),
                          border: Border.all(
                            color: const Color(0x33FFB6D9),
                            width: 1,
                          ),
                        ),
                        child: IconButton(
                          icon: const Icon(
                            Icons.arrow_back_ios_new_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          onPressed: () => Navigator.pop(context),
                          splashRadius: 22,
                        ),
                      ),
                      TextButton(
                        onPressed: _isPurchasing ? null : _handleRestore,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                            side: const BorderSide(color: Color(0x33FFB6D9), width: 1),
                          ),
                          backgroundColor: Colors.white.withOpacity(0.05),
                        ),
                        child: Text(
                          'Restore',
                          style: GoogleFonts.poppins(
                            color: const Color(0xFFFFD1DC),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),

                // Scrollable Body
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Hero Header with frosted rose glass card
                        ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: BackdropFilter(
                            filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 20),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    const Color(0xFF221133).withOpacity(0.76),
                                    const Color(0xFF140A1E).withOpacity(0.70),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: const Color(0x4DFFB6D9), // 1px luminous light-pink border
                                  width: 1.0,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFFF85B3).withOpacity(0.18),
                                    blurRadius: 24,
                                    offset: const Offset(0, 6),
                                  ),
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.35),
                                    blurRadius: 16,
                                    offset: const Offset(0, 4),
                                  ),
                                ],
                              ),
                              child: Column(
                                children: [
                                  // App Logo inside luminous frosted glass badge
                                  Container(
                                    width: 74,
                                    height: 74,
                                    padding: const EdgeInsets.all(13),
                                    decoration: BoxDecoration(
                                      color: const Color(0x2BFFB6D9),
                                      borderRadius: BorderRadius.circular(22),
                                      border: Border.all(
                                        color: const Color(0x66FFB6D9),
                                        width: 1.2,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFFFF85B3).withOpacity(0.35),
                                          blurRadius: 20,
                                          spreadRadius: 1,
                                        ),
                                      ],
                                    ),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(13),
                                      child: Image.asset(
                                        'assets/logo.png',
                                        fit: BoxFit.contain,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'Love Plus Premium',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.poppins(
                                      fontSize: 23,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                      letterSpacing: -0.3,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    Features.aiPhotoEditor
                                        ? 'Supercharge your connection with infinite AI creations, zero waiting time & fewer ads'
                                        : 'Supercharge your connection with zero waiting time & fewer ads',
                                    textAlign: TextAlign.center,
                                    style: GoogleFonts.poppins(
                                      fontSize: 12.5,
                                      color: Colors.white70,
                                      height: 1.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 20),

                        // Section Label
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'PREMIUM PERKS',
                            style: GoogleFonts.poppins(
                              color: const Color(0xFFFFD1DC).withOpacity(0.75),
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),

                        // 3 Core Perks inside frosted glass feature tiles
                        if (Features.aiPhotoEditor) ...[
                        _buildGlassFeatureTile(
                          icon: Icons.auto_awesome_rounded,
                          iconGradient: const [Color(0xFFFF2A6D), Color(0xFFFF7597)],
                          title: 'Unlimited AI Generations',
                          subtitle: 'Create infinite photo memos & memories from the Love Memo shop without limits.',
                        ),
                        const SizedBox(height: 10),
                        ],
                        _buildGlassFeatureTile(
                          icon: Icons.sports_esports_rounded,
                          iconGradient: const [Color(0xFFC026D3), Color(0xFFE056FD)],
                          title: 'Zero Waiting Time on Games',
                          subtitle: 'Skip all cooldowns & play couple cards and quizzes instantly.',
                        ),
                        const SizedBox(height: 10),
                        _buildGlassFeatureTile(
                          icon: Icons.block_rounded,
                          iconGradient: const [Color(0xFFFF7597), Color(0xFFFFB3C6)],
                          title: 'Fewer Ads',
                          subtitle: 'Enjoy a cleaner, distraction-free experience with significantly reduced ads across the app.',
                        ),

                        const SizedBox(height: 22),

                        // Section Label
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'CHOOSE YOUR PLAN',
                            style: GoogleFonts.poppins(
                              color: const Color(0xFFFFD1DC).withOpacity(0.75),
                              fontSize: 11.5,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),

                        // Plan Selector (Monthly vs Annual)
                        Row(
                          children: [
                            Expanded(
                              child: _buildGlassPlanCard(
                                index: 0,
                                title: 'Monthly',
                                price: _monthlyPrice,
                                subtext: 'Billed monthly',
                                badge: null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildGlassPlanCard(
                                index: 1,
                                title: 'Annual',
                                price: _annualPrice,
                                subtext: 'Billed yearly',
                                badge: 'BEST VALUE',
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 24),

                        // Glowing CTA Button with luminous light-pink shimmer
                        GestureDetector(
                          onTap: _isPurchasing ? null : _handleBuy,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFFF2A6D), Color(0xFFC026D3)],
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                              ),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: const Color(0x66FFB6D9),
                                width: 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFFF2A6D).withOpacity(0.45),
                                  blurRadius: 22,
                                  offset: const Offset(0, 5),
                                ),
                                BoxShadow(
                                  color: const Color(0xFFFF85B3).withOpacity(0.25),
                                  blurRadius: 14,
                                  offset: const Offset(0, -1),
                                ),
                              ],
                            ),
                            child: Center(
                              child: _isPurchasing
                                  ? const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        color: Colors.white,
                                        strokeWidth: 2.4,
                                      ),
                                    )
                                  : Text(
                                      'Continue with ${_selectedPlanIndex == 1 ? "Annual" : "Monthly"}',
                                      style: GoogleFonts.poppins(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                            ),
                          ),
                        ),

                        const SizedBox(height: 16),

                        // Auto-renewing subscription disclosure (App Store Guideline 3.1.2)
                        Text(
                          Platform.isIOS
                              ? 'Payment is charged to your Apple ID account at confirmation of purchase. The subscription renews automatically at the price shown unless it is cancelled at least 24 hours before the end of the current period. You can manage or cancel it in your App Store account settings.'
                              : 'The subscription renews automatically at the price shown unless cancelled at least 24 hours before the end of the current period. You can manage or cancel it in your Google Play account settings.',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.poppins(color: Colors.white38, fontSize: 10, height: 1.4),
                        ),

                        const SizedBox(height: 10),

                        // Legal & Restore Links
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 4,
                          runSpacing: 2,
                          children: [
                            TextButton(
                              onPressed: _isPurchasing ? null : _handleRestore,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Restore Purchases',
                                style: GoogleFonts.poppins(color: Colors.white60, fontSize: 11),
                              ),
                            ),
                            const Text('•', style: TextStyle(color: Colors.white30, fontSize: 11)),
                            TextButton(
                              onPressed: () => _launchUrl(kTermsOfUseUrl),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Terms of Use (EULA)',
                                style: GoogleFonts.poppins(color: Colors.white60, fontSize: 11),
                              ),
                            ),
                            const Text('•', style: TextStyle(color: Colors.white30, fontSize: 11)),
                            TextButton(
                              onPressed: () => _launchUrl(kPrivacyPolicyUrl),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: Text(
                                'Privacy Policy',
                                style: GoogleFonts.poppins(color: Colors.white60, fontSize: 11),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlassFeatureTile({
    required IconData icon,
    required List<Color> iconGradient,
    required String title,
    required String subtitle,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF1D102A).withOpacity(0.68),
                const Color(0xFF13091C).withOpacity(0.62),
              ],
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: const Color(0x33FFB6D9),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.20),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: iconGradient,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(13),
                  boxShadow: [
                    BoxShadow(
                      color: iconGradient.first.withOpacity(0.35),
                      blurRadius: 12,
                    ),
                  ],
                ),
                child: Center(
                  child: Icon(icon, color: Colors.white, size: 21),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14.5,
                        letterSpacing: -0.1,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: GoogleFonts.poppins(
                        color: Colors.white70,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGlassPlanCard({
    required int index,
    required String title,
    required String price,
    required String subtext,
    String? badge,
  }) {
    final bool isSelected = _selectedPlanIndex == index;

    return GestureDetector(
      onTap: () => setState(() => _selectedPlanIndex = index),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 220),
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isSelected
                    ? [
                        const Color(0xFF28143A).withOpacity(0.88),
                        const Color(0xFF1A0A28).withOpacity(0.82),
                      ]
                    : [
                        const Color(0xFF160B20).withOpacity(0.60),
                        const Color(0xFF0F0616).withOpacity(0.55),
                      ],
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: isSelected ? const Color(0xFFFFB6D9) : const Color(0x26FFFFFF),
                width: isSelected ? 1.4 : 1.0,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: const Color(0xFFFF85B3).withOpacity(0.30),
                        blurRadius: 18,
                        offset: const Offset(0, 4),
                      ),
                      BoxShadow(
                        color: const Color(0xFFC026D3).withOpacity(0.18),
                        blurRadius: 14,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.20),
                        blurRadius: 10,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (badge != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8.5, vertical: 4),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF2A6D), Color(0xFFC026D3)],
                      ),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFFF2A6D).withOpacity(0.40),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Text(
                      badge,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ] else ...[
                  const SizedBox(height: 25),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15.5,
                      ),
                    ),
                    Icon(
                      isSelected ? Icons.check_circle_rounded : Icons.radio_button_off_rounded,
                      color: isSelected ? const Color(0xFFFFB6D9) : Colors.white38,
                      size: 20,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  price,
                  style: GoogleFonts.poppins(
                    color: isSelected ? const Color(0xFFFFB6D9) : Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtext,
                  style: GoogleFonts.poppins(
                    color: Colors.white60,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
