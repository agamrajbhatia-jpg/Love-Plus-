import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/app_state.dart';
import '../../widgets/bouncing_button.dart';

// ─────────────────────────────────────────────
// Data model for a single stroke on the canvas
// ─────────────────────────────────────────────
class _DrawingStroke {
  final List<Offset> points;
  final Color color;
  final double width;

  const _DrawingStroke({
    required this.points,
    required this.color,
    required this.width,
  });

  Map<String, dynamic> toJson() => {
        'points': points.map((p) => {'x': p.dx, 'y': p.dy}).toList(),
        'color': color.value,
        'width': width,
      };

  factory _DrawingStroke.fromJson(Map<String, dynamic> json) {
    final pts = (json['points'] as List)
        .map((p) => Offset((p['x'] as num).toDouble(), (p['y'] as num).toDouble()))
        .toList();
    return _DrawingStroke(
      points: pts,
      color: Color(json['color'] as int),
      width: (json['width'] as num).toDouble(),
    );
  }
}

// ─────────────────────────────────────────────
// Custom painter that draws all strokes
// ─────────────────────────────────────────────
class _ScribblePainter extends CustomPainter {
  final List<_DrawingStroke> strokes;
  final _DrawingStroke? activeStroke;

  _ScribblePainter({required this.strokes, this.activeStroke});

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    if (activeStroke != null) {
      _paintStroke(canvas, activeStroke!);
    }
  }

  void _paintStroke(Canvas canvas, _DrawingStroke stroke) {
    if (stroke.points.length < 2) return;
    final paint = Paint()
      ..color = stroke.color
      ..strokeWidth = stroke.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(stroke.points.first.dx, stroke.points.first.dy);
    for (int i = 1; i < stroke.points.length; i++) {
      path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ScribblePainter old) => true;
}

// ═══════════════════════════════════════════════
//  WIDGETS HUB SCREEN — Main Entry Point
// ═══════════════════════════════════════════════
class WidgetsHubScreen extends StatefulWidget {
  const WidgetsHubScreen({super.key});

  @override
  State<WidgetsHubScreen> createState() => _WidgetsHubScreenState();
}

