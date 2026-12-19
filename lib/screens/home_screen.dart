import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'settings_screen.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/app_state.dart';
import 'modes/ootd_screen.dart';
import 'modes/location_screen.dart';
import 'modes/dates_screen.dart';
import 'modes/love_memo_shop_screen.dart';
import 'modes/love_board_screen.dart';
import 'modes/messenger_hub_screen.dart';
import 'modes/widgets_hub_screen.dart';
import 'package:google_fonts/google_fonts.dart';
import '../widgets/glass_container.dart';
import '../widgets/floating_hearts_background.dart';
import '../widgets/bouncing_button.dart';
import 'modes/game_zone_screen.dart';
import '../services/premium_gate_service.dart';
import '../services/ad_service.dart';
import '../widgets/feature_walkthrough_modal.dart';
import '../widgets/edit_nickname_dialog.dart';
import '../widgets/whats_new_dialog.dart';
import '../widgets/keep_widgets_live_sheet.dart';
import '../config/features.dart';

/// Standalone, RepaintBoundary-isolated background gradient widget that smoothly
/// transitions between the Love Plus rose-pink palette and the velvety Deep Berry /
/// Rose-Wine palette when switching to/from the Widgets tab without rebuilding
/// the child screens or bottom navigation bar.
class AnimatedAppBackground extends StatefulWidget {
  final bool isWidgetsTab;

  const AnimatedAppBackground({
    super.key,
    required this.isWidgetsTab,
  });

  @override
  State<AnimatedAppBackground> createState() => _AnimatedAppBackgroundState();
}

