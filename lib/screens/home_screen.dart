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
import '../widgets/dynamic_background.dart';
import '../widgets/glass_container.dart';
import '../widgets/floating_hearts_background.dart';
import '../widgets/bouncing_button.dart';
import 'modes/game_zone_screen.dart';
import '../services/premium_gate_service.dart';
import '../widgets/feature_walkthrough_modal.dart';
import '../widgets/edit_nickname_dialog.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;
  bool isNavCollapsed = false;
  bool _isPremium = false;

  @override
  void initState() {
    super.initState();
    _checkPremiumStatus();
    _checkWalkthroughStatus();
  }

  Future<void> _checkWalkthroughStatus() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hasCompleted = (prefs.getBool('has_completed_walkthrough') ?? false) ||
          (prefs.getBool('has_seen_walkthrough') ?? false);
      if (!hasCompleted && mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) FeatureWalkthroughModal.show(context);
        });
      }
    } catch (_) {}
  }

  Future<void> _checkPremiumStatus() async {
    final isPremium = await PremiumGateService.isPremium();
    setState(() {
      _isPremium = isPremium;
    });
  }

  final List<Widget> _modes = const [
    OOTDScreen(),
    LocationScreen(),
    DatesScreen(),
    LoveMemoShopScreen(),
    GameZoneScreen(),
    LoveBoardScreen(),
    WidgetsHubScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final partnerName = appState.effectivePartnerName;
    final bool hideNav = isNavCollapsed && _currentIndex == 4;

    return Scaffold(
      extendBody: true,
      extendBodyBehindAppBar: true,
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: GestureDetector(
          onTap: () => EditNicknameDialog.show(context, appState),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  'You & $partnerName',
                  style: GoogleFonts.poppins(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 18),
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
              child: Consumer<AppState>(
                builder: (context, state, child) {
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
                      if (state.unreadCount > 0)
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
                                state.unreadCount > 99 ? '99+' : state.unreadCount.toString(),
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
          // Main Body Content
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () {
                if (_currentIndex == 4 && !isNavCollapsed) {
                  setState(() => isNavCollapsed = true);
                }
              },
              child: FloatingHeartsBackground(
                child: DynamicBackground(
                  colors: const [
                    Color(0xFFF43F5E), Color(0xFFF472B6), Color(0xFFFB7185), 
                    Color(0xFFFDA4AF), Color(0xFFF87171),
                  ],
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: _modes[_currentIndex],
                  ),
                ),
              ),
            ),
          ),
          
          // Strict state management for Navigation UI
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
            )
          else
            Align(
              alignment: Alignment.bottomCenter,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 16.0),
                  child: RepaintBoundary(
                    child: GlassContainer(
                      blur: 25.0,
                      color: Colors.white.withOpacity(0.2),
                      borderRadius: 30,
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: BottomNavigationBar(
                        currentIndex: _currentIndex,
                        onTap: (index) {
                          setState(() {
                            _currentIndex = index;
                            if (index != 4) isNavCollapsed = false;
                          });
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
                          shadows: [
                            const Shadow(color: Color(0xCCF43F5E), blurRadius: 10)
                          ]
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
              ),
            ),
        ],
      ),
    );
  }


  Widget _buildGlowingIcon(IconData icon) {
    return Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [BoxShadow(color: Color(0xCCF43F5E), blurRadius: 15, spreadRadius: 2)]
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
          top: -4, right: -4,
          child: Icon(Icons.auto_awesome, color: color, size: 12),
        )
      ],
    );

    if (isActive) {
      return Container(
        decoration: const BoxDecoration(
          boxShadow: [BoxShadow(color: Color(0xCCF43F5E), blurRadius: 10)]
        ),
        child: iconWidget,
      );
    }
    return iconWidget;
  }
}