class _WidgetsHubScreenState extends State<WidgetsHubScreen>
    with TickerProviderStateMixin {
  // ── Shared State ──────────────────────────
  int _activeTab = 0; // 0 = Status & Distance, 1 = ScribblePlus
  final TextEditingController _customStatusController = TextEditingController();
  String _selectedEmoji = '💖';
  bool _isUpdating = false;
  bool _hapticOnUpdate = true;

  // ── Animations ────────────────────────────
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  late AnimationController _glowController;
  late Animation<double> _glowAnimation;

  // ── ScribblePlus State ────────────────────
  final List<_DrawingStroke> _strokes = [];
  List<Offset> _currentPoints = [];
  Color _canvasBgColor = const Color(0xFF2D1B3D); // Pink glass
  Color _penColor = Colors.white;
  double _penSize = 3.0;
  bool _isSendingScribble = false;

  // ── Status Presets ────────────────────────
  final List<Map<String, String>> _statusPresets = const [
    {'emoji': '💻', 'text': 'Working'},
    {'emoji': '🚗', 'text': 'Driving'},
    {'emoji': '🛋️', 'text': 'Chilling'},
    {'emoji': '📞', 'text': 'Call Me'},
    {'emoji': '🌙', 'text': 'Sleeping'},
    {'emoji': '📚', 'text': 'Studying'},
    {'emoji': '🏋️', 'text': 'Gym'},
    {'emoji': '🥺', 'text': 'Missing You'},
    {'emoji': '🍜', 'text': 'Eating'},
    {'emoji': '🎮', 'text': 'Gaming'},
    {'emoji': '☕', 'text': 'Coffee Run'},
    {'emoji': '✈️', 'text': 'Traveling'},
  ];

  final List<String> _emojiOptions = const [
    '💖', '💻', '🚗', '🛋️', '📞', '😴', '📚', '🏋️', '🥺', '🍜',
    '🎮', '☕', '✈️', '🎬', '🚀', '💤', '🍦', '🎨', '🏖️', '🧸',
    '💌', '✨', '🎧', '🌮', '🔥', '🌸', '🥂', '🍿',
  ];

  // ── Canvas BG color options ───────────────
  final List<MapEntry<String, Color>> _bgColors = const [
    MapEntry('Pink Glass', Color(0xFF2D1B3D)),
    MapEntry('Midnight', Color(0xFF0D0D1A)),
    MapEntry('Soft Rose', Color(0xFF3D1F2B)),
    MapEntry('Cream', Color(0xFF3D3225)),
    MapEntry('Dark Velvet', Color(0xFF1A0A2E)),
  ];

  // ── Pen color options ─────────────────────
  final List<MapEntry<String, Color>> _penColors = const [
    MapEntry('White', Colors.white),
    MapEntry('Glowing Pink', Color(0xFFFF7597)),
    MapEntry('Gold', Color(0xFFFFD700)),
    MapEntry('Cyan', Color(0xFF00F5D4)),
    MapEntry('Soft Pastel', Color(0xFFFFC1CC)),
  ];

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.95, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);
    _glowAnimation = Tween<double>(begin: 0.3, end: 0.7).animate(
      CurvedAnimation(parent: _glowController, curve: Curves.easeInOut),
    );

    _loadHapticPref();
  }

  @override
  void dispose() {
    _customStatusController.dispose();
    _pulseController.dispose();
    _glowController.dispose();
    super.dispose();
  }

  Future<void> _loadHapticPref() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _hapticOnUpdate = prefs.getBool('widget_haptic_update') ?? true;
    });
  }

  // ═══════════════════════════════════════════
  //  STATUS METHODS
  // ═══════════════════════════════════════════
  Future<void> _applyStatusPreset(String emoji, String text) async {
    final appState = context.read<AppState>();
    setState(() => _isUpdating = true);
    if (_hapticOnUpdate) HapticFeedback.mediumImpact();
    await appState.updateStatus(emoji: emoji, text: text);
    if (mounted) {
      setState(() => _isUpdating = false);
      _showFeedbackSnackBar("Status updated to '$emoji $text'");
    }
  }

  Future<void> _submitCustomStatus() async {
    final text = _customStatusController.text.trim();
    if (text.isEmpty) {
      _showFeedbackSnackBar("Please enter what you're up to");
      return;
    }
    final appState = context.read<AppState>();
    setState(() => _isUpdating = true);
    if (_hapticOnUpdate) HapticFeedback.mediumImpact();
    await appState.updateStatus(emoji: _selectedEmoji, text: text);
    if (mounted) {
      _customStatusController.clear();
      setState(() => _isUpdating = false);
      FocusScope.of(context).unfocus();
      _showFeedbackSnackBar("Custom status updated!");
    }
  }

  Future<void> _clearStatus() async {
    final appState = context.read<AppState>();
    setState(() => _isUpdating = true);
    if (_hapticOnUpdate) HapticFeedback.lightImpact();
    await appState.clearStatus();
    if (mounted) {
      setState(() => _isUpdating = false);
      _showFeedbackSnackBar("Status cleared");
    }
  }

  // ═══════════════════════════════════════════
  //  SCRIBBLE METHODS
  // ═══════════════════════════════════════════
  Future<void> _sendScribble() async {
    if (_strokes.isEmpty) {
      _showFeedbackSnackBar("Draw something first! ✏️");
      return;
    }
    final appState = context.read<AppState>();
    if (appState.currentCoupleId == null || appState.currentUid == null) return;

    setState(() => _isSendingScribble = true);
    if (_hapticOnUpdate) HapticFeedback.mediumImpact();

    try {
      final strokeData = _strokes.map((s) => s.toJson()).toList();
      await FirebaseFirestore.instance
          .collection('couples')
          .doc(appState.currentCoupleId)
          .set({
        'scribbleData_${appState.currentUid}': {
          'strokes': jsonEncode(strokeData),
          'bgColor': _canvasBgColor.value,
          'updatedAt': FieldValue.serverTimestamp(),
        }
      }, SetOptions(merge: true));

      if (mounted) {
        _showFeedbackSnackBar("Scribble sent to your partner! ✨");
      }
    } catch (e) {
      if (mounted) {
        _showFeedbackSnackBar("Failed to send. Try again.");
      }
    } finally {
      if (mounted) setState(() => _isSendingScribble = false);
    }
  }

  // ═══════════════════════════════════════════
  //  HELPERS
  // ═══════════════════════════════════════════
  void _showFeedbackSnackBar(String message) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(CupertinoIcons.sparkles, color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                message,
                style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w500),
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF140E22).withOpacity(0.95),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
              color: const Color(0xFFFF2A6D).withOpacity(0.5), width: 1),
        ),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  String _formatStatusTime(DateTime? time) {
    if (time == null) return "Active";
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return "Just now";
    if (diff.inMinutes < 60) return "${diff.inMinutes}m ago";
    if (diff.inHours < 24) return "${diff.inHours}h ago";
    return "${diff.inDays}d ago";
  }

  double _haversineDistance(double lat1, double lon1, double lat2, double lon2) {
    const R = 6371.0; // Earth radius km
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_degToRad(lat1)) *
            cos(_degToRad(lat2)) *
            sin(dLon / 2) *
            sin(dLon / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return R * c;
  }

  double _degToRad(double deg) => deg * (pi / 180);

  // ═══════════════════════════════════════════
  //  BUILD
  // ═══════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(
        padding: const EdgeInsets.only(
            left: 20.0, right: 20.0, top: 110.0, bottom: 120.0),
        physics: const BouncingScrollPhysics(),
        children: [
          _buildHeader(),
          const SizedBox(height: 20),
          _buildPillSwitcher(),
          const SizedBox(height: 24),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: _activeTab == 0
                ? _buildStatusAndDistancePage(appState)
                : _buildScribblePlusPage(appState),
          ),
        ],
      ),
    );
  }

  // ───────────────────────────────────────────
  //  1. HEADER — Title + Info Icon
  // ───────────────────────────────────────────
  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            Text(
              'Widgets',
              style: GoogleFonts.poppins(
                fontSize: 30,
                fontWeight: FontWeight.bold,
                color: Colors.white,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(width: 10),
            // LIVE SYNC pill
            AnimatedBuilder(
              animation: _pulseAnimation,
              builder: (context, child) => Transform.scale(
                scale: _pulseAnimation.value.clamp(0.98, 1.02),
                child: child,
              ),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: Colors.white.withOpacity(0.25), width: 1),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: Color(0xFF00F5D4),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                              color: Color(0xFF00F5D4),
                              blurRadius: 6,
                              spreadRadius: 1),
                        ],
                      ),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      'LIVE',
                      style: GoogleFonts.poppins(
                        color: Colors.white70,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        // Info icon
        BouncingButton(
          onTap: () => _showWidgetGuideModal(context),
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.14),
              shape: BoxShape.circle,
              border:
                  Border.all(color: Colors.white.withOpacity(0.3), width: 1),
            ),
            child: const Center(
              child: Icon(CupertinoIcons.info, color: Colors.white70, size: 20),
            ),
          ),
        ),
      ],
    );
  }

  // ───────────────────────────────────────────
  //  2. GLASSMORPHIC PILL SWITCHER
  // ───────────────────────────────────────────
  Widget _buildPillSwitcher() {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.white.withOpacity(0.25), width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(27),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.1),
              borderRadius: BorderRadius.circular(27),
            ),
            child: Row(
              children: [
                _buildPillTab(0, 'Status & Distance', CupertinoIcons.heart_fill),
                _buildPillTab(1, 'ScribblePlus', CupertinoIcons.pencil_outline),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPillTab(int index, String label, IconData icon) {
    final isActive = _activeTab == index;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          if (_activeTab != index) {
            setState(() => _activeTab = index);
            if (_hapticOnUpdate) HapticFeedback.selectionClick();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
          height: 40,
          decoration: BoxDecoration(
            gradient: isActive
                ? const LinearGradient(
                    colors: [Color(0xFFFF2A6D), Color(0xFFFF7597)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  )
                : null,
            color: isActive ? null : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
            boxShadow: isActive
                ? [
                    BoxShadow(
                      color: const Color(0xFFFF2A6D).withOpacity(0.35),
                      blurRadius: 12,
                      spreadRadius: 1,
                    )
                  ]
                : [],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isActive ? Colors.white : Colors.white54,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: GoogleFonts.poppins(
                  color: isActive ? Colors.white : Colors.white54,
                  fontSize: 12.5,
                  fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  //  PAGE 1 — STATUS & DISTANCE
  // ═══════════════════════════════════════════
  Widget _buildStatusAndDistancePage(AppState appState) {
    final partnerName = appState.effectivePartnerName;
    final userName = appState.userName ?? "You";
    return Column(
      key: const ValueKey('status_page'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildPreviewCard(appState, userName, partnerName),
        const SizedBox(height: 28),
        _buildStatusPresetsSection(appState),
        const SizedBox(height: 28),
        _buildCustomStatusSection(),
      ],
    );
  }

  // ── 3a. Preview Card w/ Avatars + Heart + Distance ──
  Widget _buildPreviewCard(
      AppState appState, String userName, String partnerName) {
    final bool hasMyStatus =
        appState.userStatusText != null && appState.userStatusText!.isNotEmpty;
    final bool hasPartnerStatus = appState.partnerStatusText != null &&
        appState.partnerStatusText!.isNotEmpty;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          colors: [
            Colors.white.withOpacity(0.3),
            const Color(0xFFFF2A6D).withOpacity(0.35),
            const Color(0xFF9B51E0).withOpacity(0.25),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFFF2A6D).withOpacity(0.22),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      padding: const EdgeInsets.all(1.5),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24.5),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            decoration: BoxDecoration(
              color: const Color(0xFF160E24).withOpacity(0.78),
              borderRadius: BorderRadius.circular(24.5),
            ),
            child: Column(
              children: [
                // Header label
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(CupertinoIcons.square_grid_2x2_fill,
                            color: Color(0xFFFF7597), size: 14),
                        const SizedBox(width: 6),
                        Text(
                          'LIVE WIDGET PREVIEW',
                          style: GoogleFonts.poppins(
                            color: const Color(0xFFFF7597),
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'Lock & Home Screen',
                      style: GoogleFonts.poppins(
                          color: Colors.white38, fontSize: 10),
                    ),
                  ],
                ),
                const SizedBox(height: 20),

                // Avatars + Heart + Distance
                _buildAvatarRow(
                    appState, userName, partnerName, hasMyStatus, hasPartnerStatus),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAvatarRow(AppState appState, String userName,
      String partnerName, bool hasMyStatus, bool hasPartnerStatus) {
    // Calculate distance from Firestore location data
    return StreamBuilder<DocumentSnapshot>(
      stream: appState.currentCoupleId != null
          ? FirebaseFirestore.instance
              .collection('couples')
              .doc(appState.currentCoupleId)
              .snapshots()
          : const Stream.empty(),
      builder: (context, snapshot) {
        String distanceText = '-- km away';
        if (snapshot.hasData && snapshot.data!.exists) {
          final data = snapshot.data!.data() as Map<String, dynamic>?;
          if (data != null && data['locations'] is Map) {
            final locations = data['locations'] as Map<String, dynamic>;
            final myLoc = locations[appState.currentUid];
            // Find partner location
            final partnerKey = locations.keys
                .where((k) => k != appState.currentUid)
                .firstOrNull;
            final partLoc =
                partnerKey != null ? locations[partnerKey] : null;
            if (myLoc != null && partLoc != null) {
              final dist = _haversineDistance(
                (myLoc['lat'] as num).toDouble(),
                (myLoc['lng'] as num).toDouble(),
                (partLoc['lat'] as num).toDouble(),
                (partLoc['lng'] as num).toDouble(),
              );
              distanceText = '${dist.toStringAsFixed(1)} km away';
            }
          }
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // User avatar column
            Expanded(
              child: _buildAvatarColumn(
                isSelf: true,
                name: userName,
                photoUrl: appState.userPhotoUrl,
                statusEmoji: appState.userStatusEmoji ?? '💖',
                statusText: hasMyStatus
                    ? appState.userStatusText!
                    : 'No status set',
                updatedAt: appState.userStatusUpdatedAt,
                hasStatus: hasMyStatus,
              ),
            ),

            // Center heart + distance column
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: SizedBox(
                width: 90,
                child: Column(
                  children: [
                    // Distance text above heart
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                            color: Colors.white.withOpacity(0.15), width: 0.8),
                      ),
                      child: Text(
                        distanceText,
                        style: GoogleFonts.poppins(
                          color: const Color(0xFF00F5D4),
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Dotted line + pulsing heart row
                    Row(
                      children: [
                        // Left dotted line
                        Expanded(child: _buildDottedLine()),
                        // Pulsing heart
                        AnimatedBuilder(
                          animation: _pulseAnimation,
                          builder: (context, child) => Transform.scale(
                            scale: _pulseAnimation.value,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFF2A6D),
                                    Color(0xFFFF7597)
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFFF2A6D)
                                        .withOpacity(0.5),
                                    blurRadius: 14,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                              child: const Center(
                                child: Icon(CupertinoIcons.heart_fill,
                                    color: Colors.white, size: 20),
                              ),
                            ),
                          ),
                        ),
                        // Right dotted line
                        Expanded(child: _buildDottedLine()),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'SYNCED',
                        style: GoogleFonts.poppins(
                          color: Colors.white54,
                          fontSize: 8.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Partner avatar column
            Expanded(
              child: _buildAvatarColumn(
                isSelf: false,
                name: partnerName,
                photoUrl: appState.partnerPhotoUrl,
                statusEmoji: appState.partnerStatusEmoji ?? '✨',
                statusText: hasPartnerStatus
                    ? appState.partnerStatusText!
                    : 'No status yet',
                updatedAt: appState.partnerStatusUpdatedAt,
                hasStatus: hasPartnerStatus,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDottedLine() {
    return AnimatedBuilder(
      animation: _glowAnimation,
      builder: (context, _) => CustomPaint(
        size: const Size(double.infinity, 2),
        painter: _DottedLinePainter(
            color:
                const Color(0xFFFF7597).withOpacity(_glowAnimation.value)),
      ),
    );
  }

  Widget _buildAvatarColumn({
    required bool isSelf,
    required String name,
    required String? photoUrl,
    required String statusEmoji,
    required String statusText,
    required DateTime? updatedAt,
    required bool hasStatus,
  }) {
    return Column(
      children: [
        // Avatar
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              colors: isSelf
                  ? [const Color(0xFFFF2A6D), const Color(0xFFFF7597)]
                  : [const Color(0xFF00F5D4), const Color(0xFF9B51E0)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            boxShadow: [
              BoxShadow(
                color: (isSelf
                        ? const Color(0xFFFF2A6D)
                        : const Color(0xFF9B51E0))
                    .withOpacity(0.35),
                blurRadius: 10,
              ),
            ],
          ),
          padding: const EdgeInsets.all(2.2),
          child: ClipOval(
            child: photoUrl != null && photoUrl.isNotEmpty
                ? Image.network(
                    photoUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => _buildAvatarFallback(name),
                  )
                : _buildAvatarFallback(name),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          name,
          style: GoogleFonts.poppins(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.bold,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 5),
        // Status pill
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: hasStatus
                ? (isSelf
                    ? const Color(0xFFFF2A6D).withOpacity(0.22)
                    : const Color(0xFF9B51E0).withOpacity(0.22))
                : Colors.white.withOpacity(0.07),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: hasStatus
                  ? (isSelf
                      ? const Color(0xFFFF2A6D).withOpacity(0.45)
                      : const Color(0xFF9B51E0).withOpacity(0.45))
                  : Colors.white.withOpacity(0.15),
              width: 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(statusEmoji, style: const TextStyle(fontSize: 12)),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  statusText,
                  style: GoogleFonts.poppins(
                    color: hasStatus ? Colors.white : Colors.white54,
                    fontSize: 10.5,
                    fontWeight: hasStatus ? FontWeight.w600 : FontWeight.w400,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        Text(
          _formatStatusTime(updatedAt),
          style: GoogleFonts.poppins(color: Colors.white30, fontSize: 9.5),
        ),
      ],
    );
  }

  Widget _buildAvatarFallback(String name) {
    return Container(
      color: const Color(0xFF281C3D),
      child: Center(
        child: Text(
          name.isNotEmpty ? name[0].toUpperCase() : '?',
          style: GoogleFonts.poppins(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  // ── 3b. Status Presets Grid (2 columns) ──
  Widget _buildStatusPresetsSection(AppState appState) {
    final currentStatusText = appState.userStatusText;
    final currentStatusEmoji = appState.userStatusEmoji;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(CupertinoIcons.sparkles,
                    color: Color(0xFFFF7597), size: 17),
                const SizedBox(width: 8),
                Text(
                  'Set Your Live Status',
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            if (appState.userStatusText != null)
              BouncingButton(
                onTap: _clearStatus,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.white24, width: 0.8),
                  ),
                  child: Text(
                    'Clear',
                    style: GoogleFonts.poppins(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),

        // 2-column grid
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.9,
          ),
          itemCount: _statusPresets.length,
          itemBuilder: (context, index) {
            final preset = _statusPresets[index];
            final emoji = preset['emoji']!;
            final text = preset['text']!;
            final isSelected =
                currentStatusText == text && currentStatusEmoji == emoji;

            return BouncingButton(
              onTap: () => _applyStatusPreset(emoji, text),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                decoration: BoxDecoration(
                  gradient: isSelected
                      ? const LinearGradient(
                          colors: [Color(0xFFFF2A6D), Color(0xFFFF7597)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : null,
                  color: isSelected ? null : Colors.white.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: isSelected
                        ? Colors.white.withOpacity(0.6)
                        : Colors.white.withOpacity(0.2),
                    width: isSelected ? 1.5 : 1.0,
                  ),
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                            color: const Color(0xFFFF2A6D).withOpacity(0.35),
                            blurRadius: 10,
                            spreadRadius: 1,
                          ),
                        ]
                      : [],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(emoji, style: const TextStyle(fontSize: 18)),
                    const SizedBox(width: 7),
                    Text(
                      text,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 12.5,
                        fontWeight:
                            isSelected ? FontWeight.bold : FontWeight.w500,
                      ),
                    ),
                    if (isSelected) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.check_circle_rounded,
                          color: Colors.white, size: 14),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  // ── 3c. Custom Status Input ──
  Widget _buildCustomStatusSection() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withOpacity(0.25), width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(23),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.12),
              borderRadius: BorderRadius.circular(23),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(CupertinoIcons.pencil_ellipsis_rectangle,
                        color: Color(0xFFFF7597), size: 16),
                    const SizedBox(width: 8),
                    Text(
                      'Custom Status & Emoji',
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Emoji horizontal scroll picker
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    itemCount: _emojiOptions.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 7),
                    itemBuilder: (context, index) {
                      final emoji = _emojiOptions[index];
                      final isSelected = _selectedEmoji == emoji;
                      return GestureDetector(
                        onTap: () {
                          setState(() => _selectedEmoji = emoji);
                          if (_hapticOnUpdate) HapticFeedback.selectionClick();
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? const Color(0xFFFF2A6D).withOpacity(0.8)
                                : Colors.white.withOpacity(0.1),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? Colors.white
                                  : Colors.white.withOpacity(0.2),
                              width: isSelected ? 1.5 : 1.0,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: const Color(0xFFFF2A6D)
                                          .withOpacity(0.4),
                                      blurRadius: 8,
                                    ),
                                  ]
                                : [],
                          ),
                          child: Center(
                              child: Text(emoji,
                                  style: const TextStyle(fontSize: 17))),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),

                // Text field + Submit
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: Colors.white.withOpacity(0.25), width: 1),
                      ),
                      child: Center(
                          child: Text(_selectedEmoji,
                              style: const TextStyle(fontSize: 20))),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                              color: Colors.white.withOpacity(0.2), width: 1),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        alignment: Alignment.centerLeft,
                        child: TextField(
                          controller: _customStatusController,
                          maxLength: 30,
                          style: GoogleFonts.poppins(
                              color: Colors.white, fontSize: 13),
                          decoration: InputDecoration(
                            hintText: "What are you doing?",
                            hintStyle: GoogleFonts.poppins(
                                color: Colors.white38, fontSize: 12),
                            border: InputBorder.none,
                            counterText: '',
                            contentPadding: EdgeInsets.zero,
                            isDense: true,
                          ),
                          onSubmitted: (_) => _submitCustomStatus(),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    BouncingButton(
                      onTap: _submitCustomStatus,
                      child: Container(
                        height: 44,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF2A6D), Color(0xFFFF7597)],
                          ),
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF2A6D).withOpacity(0.35),
                              blurRadius: 10,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Center(
                          child: _isUpdating
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                      color: Colors.white, strokeWidth: 2),
                                )
                              : const Icon(CupertinoIcons.arrow_right,
                                  color: Colors.white, size: 18),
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
    );
  }

  // ═══════════════════════════════════════════
  //  PAGE 2 — SCRIBBLE PLUS
  // ═══════════════════════════════════════════
  Widget _buildScribblePlusPage(AppState appState) {
    return Column(
      key: const ValueKey('scribble_page'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Title
        Row(
          children: [
            const Icon(CupertinoIcons.pencil_outline,
                color: Color(0xFFFF7597), size: 18),
            const SizedBox(width: 8),
            Text(
              'ScribblePlus Canvas',
              style: GoogleFonts.poppins(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          "Draw a note for your partner's home screen widget.",
          style: GoogleFonts.poppins(color: Colors.white54, fontSize: 12.5),
        ),
        const SizedBox(height: 18),

        // Canvas BG Color Picker
        _buildColorPickerRow(
          label: 'Canvas Background',
          options: _bgColors,
          selected: _canvasBgColor,
          onSelect: (c) => setState(() => _canvasBgColor = c),
        ),
        const SizedBox(height: 14),

        // Pen Color Picker
        _buildColorPickerRow(
          label: 'Pencil Color',
          options: _penColors,
          selected: _penColor,
          onSelect: (c) => setState(() => _penColor = c),
        ),
        const SizedBox(height: 14),

        // Pen Size + Actions
        _buildPenControls(),
        const SizedBox(height: 18),

        // Live Canvas
        _buildCanvasArea(),
        const SizedBox(height: 20),

        // Send Button
        _buildSendScribbleButton(),
      ],
    );
  }

  Widget _buildColorPickerRow({
    required String label,
    required List<MapEntry<String, Color>> options,
    required Color selected,
    required ValueChanged<Color> onSelect,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.poppins(
            color: Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: options.map((entry) {
            final isActive = selected.value == entry.value.value;
            return Expanded(
              child: GestureDetector(
                onTap: () {
                  onSelect(entry.value);
                  if (_hapticOnUpdate) HapticFeedback.selectionClick();
                },
                child: Column(
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: entry.value,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isActive
                              ? Colors.white
                              : Colors.white.withOpacity(0.25),
                          width: isActive ? 2.5 : 1,
                        ),
                        boxShadow: isActive
                            ? [
                                BoxShadow(
                                  color: entry.value.withOpacity(0.5),
                                  blurRadius: 10,
                                  spreadRadius: 1,
                                ),
                              ]
                            : [],
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      entry.key,
                      style: GoogleFonts.poppins(
                        color: isActive ? Colors.white : Colors.white38,
                        fontSize: 9,
                        fontWeight:
                            isActive ? FontWeight.bold : FontWeight.w400,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildPenControls() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.15), width: 1),
      ),
      child: Row(
        children: [
          // Pen size label
          Text(
            'Pen',
            style: GoogleFonts.poppins(
                color: Colors.white60, fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          // Pen size slider
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: const Color(0xFFFF7597),
                inactiveTrackColor: Colors.white.withOpacity(0.15),
                thumbColor: Colors.white,
                thumbShape:
                    const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape:
                    const RoundSliderOverlayShape(overlayRadius: 14),
                overlayColor: const Color(0xFFFF2A6D).withOpacity(0.2),
              ),
              child: Slider(
                value: _penSize,
                min: 1,
                max: 12,
                onChanged: (v) => setState(() => _penSize = v),
              ),
            ),
          ),
          Text(
            '${_penSize.round()}px',
            style: GoogleFonts.poppins(
                color: Colors.white54, fontSize: 11),
          ),
          const SizedBox(width: 14),
          // Eraser
          BouncingButton(
            onTap: () {
              if (_strokes.isNotEmpty) {
                setState(() => _strokes.removeLast());
                if (_hapticOnUpdate) HapticFeedback.lightImpact();
              }
            },
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: Colors.white.withOpacity(0.2), width: 1),
              ),
              child: const Icon(CupertinoIcons.arrow_uturn_left,
                  color: Colors.white70, size: 16),
            ),
          ),
          const SizedBox(width: 8),
          // Clear
          BouncingButton(
            onTap: () {
              if (_strokes.isNotEmpty) {
                setState(() => _strokes.clear());
                if (_hapticOnUpdate) HapticFeedback.mediumImpact();
              }
            },
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: Colors.white.withOpacity(0.2), width: 1),
              ),
              child: const Icon(CupertinoIcons.trash,
                  color: Colors.white70, size: 16),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCanvasArea() {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: Colors.white.withOpacity(0.25), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFFF2A6D).withOpacity(0.12),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(21),
        child: Container(
          height: 280,
          color: _canvasBgColor,
          child: GestureDetector(
            onPanStart: (details) {
              setState(() {
                _currentPoints = [details.localPosition];
              });
            },
            onPanUpdate: (details) {
              setState(() {
                _currentPoints = List.from(_currentPoints)
                  ..add(details.localPosition);
              });
            },
            onPanEnd: (details) {
              if (_currentPoints.length >= 2) {
                setState(() {
                  _strokes.add(_DrawingStroke(
                    points: List.from(_currentPoints),
                    color: _penColor,
                    width: _penSize,
                  ));
                  _currentPoints = [];
                });
              } else {
                setState(() => _currentPoints = []);
              }
            },
            child: CustomPaint(
              painter: _ScribblePainter(
                strokes: _strokes,
                activeStroke: _currentPoints.length >= 2
                    ? _DrawingStroke(
                        points: _currentPoints,
                        color: _penColor,
                        width: _penSize,
                      )
                    : null,
              ),
              size: Size.infinite,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSendScribbleButton() {
    return BouncingButton(
      onTap: _isSendingScribble ? () {} : _sendScribble,
      child: Container(
        width: double.infinity,
        height: 54,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFF2A6D), Color(0xFFFF7597), Color(0xFF9B51E0)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFFF2A6D).withOpacity(0.4),
              blurRadius: 16,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Center(
          child: _isSendingScribble
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      color: Colors.white, strokeWidth: 2.5),
                )
              : Text(
                  "Update Partner's Screen ✨",
                  style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.3,
                  ),
                ),
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  //  WIDGET GUIDE MODAL (Info 'i' icon)
  // ═══════════════════════════════════════════
  void _showWidgetGuideModal(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.72,
          decoration: BoxDecoration(
            color: const Color(0xFF140D22).withOpacity(0.96),
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(30)),
            border:
                Border.all(color: Colors.white.withOpacity(0.2), width: 1),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              Container(
                width: 44,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.white30,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Add Widgets to Home Screen',
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    IconButton(
                      icon:
                          const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 24, vertical: 10),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    _buildGuideStep(
                      stepNumber: '1',
                      title: 'Long Press on Home Screen',
                      description:
                          'Find an empty area on your home screen and touch & hold until apps begin to jiggle (iOS) or the options menu appears (Android).',
                      icon: CupertinoIcons.hand_draw_fill,
                    ),
                    const SizedBox(height: 14),
                    _buildGuideStep(
                      stepNumber: '2',
                      title: 'Tap "+" or "Widgets"',
                      description:
                          'On iPhone, tap the "+" in the top-left corner. On Android, tap the "Widgets" option.',
                      icon: CupertinoIcons.add_circled_solid,
                    ),
                    const SizedBox(height: 14),
                    _buildGuideStep(
                      stepNumber: '3',
                      title: 'Search "Love Plus"',
                      description:
                          'Scroll through the widget gallery or search "Love Plus" to find Status, Distance, and ScribblePlus widgets.',
                      icon: CupertinoIcons.search,
                    ),
                    const SizedBox(height: 14),
                    _buildGuideStep(
                      stepNumber: '4',
                      title: 'Choose Size & Add',
                      description:
                          'Select your preferred widget size (Small, Medium, or Large) and place it on your home or lock screen.',
                      icon: CupertinoIcons.checkmark_seal_fill,
                    ),
                    const SizedBox(height: 24),
                    BouncingButton(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: double.infinity,
                        height: 50,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [
                              Color(0xFFFF2A6D),
                              Color(0xFFFF7597)
                            ],
                          ),
                          borderRadius: BorderRadius.circular(25),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF2A6D)
                                  .withOpacity(0.4),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Center(
                          child: Text(
                            'Got It!',
                            style: GoogleFonts.poppins(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildGuideStep({
    required String stepNumber,
    required String title,
    required String description,
    required IconData icon,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.07),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withOpacity(0.15), width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [Color(0xFFFF2A6D), Color(0xFFFF7597)]),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Center(
              child: Text(
                stepNumber,
                style: GoogleFonts.poppins(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15),
              ),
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
                      fontWeight: FontWeight.bold,
                      fontSize: 13),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: GoogleFonts.poppins(
                      color: Colors.white60, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Dotted line painter for the heart connector
// ─────────────────────────────────────────────
class _DottedLinePainter extends CustomPainter {
  final Color color;
  _DottedLinePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;

    const dashWidth = 3.0;
    const dashSpace = 4.0;
    double startX = 0;
    final y = size.height / 2;
    while (startX < size.width) {
      canvas.drawLine(
          Offset(startX, y), Offset(startX + dashWidth, y), paint);
      startX += dashWidth + dashSpace;
    }
  }

  @override
  bool shouldRepaint(covariant _DottedLinePainter old) => old.color != color;
}
