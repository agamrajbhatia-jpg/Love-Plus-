import 'dart:ui' as ui;
import 'dart:math' as math;
import '../config/features.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:io';
import 'dart:async';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import '../providers/app_state.dart';
import '../main.dart';
import '../widgets/feature_walkthrough_modal.dart';
import '../widgets/whats_new_dialog.dart';
import '../widgets/love_plus_paywall_modal.dart';
import '../services/ad_service.dart';
import '../services/auth_service.dart';
import '../services/premium_gate_service.dart';
import 'report_feedback_screen.dart';
import '../config/legal_links.dart';
import '../utils/firestore_image.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _pushEnabled = true;
  bool _isPremium = false;
  String _userName = '';
  String _userEmail = '';
  String _photoUrl = '';
  bool _isUploadingProfilePic = false;

  // In-App Purchase integration
  final InAppPurchase _inAppPurchase = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _purchaseSubscription;
  String _localizedPrice = '\$3.99';
  bool _isPurchasing = false;

  @override
  void initState() {
    super.initState();
    _loadUserData();
    _initInAppPurchases();
  }

  @override
  void dispose() {
    _purchaseSubscription?.cancel();
    super.dispose();
  }

  ProductDetails? _monthlyProduct;

  void _initInAppPurchases() {
    try {
      final Stream<List<PurchaseDetails>> purchaseUpdated = _inAppPurchase.purchaseStream;
      _purchaseSubscription = purchaseUpdated.listen(
        (purchaseDetailsList) {
          _listenToPurchaseUpdated(purchaseDetailsList);
        },
        onDone: () {
          _purchaseSubscription?.cancel();
        },
        onError: (error) {
          debugPrint("Purchase stream error: $error");
          if (mounted) setState(() => _isPurchasing = false);
        },
      );
      _fetchProductPrice();
    } catch (e) {
      debugPrint("In-app purchase stream init failed: $e");
    }
  }

  Future<void> _fetchProductPrice() async {
    try {
      final bool available = await _inAppPurchase.isAvailable().timeout(
        const Duration(seconds: 6),
        onTimeout: () => false,
      );
      if (!available) {
        debugPrint("In-app billing not currently available on device");
        return;
      }

      const Set<String> kIds = <String>{'loveplus_premium_monthly', 'loveplus_premium_annual'};
      final ProductDetailsResponse response = await _inAppPurchase.queryProductDetails(kIds).timeout(
        const Duration(seconds: 8),
        onTimeout: () => ProductDetailsResponse(
          productDetails: [],
          notFoundIDs: ['loveplus_premium_monthly', 'loveplus_premium_annual'],
          error: null,
        ),
      );
      if (response.productDetails.isNotEmpty) {
        final product = response.productDetails.firstWhere(
          (p) => p.id == 'loveplus_premium_monthly',
          orElse: () => response.productDetails.first,
        );
        _monthlyProduct = product;
        if (mounted) {
          setState(() {
            _localizedPrice = product.price;
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching dynamic price: $e");
    }
  }

  Future<void> _listenToPurchaseUpdated(List<PurchaseDetails> purchaseDetailsList) async {
    for (final purchaseDetails in purchaseDetailsList) {
      if (purchaseDetails.status == PurchaseStatus.pending) {
        if (mounted) setState(() => _isPurchasing = true);
        // Safety timeout in case pending state hangs indefinitely
        Timer(const Duration(seconds: 25), () {
          if (mounted && _isPurchasing) {
            setState(() => _isPurchasing = false);
          }
        });
      } else {
        if (purchaseDetails.status == PurchaseStatus.error) {
          debugPrint("Purchase error: ${purchaseDetails.error}");
          if (mounted) {
            setState(() => _isPurchasing = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Purchase error: ${purchaseDetails.error?.message ?? "Cancelled"}')),
            );
          }
        } else if (purchaseDetails.status == PurchaseStatus.canceled) {
          if (mounted) setState(() => _isPurchasing = false);
        } else if (purchaseDetails.status == PurchaseStatus.purchased ||
            purchaseDetails.status == PurchaseStatus.restored) {
          final user = FirebaseAuth.instance.currentUser;
          if (user != null) {
            await FirebaseFirestore.instance.collection('users').doc(user.uid).update({
              'isPremium': true,
              'hasPurchasedIap': true,
            });
            final prefs = await SharedPreferences.getInstance();
            await prefs.setBool('is_premium_user', true);
            AdService.isUserPremium = true;
            if (mounted) {
              setState(() {
                _isPremium = true;
                _isPurchasing = false;
              });
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Welcome to Love Plus Premium! ✨')),
              );
            }
          }
        }
        if (purchaseDetails.pendingCompletePurchase) {
          await _inAppPurchase.completePurchase(purchaseDetails);
        }
      }
    }
  }

  // ignore: unused_element
  void _openPaywall() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const LovePlusPremiumScreen()),
    ).then((_) {
      _loadUserData();
    });
  }

  /// Premium is intentionally locked ("Coming Soon"). No billing flow is started.
  void _showPremiumComingSoon() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withOpacity(0.55),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 24),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        const Color(0xFF221133).withOpacity(0.88),
                        const Color(0xFF140A1E).withOpacity(0.84),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: const Color(0x59FFB6D9), width: 1),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFF85B3).withOpacity(0.22),
                        blurRadius: 24,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0x2BFFB6D9),
                          border: Border.all(color: const Color(0x66FFB6D9), width: 1.2),
                        ),
                        child: const Icon(Icons.lock_outline_rounded, color: Color(0xFFFFB6D9), size: 26),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Love Plus Premium',
                        style: GoogleFonts.outfit(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Love Plus Premium is coming soon. Enjoy full access for free in the meantime!',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.outfit(
                          color: Colors.white70,
                          fontSize: 13.5,
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFF2A6D), Color(0xFFC026D3)],
                            ),
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: TextButton(
                            onPressed: () => Navigator.of(sheetContext).pop(),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                            child: Text(
                              'Sounds good 💕',
                              style: GoogleFonts.outfit(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 14,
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
        );
      },
    );
  }

  void _showEditPartnerNicknameDialog(BuildContext context, AppState appState) {
    final controller = TextEditingController(text: appState.customPartnerNickname ?? appState.partnerName ?? '');
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'EditNickname',
      barrierColor: Colors.black.withOpacity(0.75),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (ctx, anim1, anim2) {
        return Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: const Color(0xF2161026),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: const Color(0xFFFF2A6D).withOpacity(0.4), width: 1.2),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFF2A6D).withOpacity(0.2),
                        blurRadius: 20,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: LinearGradient(
                                  colors: [Color(0xFFFF2A6D), Color(0xFF9B51E0)],
                                ),
                              ),
                              child: const Icon(Icons.edit_note_rounded, color: Colors.white, size: 22),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Edit Partner Name',
                                style: GoogleFonts.outfit(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Choose a custom nickname for your partner. This will display across your radar, chat, and headers.',
                          style: GoogleFonts.outfit(color: Colors.white70, fontSize: 13, height: 1.4),
                        ),
                        const SizedBox(height: 18),
                        Container(
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: Colors.white24),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: TextField(
                            controller: controller,
                            style: GoogleFonts.outfit(color: Colors.white, fontSize: 15),
                            cursorColor: const Color(0xFFFF2A6D),
                            autofocus: true,
                            decoration: InputDecoration(
                              hintText: "Enter partner's nickname...",
                              hintStyle: GoogleFonts.outfit(color: Colors.white38),
                              border: InputBorder.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        Row(
                          children: [
                            Expanded(
                              child: GestureDetector(
                                onTap: () => Navigator.pop(ctx),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.08),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  child: Text(
                                    'Cancel',
                                    style: GoogleFonts.outfit(color: Colors.white70, fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: GestureDetector(
                                onTap: () {
                                  final newNick = controller.text.trim();
                                  appState.updatePartnerNickname(newNick);
                                  Navigator.pop(ctx);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      backgroundColor: const Color(0xFF1E1035),
                                      content: Text('Partner name updated to "$newNick" ❤️'),
                                    ),
                                  );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(vertical: 12),
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [Color(0xFFFF2A6D), Color(0xFF9B51E0)],
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFFFF2A6D).withOpacity(0.35),
                                        blurRadius: 10,
                                      ),
                                    ],
                                  ),
                                  child: Text(
                                    'Save',
                                    style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (ctx, anim1, anim2, child) {
        return FadeTransition(
          opacity: anim1,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(
              CurvedAnimation(parent: anim1, curve: Curves.easeOutCubic),
            ),
            child: child,
          ),
        );
      },
    );
  }

  Future<void> _loadUserData() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user != null) {
      _userEmail = user.email ?? '';
      final doc = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      if (doc.exists) {
        final data = doc.data()!;
        _userName = data['name'] ?? '';
        final bool hasPurchasedIap = data['hasPurchasedIap'] == true;
        // Clean any stale mock demo unlock so Free Tier accurately displays
        if (data['isPremium'] == true && !hasPurchasedIap) {
          await FirebaseFirestore.instance.collection('users').doc(user.uid).update({'isPremium': false});
          _isPremium = false;
        } else {
          _isPremium = hasPurchasedIap;
        }
        AdService.isUserPremium = _isPremium;
        _photoUrl = data['photoUrl'] ?? '';
      }
      if (mounted) setState(() {});
    }
  }

  Future<void> _updateProfilePicture() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(source: ImageSource.gallery);
    if (pickedFile == null) return;

    setState(() {
      _isUploadingProfilePic = true;
    });

    try {
      final user = FirebaseAuth.instance.currentUser;
      if (user != null) {
        final file = File(pickedFile.path);
        final downloadUrl = await encodeAvatarDataUrl(await file.readAsBytes());

        await FirebaseFirestore.instance.collection('users').doc(user.uid).update({
          'photoUrl': downloadUrl,
        });

        setState(() {
          _photoUrl = downloadUrl;
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Failed to upload image.')));
    } finally {
      if (mounted) {
        setState(() {
          _isUploadingProfilePic = false;
        });
      }
    }
  }

  void _unpairPartner() async {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E2A),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '⚠️ Disconnect Partner',
          style: GoogleFonts.outfit(color: const Color(0xFFFF4D6D), fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Are you sure you want to unpair from your partner? You will need to link again to resume.',
          style: GoogleFonts.outfit(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              final appState = context.read<AppState>();
              final coupleId = appState.currentCoupleId;
              final uid = appState.currentUid;
              if (coupleId != null && uid != null) {
                final partnerUid = coupleId.split('_').firstWhere((id) => id != uid, orElse: () => '');

                await FirebaseFirestore.instance.collection('users').doc(uid).update({
                  'isPaired': false,
                  'coupleId': FieldValue.delete(),
                  'partnerUid': FieldValue.delete(),
                });

                if (partnerUid.isNotEmpty) {
                  await FirebaseFirestore.instance.collection('users').doc(partnerUid).update({
                    'isPaired': false,
                    'coupleId': FieldValue.delete(),
                    'partnerUid': FieldValue.delete(),
                  });
                }

                final prefs = await SharedPreferences.getInstance();
                await prefs.remove('coupleId');
                await prefs.remove('isPaired');

                if (mounted) {
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const RootScreen()),
                    (route) => false,
                  );
                }
              }
            },
            child: const Text('Disconnect', style: TextStyle(color: Color(0xFFFF4D6D), fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _signOut() async {
    await AuthService.signOut();
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    if (mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const RootScreen()),
        (route) => false,
      );
    }
  }

  Future<void> _deleteAccount() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final bool isAppleUser =
        user.providerData.any((info) => info.providerId == 'apple.com');
    final bool isGoogleUser =
        user.providerData.any((info) => info.providerId == 'google.com');
    final bool isPasswordOnly =
        !isAppleUser &&
        !isGoogleUser &&
        user.providerData.any((info) => info.providerId == 'password');

    final passwordController = TextEditingController();
    bool isDeleting = false;
    String? dialogError;

    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        barrierColor: Colors.black.withOpacity(0.75),
        builder: (dialogContext) {
          return StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                backgroundColor: const Color(0xFF1A1024),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22),
                  side: BorderSide(
                    color: const Color(0xFFFF3B5C).withOpacity(0.45),
                  ),
                ),
                title: Row(
                  children: [
                    const Icon(
                      Icons.delete_forever_rounded,
                      color: Color(0xFFFF4D6D),
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Delete Account',
                        style: GoogleFonts.outfit(
                          color: const Color(0xFFFF4D6D),
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                    ),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isAppleUser
                          ? 'This will permanently delete your profile, Firestore data, couple link, and Love Plus account, and revoke your Sign in with Apple access token. This cannot be undone.'
                          : 'This will permanently delete your profile, Firestore data, couple link, and Love Plus account. This action cannot be undone.',
                      style: GoogleFonts.outfit(
                        color: Colors.white70,
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                    ),
                    if (isPasswordOnly) ...[
                      const SizedBox(height: 14),
                      TextField(
                        controller: passwordController,
                        obscureText: true,
                        enabled: !isDeleting,
                        style: GoogleFonts.outfit(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                        cursorColor: const Color(0xFFFF4D6D),
                        decoration: InputDecoration(
                          labelText: 'Confirm Password',
                          labelStyle: GoogleFonts.outfit(
                            color: Colors.white54,
                            fontSize: 13,
                          ),
                          filled: true,
                          fillColor: Colors.white.withOpacity(0.07),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: Colors.white.withOpacity(0.18),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide(
                              color: Colors.white.withOpacity(0.18),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: Color(0xFFFF4D6D),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (dialogError != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        dialogError!,
                        style: GoogleFonts.outfit(
                          color: const Color(0xFFFF85A2),
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed:
                        isDeleting ? null : () => Navigator.pop(dialogContext),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.outfit(color: Colors.white60),
                    ),
                  ),
                  TextButton(
                    onPressed: isDeleting
                        ? null
                        : () async {
                            final pwd = passwordController.text;
                            if (isPasswordOnly && pwd.isEmpty) {
                              setDialogState(() {
                                dialogError =
                                    'Please enter your current password to confirm deletion.';
                              });
                              return;
                            }

                            setDialogState(() {
                              isDeleting = true;
                              dialogError = null;
                            });

                            try {
                              await AuthService.deleteAccount(
                                passwordForReauth: isPasswordOnly ? pwd : null,
                              );
                              if (!dialogContext.mounted) return;
                              Navigator.pop(dialogContext);
                              if (!mounted) return;
                              Navigator.of(context).pushAndRemoveUntil(
                                MaterialPageRoute(
                                  builder: (_) => const RootScreen(),
                                ),
                                (route) => false,
                              );
                            } on AuthServiceException catch (e) {
                              if (!dialogContext.mounted) return;
                              setDialogState(() {
                                isDeleting = false;
                                dialogError = e.message;
                              });
                            } on FirebaseAuthException catch (e) {
                              if (!dialogContext.mounted) return;
                              setDialogState(() {
                                isDeleting = false;
                                dialogError = e.code == 'wrong-password' ||
                                        e.code == 'invalid-credential'
                                    ? 'Incorrect password. Please try again.'
                                    : (e.message ??
                                        'Could not delete account. Please try again.');
                              });
                            } catch (e) {
                              if (!dialogContext.mounted) return;
                              setDialogState(() {
                                isDeleting = false;
                                dialogError =
                                    'Account deletion failed. Please try again.';
                              });
                            }
                          },
                    child: isDeleting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                Color(0xFFFF4D6D),
                              ),
                            ),
                          )
                        : Text(
                            'Delete Forever',
                            style: GoogleFonts.outfit(
                              color: const Color(0xFFFF4D6D),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      passwordController.dispose();
    }
  }

  void _showGlassModal(String title, String content) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(25)),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            height: MediaQuery.of(context).size.height * 0.7,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0x1AFFFFFF),
              border: Border(top: BorderSide(color: const Color(0xFFFF4D6D).withOpacity(0.5), width: 1.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 24),
                Text(title, style: GoogleFonts.outfit(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Text(content, style: GoogleFonts.outfit(color: Colors.white70, fontSize: 15, height: 1.6)),
                  ),
                ),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFF4D6D).withOpacity(0.2),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: const Color(0xFFFF4D6D).withOpacity(0.5)),
                    ),
                    child: Text('Close', style: GoogleFonts.outfit(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showHelpAndSupport() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            height: MediaQuery.of(context).size.height * 0.72,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: const Color(0xE6140F24),
              border: Border(top: BorderSide(color: const Color(0xFFFF2A6D).withOpacity(0.5), width: 1.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 20),
                Text('Help & Support', style: GoogleFonts.outfit(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold)),
                const SizedBox(height: 14),
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Welcome to the Love Plus Help Center.\n\n'
                          '• Live Radar & Distance: Requires location permissions enabled on both devices to stream real-time distance and battery metrics.\n'
                          '• Syncing & Chat: Make sure both partners have an active internet connection for real-time Firestore updates.\n'
                          '• Notifications: Push notifications are powered by high-priority background channels. Keep app notifications enabled in system settings.\n\n'
                          'For further inquiries or account help, email our team at $kSupportEmail.',
                          style: GoogleFonts.outfit(color: Colors.white70, fontSize: 14, height: 1.55),
                        ),
                        const SizedBox(height: 20),
                        // Report a Concern / Send Feedback Button
                        GestureDetector(
                          onTap: () {
                            Navigator.pop(ctx);
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const ReportFeedbackScreen(),
                              ),
                            );
                          },
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF3366).withOpacity(0.18),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: _pinkSoft.withOpacity(0.55),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.flag_rounded, color: Color(0xFFFF85A2), size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  'Report a Concern / Send Feedback',
                                  style: GoogleFonts.outfit(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        // Replay Walkthrough Button
                        GestureDetector(
                          onTap: () {
                            Navigator.pop(ctx);
                            FeatureWalkthroughModal.show(context);
                          },
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFFF2A6D), Color(0xFF9B51E0)],
                              ),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFFF2A6D).withOpacity(0.35),
                                  blurRadius: 10,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.explore_rounded, color: Colors.white, size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  'Replay Feature Walkthrough',
                                  style: GoogleFonts.outfit(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        // What's New Button
                        GestureDetector(
                          onTap: () {
                            Navigator.pop(ctx);
                            WhatsNewDialog.show(context);
                          },
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            decoration: BoxDecoration(
                              color: const Color(0x1AFFB6D9),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: const Color(0x55FFB6D9), width: 1),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.auto_awesome_rounded, color: Color(0xFFFFB6D9), size: 18),
                                const SizedBox(width: 8),
                                Text(
                                  "See What's New",
                                  style: GoogleFonts.outfit(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: () => Navigator.pop(ctx),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.white12),
                    ),
                    child: Text('Close', style: GoogleFonts.outfit(color: Colors.white70, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }


  // ─────────────────────────── Theme ───────────────────────────
  // Pink belongs to the boyfriend, blue to the girlfriend.
  static const Color _pink = Color(0xFFFF2A6D);
  static const Color _pinkSoft = Color(0xFFFF85B3);
  static const Color _blue = Color(0xFF3DA9FF);
  static const Color _blueSoft = Color(0xFF8FD3FF);
  static const Color _danger = Color(0xFFFF3B5C);
  static const Color _success = Color(0xFF7DD3B0);
  static const Color _neutral = Color(0xFFCFC8DD);
  static const Color _lavender = Color(0xFFB7A6E0);
  // Rose-gold accent reserved for Premium.
  static const Color _roseGold = Color(0xFFE9B9A4);
  static const Color _roseGoldDeep = Color(0xFFC98E7A);
  static const Color _champagne = Color(0xFFF6DCCB);

  bool _isGirlfriend(AppState appState) {
    final role = (appState.userRole ?? '').toUpperCase();
    return role.contains('GF') || role.contains('GIRL') || role.contains('FEMALE');
  }

  // ───────────────────────── Premium actions ─────────────────────────

  /// Single entry point for every Premium surface on this screen.
  /// Premium users see a friendly note, iOS opens the paywall, and
  /// Android keeps the "Coming Soon" sheet until billing is live there.
  void _onPremiumTap() {
    if (_isPremium) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF1E1035),
          content: Text('This perk is already unlocked for you ✨'),
        ),
      );
      return;
    }
    if (Platform.isIOS) {
      _openPaywall();
    } else {
      _showPremiumComingSoon();
    }
  }

  Future<void> _restorePurchases() async {
    if (mounted) setState(() => _isPurchasing = true);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: Color(0xFF1E1035),
        content: Text('Checking your previous purchases…'),
      ),
    );
    try {
      final available = await _inAppPurchase.isAvailable();
      if (!available) throw Exception('store unavailable');
      // Restored purchases arrive through _listenToPurchaseUpdated.
      await _inAppPurchase.restorePurchases();
    } catch (e) {
      debugPrint('Restore purchases failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not reach the store. Please try again.')),
        );
      }
    } finally {
      Future.delayed(const Duration(seconds: 8), () {
        if (mounted && _isPurchasing) setState(() => _isPurchasing = false);
      });
    }
  }

  Future<void> _manageSubscription() async {
    final url = Platform.isIOS
        ? 'https://apps.apple.com/account/subscriptions'
        : 'https://play.google.com/store/account/subscriptions?package=com.agam.loveplus';
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      debugPrint('Could not open subscription management');
    }
  }

  void _openReportFeedback() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ReportFeedbackScreen()),
    );
  }

  Future<void> _rateApp() async {
    final Uri url = Uri.parse(Platform.isIOS ? kAppStoreReviewUrl : kPlayStoreUrl);
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      debugPrint('Could not launch URL');
    }
  }

  void _shareApp() {
    // iPad needs an anchor for the share popover or it throws.
    final size = MediaQuery.of(context).size;
    Share.share(
      'Join me on Love Plus! Connect with me here: ${Platform.isIOS ? kAppStoreUrl : kPlayStoreUrl}',
      sharePositionOrigin: Rect.fromLTWH(0, 0, size.width, size.height / 2),
    );
  }

  // ─────────────────────────── Build ───────────────────────────

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final bool isGf = _isGirlfriend(appState);
    final Color me = isGf ? _blue : _pink;
    final Color partner = isGf ? _pink : _blue;

    return Scaffold(
      backgroundColor: const Color(0xFF1A0E1C),
      body: Stack(
        children: [
          const Positioned.fill(child: _AuroraBackground()),
          SafeArea(
            child: Column(
              children: [
                _buildTopBar(),
                if (_isPurchasing)
                  LinearProgressIndicator(
                    minHeight: 2,
                    backgroundColor: Colors.transparent,
                    valueColor: AlwaysStoppedAnimation<Color>(me),
                  ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(18, 6, 18, 24),
                    physics: const BouncingScrollPhysics(),
                    children: [
                      _buildProfileCard(appState, me, partner, isGf),
                      const SizedBox(height: 16),
                      _isPremium ? _buildPremiumActiveCard() : _buildPremiumLockedCard(),

                      // PREMIUM PERKS
                      _buildSection('PREMIUM PERKS', [
                        if (Features.aiPhotoEditor)
                        _buildSettingTile(
                          icon: Icons.auto_awesome_rounded,
                          color: _roseGold,
                          title: 'Unlimited AI Generations',
                          subtitle: _isPremium
                              ? 'Create photo memos without limits'
                              : 'Free plan: ${PremiumGateService.maxFreePhotosTotal} photo memos',
                          trailing: _isPremium ? _activePill() : _lockPill(),
                          locked: !_isPremium,
                          onTap: _onPremiumTap,
                        ),
                        _buildSettingTile(
                          icon: Icons.bolt_rounded,
                          color: _roseGold,
                          title: 'Skip Game Cooldowns',
                          subtitle: _isPremium
                              ? 'Play couple games instantly'
                              : 'Free plan: ${PremiumGateService.maxFreeDailySessions} plays per game a day',
                          trailing: _isPremium ? _activePill() : _lockPill(),
                          locked: !_isPremium,
                          onTap: _onPremiumTap,
                        ),
                        _buildSettingTile(
                          icon: Icons.visibility_off_rounded,
                          color: _roseGold,
                          title: 'Fewer Ads',
                          subtitle: 'A cleaner, calmer Love Plus',
                          trailing: _isPremium ? _activePill() : _lockPill(),
                          locked: !_isPremium,
                          onTap: _onPremiumTap,
                        ),
                        if (Platform.isIOS && !_isPremium)
                          _buildSettingTile(
                            icon: Icons.restore_rounded,
                            color: _neutral,
                            title: 'Restore Purchases',
                            subtitle: 'Already Premium on another device?',
                            onTap: _isPurchasing ? null : _restorePurchases,
                          ),
                      ]),

                      // COUPLE & PREFERENCES
                      _buildSection('COUPLE & PREFERENCES', [
                        _buildSettingTile(
                          icon: Icons.mode_edit_outline_rounded,
                          color: partner,
                          title: 'Edit Partner Name',
                          subtitle: appState.effectivePartnerName,
                          onTap: () => _showEditPartnerNicknameDialog(context, appState),
                        ),
                        _buildSettingTile(
                          icon: Icons.notifications_rounded,
                          color: me,
                          title: 'Push Notifications',
                          subtitle: _pushEnabled ? 'On' : 'Off',
                          trailing: Switch.adaptive(
                            value: _pushEnabled,
                            activeColor: me,
                            onChanged: (val) => setState(() => _pushEnabled = val),
                          ),
                          onTap: () => setState(() => _pushEnabled = !_pushEnabled),
                        ),
                        _buildSettingTile(
                          icon: Icons.celebration_rounded,
                          color: _pinkSoft,
                          title: "What's New",
                          subtitle: 'See the latest in Love Plus',
                          onTap: () => WhatsNewDialog.show(context),
                        ),
                        _buildSettingTile(
                          icon: Icons.explore_rounded,
                          color: _lavender,
                          title: 'Replay Feature Walkthrough',
                          onTap: () => FeatureWalkthroughModal.show(context),
                        ),
                      ]),

                      // SUPPORT
                      _buildSection('SUPPORT', [
                        _buildSettingTile(
                          icon: Icons.flag_rounded,
                          color: _pinkSoft,
                          title: 'Report / Feedback',
                          subtitle: 'Report a safety concern or send feedback',
                          onTap: _openReportFeedback,
                        ),
                        _buildSettingTile(
                          icon: Icons.help_outline_rounded,
                          color: _neutral,
                          title: 'Help & Support',
                          subtitle: 'FAQs and contact',
                          onTap: _showHelpAndSupport,
                        ),
                        _buildSettingTile(
                          icon: Icons.star_rounded,
                          color: _neutral,
                          title: 'Rate Love Plus',
                          onTap: _rateApp,
                        ),
                        _buildSettingTile(
                          icon: Icons.share_rounded,
                          color: _neutral,
                          title: 'Share Love Plus',
                          onTap: _shareApp,
                        ),
                      ]),

                      // LEGAL
                      _buildSection('PRIVACY & LEGAL', [
                        _buildSettingTile(
                          icon: Icons.shield_rounded,
                          color: _blueSoft,
                          title: 'Your Data at a Glance',
                          onTap: () {
                            _showGlassModal(
                              'Your Data at a Glance',
                              'Data Collection:\nWe collect Couple profile details, paired IDs, daily OOTD media uploads, and in-app chat communications to provide you with the best experience.\n\nSecurity & Storage:\nAll data is secured using industry-standard cloud encryption in transit (TLS/HTTPS) and at rest.\n\nData Control:\nYou have the full right to erase your data via the in-app account deletion tool. Deleting your account instantly removes all personal footprint, chats, and media from our servers.',
                            );
                          },
                        ),
                        _buildSettingTile(
                          icon: Icons.privacy_tip_rounded,
                          color: _blue,
                          title: 'Privacy Policy',
                          trailing: _externalIcon(),
                          onTap: () => launchUrl(Uri.parse(kPrivacyPolicyUrl),
                              mode: LaunchMode.externalApplication),
                        ),
                        _buildSettingTile(
                          icon: Icons.description_rounded,
                          color: _neutral,
                          title: 'Terms of Use',
                          trailing: _externalIcon(),
                          onTap: () => launchUrl(Uri.parse(kTermsOfUseUrl),
                              mode: LaunchMode.externalApplication),
                        ),
                      ]),

                      // ACCOUNT
                      _buildSection(
                        'ACCOUNT',
                        [
                          _buildSettingTile(
                            icon: Icons.link_off_rounded,
                            color: _neutral,
                            title: 'Disconnect Partner',
                                                        onTap: _unpairPartner,
                          ),
                          _buildSettingTile(
                            icon: Icons.logout_rounded,
                            color: Colors.white70,
                            title: 'Sign Out',
                            titleColor: Colors.white70,
                            onTap: _signOut,
                          ),
                          _buildSettingTile(
                            icon: Icons.delete_forever_rounded,
                            color: _danger,
                            title: 'Delete Account',
                            subtitle: 'Permanently erase your data & account',
                            titleColor: const Color(0xFFFF5E7E),
                            onTap: _deleteAccount,
                          ),
                        ],
                        danger: true,
                      ),

                      const SizedBox(height: 22),
                      const Center(child: LovePlusBannerAdWidget()),
                      const SizedBox(height: 18),
                      _buildFooter(),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ─────────────────────────── Pieces ───────────────────────────

  TextStyle _serif({double size = 16, Color color = Colors.white, FontWeight weight = FontWeight.w600, bool italic = false, double spacing = 0}) {
    // Modern, clean sans for headings (italic is intentionally ignored).
    return GoogleFonts.outfit(
      fontSize: size,
      color: color,
      fontWeight: weight,
      letterSpacing: spacing,
      height: 1.2,
    );
  }

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 19),
            onPressed: () => Navigator.maybePop(context),
          ),
          Expanded(
            child: Column(
              children: [
                Text('Settings', textAlign: TextAlign.center, style: _serif(size: 22, weight: FontWeight.w600, spacing: -0.3)),
                const SizedBox(height: 2),
                _heartDivider(),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Report / Feedback',
            icon: const Icon(Icons.flag_outlined, color: _pinkSoft, size: 21),
            onPressed: _openReportFeedback,
          ),
        ],
      ),
    );
  }

  /// A hairline — ♥ — hairline ornament.
  Widget _heartDivider({double width = 26}) {
    Widget line(List<Color> colors) => Container(
          width: width,
          height: 1,
          decoration: BoxDecoration(gradient: LinearGradient(colors: colors)),
        );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        line([Colors.transparent, _pinkSoft.withOpacity(0.7)]),
        const SizedBox(width: 6),
        Icon(Icons.favorite_rounded, size: 8, color: _pinkSoft.withOpacity(0.85)),
        const SizedBox(width: 6),
        line([_blueSoft.withOpacity(0.7), Colors.transparent]),
      ],
    );
  }

  /// Frosted glass card with a hairline edge. [edge] colours the border
  /// (e.g. rose-gold for Premium) and [glow] adds a gentle halo.
  /// Frosted glass card: real backdrop blur, a soft [tint] wash,
  /// a light sheen across the top, and a hairline light edge.
  /// [edge] colours the border and [glow] adds a gentle halo.
  Widget _neonGlass({
    required Widget child,
    List<Color>? edge,
    Color? glow,
    Color tint = _pinkSoft,
    double radius = 22,
    EdgeInsetsGeometry padding = const EdgeInsets.all(18),
  }) {
    final edgeColors = edge ??
        [Colors.white.withOpacity(0.38), Colors.white.withOpacity(0.06), tint.withOpacity(0.30)];
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: edgeColors,
        ),
        boxShadow: [
          BoxShadow(color: (glow ?? tint).withOpacity(glow != null ? 0.22 : 0.10), blurRadius: 28, offset: const Offset(0, 10)),
          BoxShadow(color: const Color(0xFF12040E).withOpacity(0.30), blurRadius: 18, offset: const Offset(0, 6)),
        ],
      ),
      padding: const EdgeInsets.all(1),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: DecoratedBox(
            // Tinted frosted body.
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(tint.withOpacity(0.22), const Color(0x4D2A0F26)),
                  const Color(0x592A0F26),
                  Color.alphaBlend(tint.withOpacity(0.10), const Color(0x73200A1E)),
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
            ),
            child: DecoratedBox(
              // Soft light sheen across the top, like light on glass.
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.white.withOpacity(0.10), Colors.white.withOpacity(0.0)],
                  stops: const [0.0, 0.45],
                ),
              ),
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProfileCard(AppState appState, Color me, Color partner, bool isGf) {
    final bool hasRole = (appState.userRole ?? '').isNotEmpty;
    final String details = [
      if (hasRole) (isGf ? 'Girlfriend' : 'Boyfriend'),
      _isPremium ? 'Premium member' : 'Free plan',
    ].join('  ·  ');

    return _neonGlass(
      padding: EdgeInsets.zero,
      edge: [me.withOpacity(0.55), Colors.white.withOpacity(0.10), partner.withOpacity(0.50)],
      glow: me,
      tint: me,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 18),
            child: Row(
              children: [
                GestureDetector(
                  onTap: _isUploadingProfilePic ? null : _updateProfilePicture,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [me, partner],
                          ),
                          boxShadow: [BoxShadow(color: me.withOpacity(0.30), blurRadius: 16)],
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF1B1528)),
                          child: CircleAvatar(
                            radius: 32,
                            backgroundColor: const Color(0xFF261E34),
                            backgroundImage: isUsableImageUrl(_photoUrl) ? appImageProvider(_photoUrl) : null,
                            child: _photoUrl.isEmpty
                                ? const Icon(Icons.person_rounded, size: 32, color: Colors.white54)
                                : null,
                          ),
                        ),
                      ),
                      if (_isUploadingProfilePic)
                        Positioned.fill(
                          child: Container(
                            decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0x99000000)),
                            padding: const EdgeInsets.all(22),
                            child: const CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                          ),
                        ),
                      Positioned(
                        bottom: 0,
                        right: 0,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2C2340),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withOpacity(0.25), width: 1),
                          ),
                          child: const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 12),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _userName.isEmpty ? 'Love Plus User' : _userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _serif(size: 22, weight: FontWeight.w600, spacing: -0.4),
                      ),
                      if (_userEmail.isNotEmpty)
                        Text(
                          _userEmail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.w300, color: const Color(0xFFF3D9E6).withOpacity(0.6)),
                        ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            _isPremium ? Icons.diamond_outlined : Icons.favorite_border_rounded,
                            size: 13,
                            color: _isPremium ? _roseGold : me.withOpacity(0.9),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              details,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.outfit(fontSize: 12.5, color: Colors.white.withOpacity(0.8), fontWeight: FontWeight.w500, letterSpacing: 0.2),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            height: 1,
            margin: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                Colors.transparent,
                Colors.white.withOpacity(0.12),
                Colors.transparent,
              ]),
            ),
          ),
          // Partner row (tap to rename partner)
          InkWell(
            onTap: () => _showEditPartnerNicknameDialog(context, appState),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Text('You', style: _serif(size: 14, italic: true, weight: FontWeight.w500, color: me.withOpacity(0.95))),
                  const SizedBox(width: 8),
                  ShaderMask(
                    shaderCallback: (rect) => LinearGradient(colors: [me, partner]).createShader(rect),
                    child: const Icon(Icons.favorite_rounded, color: Colors.white, size: 14),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      appState.effectivePartnerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: _serif(size: 14, italic: true, weight: FontWeight.w500, color: partner.withOpacity(0.95)),
                    ),
                  ),
                  Icon(Icons.edit_outlined, color: Colors.white.withOpacity(0.35), size: 15),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _premiumBadge() {
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [_champagne.withOpacity(0.25), _roseGoldDeep.withOpacity(0.12)],
        ),
        border: Border.all(color: _roseGold.withOpacity(0.55), width: 1),
      ),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.asset('assets/logo.png', width: 26, height: 26, fit: BoxFit.contain),
        ),
      ),
    );
  }

  Widget _roseGoldText(String text, TextStyle style) {
    return ShaderMask(
      shaderCallback: (rect) => const LinearGradient(
        colors: [_champagne, _roseGold, _roseGoldDeep],
      ).createShader(rect),
      child: Text(text, style: style.copyWith(color: Colors.white)),
    );
  }

  Widget _buildPremiumLockedCard() {
    final bool comingSoon = !Platform.isIOS;
    return _neonGlass(
      edge: [_champagne.withOpacity(0.75), _roseGoldDeep.withOpacity(0.18), _roseGold.withOpacity(0.60)],
      glow: _roseGold,
      tint: _roseGold,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _premiumBadge(),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _roseGoldText('Love Plus Premium', _serif(size: 21, weight: FontWeight.w700, spacing: -0.5)),
                    const SizedBox(height: 3),
                    Text(
                      Features.aiPhotoEditor
                          ? 'Unlimited AI, no game cooldowns and fewer ads, for the two of you.'
                          : 'No game cooldowns and fewer ads, for the two of you.',
                      style: GoogleFonts.outfit(color: Colors.white70, fontSize: 12, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(14),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _onPremiumTap,
              child: Ink(
                height: 46,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: comingSoon
                      ? null
                      : const LinearGradient(colors: [_champagne, _roseGold, _roseGoldDeep]),
                  border: comingSoon ? Border.all(color: _roseGold.withOpacity(0.45)) : null,
                  boxShadow: comingSoon
                      ? null
                      : [BoxShadow(color: _roseGold.withOpacity(0.30), blurRadius: 14, offset: const Offset(0, 4))],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      comingSoon ? Icons.lock_outline_rounded : Icons.diamond_outlined,
                      size: 16,
                      color: comingSoon ? _roseGold : const Color(0xFF3A2230),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      comingSoon ? 'Coming soon' : 'Discover Premium',
                      style: GoogleFonts.outfit(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                        color: comingSoon ? _champagne : const Color(0xFF3A2230),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPremiumActiveCard() {
    return _neonGlass(
      edge: [_champagne.withOpacity(0.75), _roseGoldDeep.withOpacity(0.18), _roseGold.withOpacity(0.60)],
      glow: _roseGold,
      tint: _roseGold,
      child: Row(
        children: [
          _premiumBadge(),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _roseGoldText('Premium Member', _serif(size: 21, weight: FontWeight.w700, spacing: -0.5)),
                const SizedBox(height: 2),
                Text(
                  'Thank you for loving Love Plus.',
                  style: GoogleFonts.outfit(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: _manageSubscription,
            style: TextButton.styleFrom(
              foregroundColor: _champagne,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: _roseGold.withOpacity(0.45)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            child: Text('Manage', style: GoogleFonts.outfit(fontSize: 12.5, fontWeight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  Widget _lockPill() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.lock_outline_rounded, color: _roseGold.withOpacity(0.85), size: 14),
        const SizedBox(width: 4),
        Text('Premium', style: _serif(size: 12.5, italic: true, weight: FontWeight.w500, color: _roseGold)),
      ],
    );
  }

  Widget _activePill() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_rounded, color: _success, size: 15),
        const SizedBox(width: 3),
        Text('Active', style: _serif(size: 12.5, italic: true, weight: FontWeight.w500, color: _success)),
      ],
    );
  }

  Widget _externalIcon() {
    return const Icon(Icons.open_in_new_rounded, size: 15, color: Colors.white30);
  }

  Widget _buildSection(String title, List<Widget> tiles, {bool danger = false}) {
    final children = <Widget>[];
    for (var i = 0; i < tiles.length; i++) {
      if (i > 0) children.add(_buildDivider());
      children.add(tiles[i]);
    }
        final bool premiumSection = title.contains('PREMIUM');
    // A slightly different tint per section keeps the page from feeling flat.
    final Color sectionTint = premiumSection
        ? _roseGold
        : danger
            ? _danger
            : title.contains('COUPLE')
                ? _pinkSoft
                : title.contains('SUPPORT')
                    ? _lavender
                    : _blueSoft;
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 8, bottom: 10),
            child: Row(
              children: [
                Icon(
                  premiumSection ? Icons.diamond_outlined : Icons.favorite_rounded,
                  size: premiumSection ? 12 : 9,
                  color: premiumSection ? _roseGold : _pinkSoft.withOpacity(0.75),
                ),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: _serif(
                    size: 11.5,
                    weight: FontWeight.w600,
                    spacing: 1.8,
                    color: premiumSection ? _champagne : Colors.white.withOpacity(0.62),
                  ),
                ),
              ],
            ),
          ),
          _neonGlass(
            padding: EdgeInsets.zero,
            radius: 20,
            tint: sectionTint,
            edge: premiumSection
                ? [_champagne.withOpacity(0.55), Colors.white.withOpacity(0.06), _roseGold.withOpacity(0.35)]
                : null,
            child: Material(
              color: Colors.transparent,
              child: Column(children: children),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooter() {
    return Column(
      children: [
        _heartDivider(width: 40),
        const SizedBox(height: 8),
        Text('Love Plus', style: _serif(size: 14, weight: FontWeight.w600, spacing: 0.4, color: Colors.white60)),
        const SizedBox(height: 2),
        Text(
          'MADE FOR TWO',
          style: GoogleFonts.outfit(color: Colors.white30, fontSize: 10.5, fontWeight: FontWeight.w300, letterSpacing: 2.4),
        ),
      ],
    );
  }

  Widget _buildDivider() {
    return Divider(
      height: 1,
      thickness: 1,
      indent: 64,
      color: Colors.white.withOpacity(0.06),
    );
  }

  Widget _buildSettingTile({
    required IconData icon,
    required Color color,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
    Color? titleColor,
    bool locked = false,
  }) {
    return InkWell(
      onTap: onTap,
      splashColor: color.withOpacity(0.08),
      highlightColor: Colors.white.withOpacity(0.03),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [color.withOpacity(locked ? 0.14 : 0.22), color.withOpacity(0.05)],
                ),
                border: Border.all(color: color.withOpacity(locked ? 0.18 : 0.28), width: 0.8),
              ),
              child: Icon(icon, color: color.withOpacity(locked ? 0.65 : 0.95), size: 17),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.outfit(
                      color: titleColor ?? Colors.white.withOpacity(locked ? 0.78 : 0.96),
                      fontSize: 15.5,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.1,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        color: const Color(0xFFF3D9E6).withOpacity(0.55),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w300,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            trailing ??
                const Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 13,
                  color: Colors.white30,
                ),
          ],
        ),
      ),
    );
  }
}

/// Live, slowly drifting blurry pink aurora behind Settings.
/// Soft radial blobs painted on one canvas: no per-frame blur filters,
/// so it stays smooth and light on battery. Freezes when the system
/// asks for reduced motion.
class _AuroraBackground extends StatefulWidget {
  const _AuroraBackground();

  @override
  State<_AuroraBackground> createState() => _AuroraBackgroundState();
}

class _AuroraBackgroundState extends State<_AuroraBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    if (reduceMotion) {
      _controller.stop();
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        painter: _AuroraPainter(_controller),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _AuroraBlob {
  final Color color;
  final Offset anchor; // fraction of the screen
  final Offset drift; // fraction of the screen
  final double radius; // fraction of the screen's longest side
  final double phase;
  final double speed; // whole loops per controller cycle

  const _AuroraBlob(this.color, this.anchor, this.drift, this.radius, this.phase, this.speed);
}

class _AuroraPainter extends CustomPainter {
  _AuroraPainter(this.animation) : super(repaint: animation);

  final Animation<double> animation;

  static const List<_AuroraBlob> _blobs = [
    _AuroraBlob(Color(0xFFFF3D85), Offset(0.10, 0.10), Offset(0.22, 0.10), 0.48, 0.0, 1),
    _AuroraBlob(Color(0xFFFF7EB0), Offset(0.90, 0.26), Offset(0.16, 0.14), 0.42, 1.7, 1),
    _AuroraBlob(Color(0xFFE0307A), Offset(0.25, 0.58), Offset(0.22, 0.12), 0.46, 3.1, 1),
    _AuroraBlob(Color(0xFFFFA3C4), Offset(0.70, 0.88), Offset(0.18, 0.08), 0.40, 4.4, 1),
    _AuroraBlob(Color(0xFF6A9DFF), Offset(0.98, 0.62), Offset(0.10, 0.14), 0.32, 5.2, 1),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    // Deep rose-plum base.
    final base = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawRect(
      base,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF34102A), Color(0xFF220C24), Color(0xFF170A1C)],
        ).createShader(base),
    );

    final t = animation.value * 2 * math.pi;
    final longest = math.max(size.width, size.height);
    for (final b in _blobs) {
      final center = Offset(
        size.width * (b.anchor.dx + b.drift.dx * math.sin(t * b.speed + b.phase)),
        size.height * (b.anchor.dy + b.drift.dy * math.cos(t * b.speed + b.phase * 0.7)),
      );
      final r = longest * b.radius * (0.92 + 0.08 * math.sin(t + b.phase));
      final rect = Rect.fromCircle(center: center, radius: r);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..blendMode = BlendMode.screen
          ..shader = RadialGradient(
            colors: [
              b.color.withOpacity(0.62),
              b.color.withOpacity(0.24),
              b.color.withOpacity(0.0),
            ],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(rect),
      );
    }

    // Soft veil so text stays readable.
    canvas.drawRect(base, Paint()..color = const Color(0x33140A18));
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter oldDelegate) => false;
}