class _AnimatedAppBackgroundState extends State<AnimatedAppBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curved;
  late final Animation<Color?> _topColor;
  late final Animation<Color?> _midColor;
  late final Animation<Color?> _bottomColor;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 450),
      value: widget.isWidgetsTab ? 1.0 : 0.0,
    );
    _curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _topColor = ColorTween(
      begin: const Color(0xFFF43F5E),
      end: const Color(0xFF8E1B4E),
    ).animate(_curved);
    _midColor = ColorTween(
      begin: const Color(0xFFF472B6),
      end: const Color(0xFF4A0E2E),
    ).animate(_curved);
    _bottomColor = ColorTween(
      begin: const Color(0xFFF87171),
      end: const Color(0xFF260718),
    ).animate(_curved);
  }

  @override
  void didUpdateWidget(covariant AnimatedAppBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isWidgetsTab != oldWidget.isWidgetsTab) {
      if (widget.isWidgetsTab) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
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
      child: AnimatedBuilder(
        animation: _curved,
        builder: (context, _) {
          return Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  _topColor.value ?? const Color(0xFFF43F5E),
                  _midColor.value ?? const Color(0xFFF472B6),
                  _bottomColor.value ?? const Color(0xFFF87171),
                ],
                stops: const [0.0, 0.52, 1.0],
              ),
            ),
          );
        },
      ),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const int widgetsTabIndex = 6;

  int _currentIndex = 0;
  bool isNavCollapsed = false;
  bool _isPremium = false;

  // Logical tab indexes stay 0..6 on every platform. On iOS the AI photo
  // editor (index 3) is not built and has no nav item.
  late final List<Widget> _modes = [
    const RepaintBoundary(child: OOTDScreen()),
    const RepaintBoundary(child: LocationScreen()),
    const RepaintBoundary(child: DatesScreen()),
    Features.aiPhotoEditor
        ? const RepaintBoundary(child: LoveMemoShopScreen())
        : const SizedBox.shrink(),
    const RepaintBoundary(child: GameZoneScreen()),
    const RepaintBoundary(child: LoveBoardScreen()),
    const RepaintBoundary(child: WidgetsHubScreen()),
  ];

  /// Logical tab index shown at each nav bar position.
  late final List<int> _navTabs =
      Features.aiPhotoEditor ? const [0, 1, 2, 3, 4, 5, 6] : const [0, 1, 2, 4, 5, 6];

  @override
  void initState() {
    super.initState();
    _checkPremiumStatus();
    _checkWalkthroughStatus();
  }

  static bool _isShowingPopup = false;

  Future<void> _checkWalkthroughStatus() async {
    if (_isShowingPopup) return;
    _isShowingPopup = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      final hasCompleted = (prefs.getBool('has_completed_walkthrough') ?? false) ||
          (prefs.getBool('has_seen_walkthrough') ?? false) ||
          (prefs.getBool('has_seen_walkthrough_v1') ?? false);

      if (!hasCompleted && mounted) {
        // First-time users see the feature walkthrough
        await FeatureWalkthroughModal.show(context);
        // Mark What's New as seen so dialogs never stack back-to-back
        await prefs.setBool('seen_whats_new_1_0_7', true);
      } else {
        // Existing users updating to 1.0.7 see the What's New popup once only
        final hasSeenWhatsNew = prefs.getBool('seen_whats_new_1_0_7') ?? false;
        if (!hasSeenWhatsNew && mounted) {
          await WhatsNewDialog.show(context);
          await prefs.setBool('seen_whats_new_1_0_7', true);
        }
      }
    } catch (e) {
      debugPrint('Startup popup check error: $e');
    } finally {
      _isShowingPopup = false;
    }
  }

  Future<void> _checkPremiumStatus() async {
    final isPremium = await PremiumGateService.isPremium();
    AdService.isUserPremium = isPremium;
    if (mounted) {
      setState(() {
        _isPremium = isPremium;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final partnerName = context.select<AppState, String>((s) => s.effectivePartnerName);

    return Scaffold(
      extendBody: true,
      extendBodyBehindAppBar: true,
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => EditNicknameDialog.show(context, context.read<AppState>()),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  'You & $partnerName',
                  style: GoogleFonts.poppins(
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    fontSize: 18,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.edit_rounded, color: Colors.white, size: 13),
              ),
            ],
          ),
        ),
        centerTitle: true,
        backgroundColor: Colors.transparent,
        elevation: 0,
        actions: [
          // Chat Icon (Left of Settings)
          Padding(
            padding: const EdgeInsets.only(right: 12.0),
            child: BouncingButton(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (context) => const MessengerHubScreen()),
                );
              },
              child: Selector<AppState, int>(
                selector: (_, state) => state.unreadCount,
                builder: (context, unreadCount, child) {
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.18),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white.withOpacity(0.4), width: 1.2),
                          boxShadow: [
                            BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8),
                          ],
                        ),
                        child: const Center(
                          child: Icon(Icons.chat_bubble_rounded, color: Colors.white, size: 18),
                        ),
                      ),
                      if (unreadCount > 0)
                        Positioned(
                          top: -4,
                          right: -4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFF2A6D),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white, width: 1.5),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFFFF2A6D).withOpacity(0.5),
                                  blurRadius: 6,
                                ),
                              ],
                            ),
                            child: Center(
                              child: Text(
                                unreadCount > 99 ? '99+' : unreadCount.toString(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  height: 1.0,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
          // Settings Icon (Rightmost Edge)
          Padding(
            padding: const EdgeInsets.only(right: 16.0),
            child: BouncingButton(
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withOpacity(0.4), width: 1.2),
                  boxShadow: [
                    BoxShadow(color: Colors.black.withOpacity(0.15), blurRadius: 8),
                  ],
                ),
                child: const Center(
                  child: Icon(Icons.settings, color: Colors.white, size: 19),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          // 1. Isolated Animated Background in the back of the Stack (RepaintBoundary + AnimatedBuilder)
          Positioned.fill(
            child: AnimatedAppBackground(
              isWidgetsTab: _currentIndex == widgetsTabIndex,
            ),
          ),

          // 2. Pre-mounted IndexedStack wrapped in FloatingHeartsBackground (zero widget-tree rebuild on tab switch)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                if (_currentIndex == 4 && !isNavCollapsed) {
                  setState(() => isNavCollapsed = true);
                }
              },
              child: FloatingHeartsBackground(
                child: IndexedStack(
                  index: _currentIndex,
                  children: _modes,
                ),
              ),
            ),
          ),

          // 3. Strict state management for Navigation UI when collapsed
          if (isNavCollapsed)
            Positioned(
              bottom: 20,
              right: 20,
              child: GestureDetector(
                onTap: () {
                  setState(() => isNavCollapsed = false);
                },
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: Colors.pinkAccent,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.pinkAccent.withOpacity(0.6),
                        blurRadius: 15,
                        spreadRadius: 2,
                      )
                    ],
                  ),
                  child: const Icon(Icons.sports_esports, color: Colors.white, size: 28),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: isNavCollapsed
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8.0, 0, 8.0, 8.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!_isPremium) const LovePlusBannerAdWidget(),
                    RepaintBoundary(
                      child: GlassContainer(
                        blur: 25.0,
                        color: Colors.white.withOpacity(0.2),
                        borderRadius: 30,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        // Kill Material ink splash / highlight / hover overlays so tapping
                        // any tab (especially OOTD) never flashes a milky white wash.
                        child: Theme(
                          data: Theme.of(context).copyWith(
                            splashColor: Colors.transparent,
                            highlightColor: Colors.transparent,
                            hoverColor: Colors.transparent,
                            focusColor: Colors.transparent,
                            splashFactory: NoSplash.splashFactory,
                          ),
                          child: BottomNavigationBar(
                            currentIndex: _navTabs.indexOf(_currentIndex).clamp(0, _navTabs.length - 1),
                            onTap: (position) {
                              final index = _navTabs[position];
                              if (_currentIndex == index) return;
                              setState(() {
                                _currentIndex = index;
                                if (index != 4) isNavCollapsed = false;
                              });
                              if (index == widgetsTabIndex && KeepWidgetsLive.isSupported) {
                                // Android: offer the background setting that keeps
                                // the home screen widgets updating with the app closed.
                                Future.delayed(const Duration(milliseconds: 700), () {
                                  if (mounted && _currentIndex == widgetsTabIndex) {
                                    KeepWidgetsLive.maybeShow(context: context, fromWidgetsHub: true);
                                  }
                                });
                              }
                            },
                            type: BottomNavigationBarType.fixed,
                            backgroundColor: Colors.transparent,
                            elevation: 0,
                            selectedItemColor: const Color(0xFFF43F5E),
                            unselectedItemColor: Colors.white.withOpacity(0.6),
                            showSelectedLabels: false,
                            showUnselectedLabels: false,
                            selectedLabelStyle: GoogleFonts.poppins(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              shadows: const [
                                Shadow(color: Color(0xCCF43F5E), blurRadius: 10),
                              ],
                            ),
                            items: [
                              BottomNavigationBarItem(
                                icon: _buildOotdIcon(isActive: false),
                                activeIcon: _buildOotdIcon(isActive: true),
                                label: 'OOTD',
                              ),
                              BottomNavigationBarItem(
                                icon: const Icon(Icons.location_on, size: 28, color: Colors.white70),
                                activeIcon: _buildGlowingIcon(Icons.location_on),
                                label: 'Map',
                              ),
                              BottomNavigationBarItem(
                                icon: const Icon(Icons.calendar_month, size: 28, color: Colors.white70),
                                activeIcon: _buildGlowingIcon(Icons.calendar_month),
                                label: 'Dates',
                              ),
                              if (Features.aiPhotoEditor)
                              BottomNavigationBarItem(
                                icon: const Icon(Icons.shopping_bag_outlined, color: Colors.white, size: 26),
                                activeIcon: _buildGlowingIcon(Icons.shopping_bag_outlined),
                                label: 'Love Shop',
                              ),
                              BottomNavigationBarItem(
                                icon: const Icon(Icons.sports_esports, size: 28, color: Colors.white70),
                                activeIcon: _buildGlowingIcon(Icons.sports_esports),
                                label: 'Games',
                              ),
                              BottomNavigationBarItem(
                                icon: const Icon(Icons.favorite, size: 28, color: Colors.white70),
                                activeIcon: _buildGlowingIcon(Icons.favorite),
                                label: 'Love-Board',
                              ),
                              BottomNavigationBarItem(
                                icon: const Icon(CupertinoIcons.square_grid_2x2, size: 26, color: Colors.white70),
                                activeIcon: _buildGlowingIcon(CupertinoIcons.square_grid_2x2_fill),
                                label: 'Widgets',
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildGlowingIcon(IconData icon) {
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Color(0xCCF43F5E), blurRadius: 15, spreadRadius: 2)],
      ),
      child: Icon(icon, color: const Color(0xFFF43F5E), size: 28),
    );
  }

  Widget _buildOotdIcon({required bool isActive}) {
    final color = isActive ? const Color(0xFFF43F5E) : Colors.white.withOpacity(0.6);

    Widget iconWidget = Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Icon(Icons.checkroom, color: color, size: 24),
        Positioned(
          top: -4,
          right: -4,
          child: Icon(Icons.auto_awesome, color: color, size: 12),
        ),
      ],
    );

    if (isActive) {
      // Circular, pink-only glow (the previous un-shaped rectangular shadow
      // rendered as a milky square blob behind the OOTD icon).
      return Container(
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [BoxShadow(color: Color(0x99F43F5E), blurRadius: 12, spreadRadius: 1)],
        ),
        child: iconWidget,
      );
    }
    return iconWidget;
  }
}
