import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:home_widget/home_widget.dart';
import '../../providers/app_state.dart';
import '../../services/home_widget_service.dart';
import '../../services/notification_service.dart';
import '../../widgets/bouncing_button.dart';
import '../../widgets/keep_widgets_live_sheet.dart';

// ─────────────────────────────────────────────
// Design Tokens
// ─────────────────────────────────────────────
const Color _kPink = Color(0xFFFF2A6D);
const Color _kPinkSoft = Color(0xFFFF7597);
const Color _kViolet = Color(0xFF9B51E0);
const Color _kCyan = Color(0xFF00F5D4);
const Color _kDeep = Color(0xFF220826);
const Color _kDeepCard = Color(0xFF2C0A2E);

String _hexOf(Color c) =>
    '#${(c.value & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

Color _contrastOn(Color c) =>
    c.computeLuminance() > 0.55 ? Colors.black87 : Colors.white;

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
        .map((p) =>
            Offset((p['x'] as num).toDouble(), (p['y'] as num).toDouble()))
        .toList();
    return _DrawingStroke(
      points: pts,
      color: Color(json['color'] as int),
      width: (json['width'] as num).toDouble(),
    );
  }
}

// ─────────────────────────────────────────────
// Painter that draws all strokes. When [sourceSize] is given, the drawing is
// scaled to fit (used by the home-screen widget preview).
// ─────────────────────────────────────────────
class _ScribblePainter extends CustomPainter {
  final List<_DrawingStroke> strokes;
  final _DrawingStroke? activeStroke;
  final Size? sourceSize;

  _ScribblePainter({required this.strokes, this.activeStroke, this.sourceSize});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final src = sourceSize;
    if (src != null && src.width > 0 && src.height > 0) {
      final s = min(size.width / src.width, size.height / src.height);
      canvas.translate(
          (size.width - src.width * s) / 2, (size.height - src.height * s) / 2);
      canvas.scale(s);
    }
    for (final stroke in strokes) {
      _paintStroke(canvas, stroke);
    }
    if (activeStroke != null) _paintStroke(canvas, activeStroke!);
    canvas.restore();
  }

  void _paintStroke(Canvas canvas, _DrawingStroke stroke) {
    if (stroke.points.isEmpty) return;
    final isBright = stroke.color.computeLuminance() > 0.08;

    if (stroke.points.length == 1) {
      if (isBright) {
        final glowDot = Paint()
          ..color = stroke.color.withOpacity(0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
        canvas.drawCircle(stroke.points.first, stroke.width * 0.9, glowDot);
      }
      canvas.drawCircle(stroke.points.first, stroke.width / 2,
          Paint()..color = stroke.color);
      return;
    }
    final path = Path()..moveTo(stroke.points.first.dx, stroke.points.first.dy);
    for (int i = 1; i < stroke.points.length; i++) {
      path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
    }

    // Only draw a soft glow if the stroke color is luminous, using its OWN color
    // (Never force a hardcoded pink tint over black or custom pencils)
    if (isBright) {
      final glowPaint = Paint()
        ..color = stroke.color.withOpacity(0.30)
        ..strokeWidth = stroke.width + 3.0
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5);
      canvas.drawPath(path, glowPaint);
    }

    final paint = Paint()
      ..color = stroke.color
      ..strokeWidth = stroke.width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _ScribblePainter old) => true;
}

// ═══════════════════════════════════════════════
//  WIDGETS HUB SCREEN
// ═══════════════════════════════════════════════
class WidgetsHubScreen extends StatefulWidget {
  const WidgetsHubScreen({super.key});

  @override
  State<WidgetsHubScreen> createState() => _WidgetsHubScreenState();
}

class _WidgetsHubScreenState extends State<WidgetsHubScreen>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  // ── Shared State ──────────────────────────
  int _selectedSubTab = 0; // 0 = Status & Distance, 1 = ScribblePlus
  int get _activeTab => _selectedSubTab;
  set _activeTab(int v) => _selectedSubTab = v;

  final TextEditingController _customStatusController = TextEditingController();
  final GlobalKey _scribbleBoundaryKey = GlobalKey();
  GlobalKey get _scribbleRepaintBoundaryKey => _scribbleBoundaryKey;
  String _selectedEmoji = '💖';
  bool _isUpdating = false;
  bool _hapticOnUpdate = true;
  bool _emojiTrayOpen = false;
  bool _isDrawing = false;
  Uint8List? _lastCapturedScribbleBytes;

  // ── Animations ────────────────────────────
  late AnimationController _glowController;
  late Animation<double> _glowAnimation;
  late AnimationController _entranceController;

  // ── Location Stream caching ──
  Stream<DocumentSnapshot<Map<String, dynamic>>>? _coupleStream;
  String? _streamCoupleId;
  String? _lastKnownDistance;

  // ── ScribblePlus State ────────────────────
  final List<_DrawingStroke> _strokes = [];
  final List<Offset> _currentPoints = [];
  int? _activePointer;
  Color _canvasBgColor = const Color(0xFF2D1B3D); // Unified deep cyber-plum
  Color _penColor = Colors.white;
  double _penSize = 4.0;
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

  @override
  void initState() {
    super.initState();
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    )..repeat(reverse: true);
    _glowAnimation = Tween<double>(begin: 0.35, end: 0.75).animate(
      CurvedAnimation(parent: _glowController, curve: Curves.easeInOut),
    );

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    )..forward();

    _loadHapticPref();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final appState = context.read<AppState>();
      final authUser = FirebaseAuth.instance.currentUser;
      final uid = appState.currentUid ?? authUser?.uid;
      String? coupleId = appState.currentCoupleId;
      if (uid != null) {
        if (coupleId == null || coupleId.isEmpty) {
          try {
            final uDoc = await FirebaseFirestore.instance.collection('users').doc(uid).get();
            final fetched = uDoc.data()?['coupleId']?.toString();
            if (fetched != null && fetched.isNotEmpty) {
              coupleId = fetched;
              appState.currentCoupleId = coupleId;
            }
          } catch (_) {}
        }
        if (coupleId != null && coupleId.isNotEmpty) {
          unawaited(HomeWidgetService.attachGlobalCoupleListener(
            coupleId: coupleId,
            currentUserUid: uid,
            currentUserName: appState.userName,
            fallbackPartnerName: appState.effectivePartnerName,
          ));
        }
      }
    });
  }

  @override
  void dispose() {
    _customStatusController.dispose();
    _glowController.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  Future<void> _loadHapticPref() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _hapticOnUpdate = prefs.getBool('widget_haptic_update') ?? true;
    });
  }

  // ═══════════════════════════════════════════
  //  STATUS METHODS
  // ═══════════════════════════════════════════
  Future<void> _applyStatusPreset(String emoji, String text) async {
    final appState = context.read<AppState>();
    final prevEmoji = appState.userStatusEmoji;
    final prevText = appState.userStatusText;
    if (_hapticOnUpdate) HapticFeedback.mediumImpact();
    // 1. Optimistic instant local state & widget refresh (0ms lag)
    appState.updateStatusOptimistic(emoji: emoji, text: text);
    _showFeedbackSnackBar("Status updated to '$emoji $text'");

    // 2. Non-blocking asynchronous Firestore & FCM dispatch with rollback on error
    appState.persistStatusToFirestore(emoji: emoji, text: text).catchError((err) {
      if (mounted) {
        _showFeedbackSnackBar("Failed to sync status: $err", isError: true);
        if (prevText != null && prevText.isNotEmpty) {
          appState.updateStatusOptimistic(emoji: prevEmoji ?? '💭', text: prevText);
        } else {
          appState.clearStatusOptimistic();
        }
      }
    });
  }

  Future<void> _submitCustomStatus() async {
    final text = _customStatusController.text.trim();
    if (text.isEmpty) {
      _showFeedbackSnackBar("Please enter what you're up to");
      return;
    }
    final appState = context.read<AppState>();
    final prevEmoji = appState.userStatusEmoji;
    final prevText = appState.userStatusText;
    final selectedEmoji = _selectedEmoji;
    if (_hapticOnUpdate) HapticFeedback.mediumImpact();

    // 1. Instantly clear input, close keyboard, and update local state
    _customStatusController.clear();
    setState(() {
      _emojiTrayOpen = false;
    });
    FocusScope.of(context).unfocus();
    appState.updateStatusOptimistic(emoji: selectedEmoji, text: text);
    _showFeedbackSnackBar("Custom status updated!");

    // 2. Non-blocking asynchronous Firestore & FCM dispatch with rollback on error
    appState.persistStatusToFirestore(emoji: selectedEmoji, text: text).catchError((err) {
      if (mounted) {
        _showFeedbackSnackBar("Failed to sync status: $err", isError: true);
        if (prevText != null && prevText.isNotEmpty) {
          appState.updateStatusOptimistic(emoji: prevEmoji ?? '💭', text: prevText);
        } else {
          appState.clearStatusOptimistic();
        }
      }
    });
  }

  Future<void> _clearStatus() async {
    final appState = context.read<AppState>();
    final prevEmoji = appState.userStatusEmoji;
    final prevText = appState.userStatusText;
    if (_hapticOnUpdate) HapticFeedback.lightImpact();
    // 1. Optimistic instant clear
    appState.clearStatusOptimistic();
    _showFeedbackSnackBar("Status cleared");

    // 2. Non-blocking asynchronous Firestore delete with rollback on error
    appState.persistClearStatusToFirestore().catchError((err) {
      if (mounted) {
        _showFeedbackSnackBar("Failed to clear status: $err", isError: true);
        if (prevText != null && prevText.isNotEmpty) {
          appState.updateStatusOptimistic(emoji: prevEmoji ?? '💭', text: prevText);
        }
      }
    });
  }

  // ═══════════════════════════════════════════
  //  SCRIBBLE METHODS
  // ═══════════════════════════════════════════
  Offset _clampToCanvas(Offset p, double side) => Offset(
        p.dx.clamp(0.0, side),
        p.dy.clamp(0.0, side),
      );

  void _commitStroke() {
    if (_currentPoints.isEmpty) {
      if (_isDrawing) setState(() => _isDrawing = false);
      return;
    }
    setState(() {
      _strokes.add(_DrawingStroke(
        points: List.of(_currentPoints),
        color: _penColor,
        width: _penSize,
      ));
      _currentPoints.clear();
      _isDrawing = false;
      _lastCapturedScribbleBytes = null;
    });
  }

  Future<void> _pickColor({required bool forCanvas}) async {
    final picked = await showModalBottomSheet<Color>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (_) => _ColorPaletteSheet(
        title: forCanvas ? 'Canvas Background' : 'Pencil Color',
        initialColor: forCanvas ? _canvasBgColor : _penColor,
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        if (forCanvas) {
          _canvasBgColor = picked;
          _lastCapturedScribbleBytes = null;
        } else {
          _penColor = picked;
        }
      });
      if (_hapticOnUpdate) HapticFeedback.lightImpact();
    }
  }

  /// Captures the Scribble canvas `_scribbleBoundaryKey` instantly without
  /// any `endOfFrame` deadlock at `pixelRatio: 0.85` for crisp, lightweight encoding (<20KB).
  Future<Uint8List> _captureScribblePngBytes(double canvasWidth) async {
    try {
      await Future.delayed(const Duration(milliseconds: 30));
      if (!mounted) return Uint8List(0);
      final boundaryContext = _scribbleBoundaryKey.currentContext;
      if (boundaryContext != null) {
        final renderObject = boundaryContext.findRenderObject();
        if (renderObject is RenderRepaintBoundary) {
          final ui.Image boundaryImage =
              await renderObject.toImage(pixelRatio: 0.85);
          final byteData =
              await boundaryImage.toByteData(format: ui.ImageByteFormat.png);
          if (byteData != null) {
            return byteData.buffer.asUint8List();
          }
        }
      }
    } catch (_) {}

    const double targetSize = 240.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      const Rect.fromLTWH(0, 0, targetSize, targetSize),
    );

    // Fallback fills exact selected canvas color
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, targetSize, targetSize),
      Paint()..color = _canvasBgColor,
    );

    final painter = _ScribblePainter(
      strokes: _strokes,
      sourceSize: const Size(targetSize, targetSize),
    );
    painter.paint(canvas, const Size(targetSize, targetSize));

    final picture = recorder.endRecording();
    final image = await picture.toImage(targetSize.toInt(), targetSize.toInt());
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  Future<void> _sendScribble(double canvasWidth) async {
    if (_strokes.isEmpty) {
      _showFeedbackSnackBar("Draw something sweet first! ✍️");
      return;
    }

    final appState = context.read<AppState>();
    final authUser = FirebaseAuth.instance.currentUser;
    final currentUserUid = appState.currentUid ?? authUser?.uid;
    if (currentUserUid == null) {
      _showFeedbackSnackBar("Please sign in to send scribbles");
      return;
    }

    String? coupleId = appState.currentCoupleId;

    // 1. If coupleId is not in local appState, look it up in Firestore (users collection)
    if (coupleId == null || coupleId.isEmpty) {
      try {
        final userDoc = await FirebaseFirestore.instance
            .collection('users')
            .doc(currentUserUid)
            .get();
        if (userDoc.exists) {
          final uData = userDoc.data();
          final fetchedCoupleId = uData?['coupleId']?.toString();
          if (fetchedCoupleId != null && fetchedCoupleId.isNotEmpty) {
            coupleId = fetchedCoupleId;
            appState.currentCoupleId = coupleId;
          }
          final pId = uData?['partnerId'] ?? uData?['linkedPartnerUid'];
          if (pId != null && pId.toString().isNotEmpty && appState.partnerUid == null) {
            appState.partnerUid = pId.toString();
          }
        }
      } catch (e) {
        debugPrint('Error looking up coupleId from userDoc: $e');
      }
    }

    // 2. Fallback: Search couples collection for user1 == currentUserUid or user2 == currentUserUid
    if (coupleId == null || coupleId.isEmpty) {
      try {
        final q1 = await FirebaseFirestore.instance
            .collection('couples')
            .where('user1', isEqualTo: currentUserUid)
            .limit(1)
            .get();
        if (q1.docs.isNotEmpty) {
          coupleId = q1.docs.first.id;
          appState.currentCoupleId = coupleId;
        } else {
          final q2 = await FirebaseFirestore.instance
              .collection('couples')
              .where('user2', isEqualTo: currentUserUid)
              .limit(1)
              .get();
          if (q2.docs.isNotEmpty) {
            coupleId = q2.docs.first.id;
            appState.currentCoupleId = coupleId;
          } else {
            final q3 = await FirebaseFirestore.instance
                .collection('couples')
                .where('users', arrayContains: currentUserUid)
                .limit(1)
                .get();
            if (q3.docs.isNotEmpty) {
              coupleId = q3.docs.first.id;
              appState.currentCoupleId = coupleId;
            }
          }
        }
      } catch (e) {
        debugPrint('Error querying couples collection for coupleId: $e');
      }
    }

    if (coupleId == null || coupleId.isEmpty) {
      _showFeedbackSnackBar("Link with your partner to send scribbles");
      return;
    }

    // Ensure global listener is attached to this coupleId
    unawaited(HomeWidgetService.attachGlobalCoupleListener(
      coupleId: coupleId,
      currentUserUid: currentUserUid,
      currentUserName: appState.userName,
      fallbackPartnerName: appState.effectivePartnerName,
    ));

    setState(() => _isSendingScribble = true);
    if (!kIsWeb && _hapticOnUpdate) HapticFeedback.mediumImpact();

    try {
      // 1. Instant Canvas Capture (<30ms, pixelRatio: 0.85, ultra-lightweight)
      final Uint8List bytes = await _captureScribblePngBytes(canvasWidth);
      final int nowMillis = DateTime.now().millisecondsSinceEpoch;

      final currentUserName =
          (appState.userName != null && appState.userName!.trim().isNotEmpty)
              ? appState.userName!.trim()
              : (authUser?.displayName != null && authUser!.displayName!.trim().isNotEmpty
                  ? authUser.displayName!.trim()
                  : 'Partner');

      // 2. Strict Production Partner-Only Mode:
      // Update in-app "Home Screen Preview (How it appears on [Partner]'s phone)" card in UI ONLY.
      // The sender's physical home screen widget remains untouched.
      if (mounted) {
        setState(() {
          _lastCapturedScribbleBytes = bytes;
        });
      }

      final String base64String = base64Encode(bytes);
      final coupleDocRef =
          FirebaseFirestore.instance.collection('couples').doc(coupleId);

      final String canvasColorHex =
          '#${_canvasBgColor.value.toRadixString(16).padLeft(8, '0')}';
      final String pencilColorHex =
          '#${_penColor.value.toRadixString(16).padLeft(8, '0')}';

      final Map<String, dynamic> scribbleEntry = {
        'imageBase64': base64String,
        'senderUid': currentUserUid,
        'senderName': currentUserName,
        'updatedAt': nowMillis,
        'canvasColor': canvasColorHex,
        'bgColor': canvasColorHex,
        'pencilColor': pencilColorHex,
        'strokeColor': pencilColorHex,
      };

      // 3. Resolve partnerUid if available (for activeScribbles map & push notification)
      String? targetPartnerUid =
          HomeWidgetService.partnerUidFromCoupleId(coupleId, currentUserUid);
      if (targetPartnerUid == null || targetPartnerUid == currentUserUid) {
        targetPartnerUid = appState.partnerUid;
      }

      if (targetPartnerUid == null || targetPartnerUid == currentUserUid) {
        try {
          final cDoc = await coupleDocRef.get();
          if (cDoc.exists) {
            final cData = cDoc.data();
            if (cData != null) {
              final u1 = cData['user1']?.toString();
              final u2 = cData['user2']?.toString();
              if (u1 != null && u1.isNotEmpty && u1 != currentUserUid) {
                targetPartnerUid = u1;
              } else if (u2 != null && u2.isNotEmpty && u2 != currentUserUid) {
                targetPartnerUid = u2;
              }
              if (targetPartnerUid != null && appState.partnerUid == null) {
                appState.partnerUid = targetPartnerUid;
              }
            }
          }
        } catch (_) {}
      }

      // 4. Save scribble directly to shared latestScribble (and activeScribbles if partnerUid is known)
      final Map<String, dynamic> updatePayload = {
        'latestScribble': scribbleEntry,
      };

      if (targetPartnerUid != null &&
          targetPartnerUid.isNotEmpty &&
          targetPartnerUid != currentUserUid) {
        updatePayload['activeScribbles'] = {
          targetPartnerUid: scribbleEntry,
        };
      }

      await coupleDocRef.set(updatePayload, SetOptions(merge: true))
          .timeout(const Duration(seconds: 8));

      // Save exact canvas and pencil colors locally for immediate widget parity
      if (!kIsWeb) {
        try {
          await HomeWidget.saveWidgetData<String>('scribble_canvas_color', canvasColorHex);
          await HomeWidget.saveWidgetData<String>('scribble_pencil_color', pencilColorHex);
          await HomeWidget.saveWidgetData<String>('canvasColor', canvasColorHex);
          await HomeWidget.saveWidgetData<String>('pencilColor', pencilColorHex);
          await HomeWidget.updateWidget(
            name: HomeWidgetService.scribbleWidgetName,
            androidName: HomeWidgetService.scribbleWidgetAndroid,
            qualifiedAndroidName: HomeWidgetService.scribbleWidgetQualifiedAndroid,
            iOSName: HomeWidgetService.scribbleWidgetIOS,
          );
        } catch (_) {}
      }

      // 5. Fire-and-forget push notification to partner
      if (targetPartnerUid != null &&
          targetPartnerUid.isNotEmpty &&
          targetPartnerUid != currentUserUid) {
        unawaited(
          NotificationService.dispatchPushNotification(
            coupleId: coupleId,
            partnerUid: targetPartnerUid,
            title: '✨ New Scribble from $currentUserName',
            body: 'Check your home screen widget for a new doodle!',
            type: 'scribble',
            chatId: coupleId,
          ).catchError((_) {}),
        );
      }

      if (mounted) {
        setState(() {
          _isSendingScribble = false;
        });
        _showFeedbackSnackBar(
          "Sent to ${appState.effectivePartnerName}'s home screen! ✨",
        );
      }
    } catch (e) {
      debugPrint('Error sending scribble: $e');
      if (mounted) _showFeedbackSnackBar("Failed to send. Try again.");
    } finally {
      if (mounted) setState(() => _isSendingScribble = false);
    }
  }

  // ═══════════════════════════════════════════
  //  HELPERS
  // ═══════════════════════════════════════════
  void _showFeedbackSnackBar(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? CupertinoIcons.exclamationmark_triangle_fill : CupertinoIcons.sparkles,
              color: isError ? const Color(0xFFFF5252) : Colors.white,
              size: 18,
            ),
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
            color: isError ? const Color(0xFFFF5252).withOpacity(0.6) : _kPink.withOpacity(0.5),
            width: 1,
          ),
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

  double _haversineDistance(
      double lat1, double lon1, double lat2, double lon2) {
    const r = 6371.0; // Earth radius km
    final dLat = _degToRad(lat2 - lat1);
    final dLon = _degToRad(lon2 - lon1);
    final a = sin(dLat / 2) * sin(dLat / 2) +
        cos(_degToRad(lat1)) *
            cos(_degToRad(lat2)) *
            sin(dLon / 2) *
            sin(dLon / 2);
    final c = 2 * atan2(sqrt(a), sqrt(1 - a));
    return r * c;
  }

  double _degToRad(double deg) => deg * (pi / 180);

  String _formatDistance(double km) {
    if (km < 1) return '${(km * 1000).round()} m apart';
    if (km < 100) return '${km.toStringAsFixed(1)} km apart';
    return '${km.round()} km apart';
  }

  String? _distanceFrom(Map<String, dynamic>? data, String? myUid) {
    if (data == null || myUid == null) return null;
    final locs = data['locations'];
    if (locs is! Map) return null;
    final mine = locs[myUid];
    Map? theirs;
    for (final entry in locs.entries) {
      if (entry.key != myUid && entry.value is Map) {
        theirs = entry.value as Map;
        break;
      }
    }
    if (mine is! Map || theirs == null) return null;
    final lat1 = (mine['lat'] as num?)?.toDouble();
    final lng1 = (mine['lng'] as num?)?.toDouble();
    final lat2 = (theirs['lat'] as num?)?.toDouble();
    final lng2 = (theirs['lng'] as num?)?.toDouble();
    if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) {
      return null;
    }
    return _formatDistance(_haversineDistance(lat1, lng1, lat2, lng2));
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>>? _coupleStreamFor(
      String? coupleId) {
    if (coupleId == null) return null;
    if (coupleId != _streamCoupleId) {
      _streamCoupleId = coupleId;
      _coupleStream = FirebaseFirestore.instance
          .collection('couples')
          .doc(coupleId)
          .snapshots();
    }
    return _coupleStream;
  }

  // ─────────────────────────────────────────────
  // High-Performance Glass Container (Zero BackdropFilter GPU overhead)
  // ─────────────────────────────────────────────
  Widget _glassCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(18),
    double radius = 24,
    Color tint = const Color(0xB31D0B26),
    double tintOpacity = 0.72,
    Border? border,
    List<BoxShadow>? shadows,
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0x26FFFFFF),
            tint.withOpacity(min(1.0, tintOpacity + 0.12)),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(radius),
        border: border ??
            Border.all(
              color: Colors.white.withOpacity(0.24),
              width: 1.0,
            ),
        boxShadow: shadows ??
            [
              BoxShadow(
                color: Colors.black.withOpacity(0.22),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
      ),
      child: child,
    );
  }

  Widget _sectionHeader({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [_kPink, _kViolet],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: _kPink.withOpacity(0.4),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Icon(icon, color: Colors.white, size: 16),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: GoogleFonts.poppins(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.2,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(left: 42, top: 3),
            child: Text(
              subtitle,
              style: GoogleFonts.poppins(color: Colors.white54, fontSize: 12),
            ),
          ),
      ],
    );
  }

  // ═══════════════════════════════════════════
  //  STAGGERED ENTRANCE HELPER (Silky-Smooth Spring Choreography)
  // ═══════════════════════════════════════════
  Widget _buildStaggeredEntrance(int index, Widget child) {
    final double start = (index * 0.085).clamp(0.0, 0.55);
    final double end = (start + 0.62).clamp(0.0, 1.0);
    final curved = CurvedAnimation(
      parent: _entranceController,
      curve: Interval(start, end, curve: Curves.easeOutQuart),
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.045),
          end: Offset.zero,
        ).animate(curved),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.965, end: 1.0).animate(curved),
          child: child,
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════
  //  BUILD METHOD
  // ═══════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    super.build(context);
    final appState = context.watch<AppState>();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Ambient magenta/rose radial light bloom at top of screen pulsing gently
          Positioned(
            top: -90,
            left: -40,
            right: -40,
            height: 320,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_glowAnimation, _entranceController]),
                  builder: (context, _) {
                    final pulse = _glowAnimation.value;
                    final entryFade = CurvedAnimation(
                      parent: _entranceController,
                      curve: Curves.easeOutCubic,
                    ).value;
                    return Opacity(
                      opacity: entryFade,
                      child: Container(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0.0, -0.35),
                            radius: 0.95 + (pulse * 0.14),
                            colors: [
                              const Color(0xFFFF2E93).withOpacity(0.32 * pulse),
                              const Color(0xFFFF8DA1).withOpacity(0.15 * pulse),
                              Colors.transparent,
                            ],
                            stops: const [0.0, 0.54, 1.0],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          ListView(
            padding: const EdgeInsets.only(
                left: 20.0, right: 20.0, top: 110.0, bottom: 120.0),
            physics: _isDrawing
                ? const NeverScrollableScrollPhysics()
                : const BouncingScrollPhysics(),
            children: [
              _buildStaggeredEntrance(0, _buildHeader()),
              const SizedBox(height: 18),
              _buildStaggeredEntrance(1, _buildPillSwitcher()),
              if (KeepWidgetsLive.isSupported) ...[
                const SizedBox(height: 12),
                _buildStaggeredEntrance(1, _buildKeepLiveRow()),
              ],
              const SizedBox(height: 22),
              _buildStaggeredEntrance(
                2,
                IndexedStack(
                  index: _selectedSubTab,
                  children: [
                    RepaintBoundary(
                      child: _buildStatusAndDistancePage(appState),
                    ),
                    RepaintBoundary(
                      child: _buildScribblePlusPage(appState),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ───────────────────────────────────────────
  //  HEADER — Title + Live Pill + Info Button
  // ───────────────────────────────────────────
  Widget _buildHeader() {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: ShaderMask(
                      blendMode: BlendMode.srcIn,
                      shaderCallback: (bounds) => const LinearGradient(
                        colors: [
                          Colors.white,
                          Color(0xFFFFF0F5),
                          Color(0xFFFF9BBB),
                          Color(0xFFFF3374),
                        ],
                        stops: [0.0, 0.35, 0.72, 1.0],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ).createShader(bounds),
                      child: Text(
                        'Love Plus Widgets',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.poppins(
                          fontSize: 25,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.6,
                          height: 1.15,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.25),
                        width: 1,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: _glowAnimation,
                            builder: (context, _) => Container(
                              width: 6.5,
                              height: 6.5,
                              decoration: BoxDecoration(
                                color: _kCyan,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: _kCyan.withOpacity(_glowAnimation.value + 0.25),
                                    blurRadius: 6,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4.5),
                        Text(
                          'LIVE',
                          style: GoogleFonts.poppins(
                            color: Colors.white70,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                'Live Status & Real-Time Lock Screen Sync',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.poppins(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: Colors.white.withOpacity(0.6),
                  letterSpacing: 0.1,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        BouncingButton(
          onTap: () => _showWidgetGuideModal(context),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.14),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white.withOpacity(0.3), width: 1),
            ),
            child: const Center(
              child: Icon(CupertinoIcons.info, color: Colors.white, size: 20),
            ),
          ),
        ),
      ],
    );
  }

  // ───────────────────────────────────────────
  //  KEEP WIDGETS LIVE (Android) — re-opens the background-setting guide
  // ───────────────────────────────────────────
  Widget _buildKeepLiveRow() {
    return BouncingButton(
      onTap: () => KeepWidgetsLive.show(context),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              _kPink.withOpacity(0.18),
              _kViolet.withOpacity(0.14),
            ],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: _kPinkSoft.withOpacity(0.4), width: 1),
        ),
        child: Row(
          children: [
            const Icon(CupertinoIcons.heart_circle_fill, color: _kPinkSoft, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Keep widgets live',
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    'Update without opening the app',
                    style: GoogleFonts.poppins(color: Colors.white60, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            const Icon(CupertinoIcons.chevron_right, color: Colors.white54, size: 16),
          ],
        ),
      ),
    );
  }

  // ───────────────────────────────────────────
  //  SLIDING PILL SWITCHER (120fps AnimatedAlign)
  // ───────────────────────────────────────────
  Widget _buildPillSwitcher() {
    return Container(
      height: 48,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0x26FFFFFF),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withOpacity(0.28),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.14),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Stack(
        children: [
          // Sliding Pink Pill Indicator (AnimatedAlign + FractionallySizedBox)
          AnimatedAlign(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            alignment: _selectedSubTab == 0
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: 0.5,
              heightFactor: 1.0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [_kPink, _kPinkSoft],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: _kPink.withOpacity(0.42),
                      blurRadius: 12,
                      spreadRadius: 0.5,
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Interactive Tab Buttons
          Row(
            children: [
              _buildPillTab(0, 'Status & Distance', CupertinoIcons.heart_fill),
              _buildPillTab(1, 'ScribblePlus', CupertinoIcons.pencil_outline),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPillTab(int index, String label, IconData icon) {
    final isActive = _selectedSubTab == index;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_selectedSubTab != index) {
            FocusScope.of(context).unfocus();
            setState(() => _selectedSubTab = index);
            if (_hapticOnUpdate) HapticFeedback.selectionClick();
          }
        },
        child: Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 15,
                color: isActive ? Colors.white : Colors.white60,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.poppins(
                    color: isActive ? Colors.white : Colors.white60,
                    fontSize: 12.5,
                    fontWeight: isActive ? FontWeight.bold : FontWeight.w500,
                  ),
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
    return Padding(
      key: const ValueKey('status_page'),
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _buildFuturisticPreviewCard(appState),
          ),
          const SizedBox(height: 22),
          _buildStatusPresetsSection(appState),
          const SizedBox(height: 24),
          _buildCustomStatusSection(),
        ],
      ),
    );
  }

  // ───────────────────────────────────────────
  //  Aesthetic Live Preview Card (100% Identical to NativeStatusWidgetCard)
  // ───────────────────────────────────────────
  Widget _buildFuturisticPreviewCard(AppState appState) {
    final partnerName = appState.effectivePartnerName;
    final userName = (appState.userName != null && appState.userName!.trim().isNotEmpty)
        ? appState.userName!.trim()
        : 'You';
    final hasMyStatus =
        appState.userStatusText != null && appState.userStatusText!.trim().isNotEmpty;
    final hasPartnerStatus = appState.partnerStatusText != null &&
        appState.partnerStatusText!.trim().isNotEmpty;

    final myStatusText = hasMyStatus ? appState.userStatusText!.trim() : 'No status';
    final myStatusEmoji = hasMyStatus ? (appState.userStatusEmoji ?? '💭') : '💭';
    final partnerStatusText =
        hasPartnerStatus ? appState.partnerStatusText!.trim() : 'No status';
    final partnerStatusEmoji =
        hasPartnerStatus ? (appState.partnerStatusEmoji ?? '✨') : '✨';

    return RepaintBoundary(
      child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _coupleStreamFor(appState.currentCoupleId),
        builder: (context, snapshot) {
          final data = snapshot.data?.data();
          final distance = _distanceFrom(data, appState.currentUid);

          // Read real-time partner status directly from couple doc snapshot for instant reflection
          String livePartnerText = partnerStatusText;
          String livePartnerEmoji = partnerStatusEmoji;
          if (data != null) {
            final pUid = appState.partnerUid ??
                (appState.currentCoupleId?.split('_').firstWhere((id) => id != appState.currentUid, orElse: () => ''));
            if (pUid != null && pUid.isNotEmpty) {
              final statusesRoot = data['statuses'];
              Map? pStatusMap;
              if (statusesRoot is Map && statusesRoot[pUid] is Map) {
                pStatusMap = statusesRoot[pUid] as Map;
              } else if (data['status_$pUid'] is Map) {
                pStatusMap = data['status_$pUid'] as Map;
              }
              if (pStatusMap != null) {
                final sText = pStatusMap['text']?.toString().trim();
                final sEmoji = pStatusMap['emoji']?.toString().trim();
                if (sText != null && sText.isNotEmpty) livePartnerText = sText;
                if (sEmoji != null && sEmoji.isNotEmpty) livePartnerEmoji = sEmoji;
              }
            }
          }

          if (distance != null && distance != _lastKnownDistance) {
            _lastKnownDistance = distance;
            HomeWidgetService.updateStatusWidget(
              myName: userName,
              myStatusText: myStatusText,
              myStatusEmoji: myStatusEmoji,
              partnerName: partnerName,
              partnerStatusText: livePartnerText,
              partnerStatusEmoji: livePartnerEmoji,
              liveDistance: distance,
            );
          }

          return NativeStatusWidgetCard(
            width: double.infinity,
            height: 165,
            isOffscreen: false,
            myName: userName,
            myStatusText: myStatusText,
            myStatusEmoji: myStatusEmoji,
            myPhotoUrl: appState.userPhotoUrl,
            partnerName: partnerName,
            partnerStatusText: livePartnerText,
            partnerStatusEmoji: livePartnerEmoji,
            partnerPhotoUrl: appState.partnerPhotoUrl,
            liveDistance: distance ?? _lastKnownDistance ?? '-- km apart',
          );
        },
      ),
    );
  }

  // ───────────────────────────────────────────
  //  Optimized Status Presets Grid (Ultra-Smooth, Zero-Jank)
  // ───────────────────────────────────────────
  Widget _buildStatusPresetsSection(AppState appState) {
    final currentText = appState.userStatusText;
    final currentEmoji = appState.userStatusEmoji;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          icon: CupertinoIcons.sparkles,
          title: 'Live Status Selection',
          subtitle: 'Instant wireless sync with your partner',
          trailing: appState.userStatusText != null
              ? BouncingButton(
                  onTap: _clearStatus,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.25),
                        width: 0.9,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.12),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Text(
                      'Clear Status',
                      style: GoogleFonts.poppins(
                        color: Colors.white.withOpacity(0.9),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                )
              : null,
        ),
        const SizedBox(height: 16),

        // Grid with addRepaintBoundaries and mainAxisExtent for optimal frame pacing
        GridView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          addRepaintBoundaries: true,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            mainAxisExtent: 68,
          ),
          itemCount: _statusPresets.length,
          itemBuilder: (context, index) {
            final preset = _statusPresets[index];
            final emoji = preset['emoji']!;
            final text = preset['text']!;
            final selected = currentText == text && currentEmoji == emoji;
            return _buildStatusCard(emoji, text, selected);
          },
        ),
      ],
    );
  }

  Widget _buildStatusCard(String emoji, String text, bool selected) {
    return RepaintBoundary(
      child: BouncingButton(
        scaleFactor: 0.96,
        onTap: () => _applyStatusPreset(emoji, text),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: selected
                  ? const [
                      Color(0xFFFF1666),
                      Color(0xFFFF528E),
                    ]
                  : [
                      const Color(0xFF241033).withOpacity(0.65),
                      const Color(0xFF160822).withOpacity(0.50),
                    ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: selected
                  ? Colors.white.withOpacity(0.9)
                  : Colors.white.withOpacity(0.20),
              width: selected ? 1.5 : 1.1,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: _kPink.withOpacity(0.55),
                      blurRadius: 18,
                      offset: const Offset(0, 5),
                    ),
                    BoxShadow(
                      color: _kPinkSoft.withOpacity(0.25),
                      blurRadius: 30,
                      spreadRadius: 1,
                    ),
                  ]
                : [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.18),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
          ),
          child: Row(
            children: [
              // Frosted glass emoji lens
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: selected
                        ? [
                            Colors.white.withOpacity(0.32),
                            Colors.white.withOpacity(0.14),
                          ]
                        : [
                            Colors.white.withOpacity(0.15),
                            Colors.white.withOpacity(0.05),
                          ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  border: Border.all(
                    color: selected
                        ? Colors.white.withOpacity(0.65)
                        : Colors.white.withOpacity(0.18),
                    width: 1,
                  ),
                  boxShadow: selected
                      ? [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.12),
                            blurRadius: 6,
                          ),
                        ]
                      : null,
                ),
                child: Center(
                  child: Text(
                    emoji,
                    style: const TextStyle(fontSize: 20, height: 1.0),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              // Modern typography layout with micro-label
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        letterSpacing: selected ? 0.15 : 0.0,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    Text(
                      selected ? 'Active Now' : 'Preset',
                      maxLines: 1,
                      style: GoogleFonts.poppins(
                        color: selected
                            ? Colors.white.withOpacity(0.9)
                            : Colors.white.withOpacity(0.42),
                        fontSize: 9.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        letterSpacing: 0.3,
                        height: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 4),
                Container(
                  width: 20,
                  height: 20,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black26,
                        blurRadius: 4,
                      ),
                    ],
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.check_rounded,
                      color: Color(0xFFFF1666),
                      size: 14,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ───────────────────────────────────────────
  //  Redesigned Custom Status Console (Isolated, Zero-Jank)
  // ───────────────────────────────────────────
  Widget _buildCustomStatusSection() {
    return _glassCard(
      padding: const EdgeInsets.all(18),
      radius: 26,
      border: Border.all(color: Colors.white.withOpacity(0.24), width: 1.2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(CupertinoIcons.pencil_ellipsis_rectangle,
                  color: _kPinkSoft, size: 17),
              const SizedBox(width: 8),
              Text(
                'Custom Status Console',
                style: GoogleFonts.poppins(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.2,
                ),
              ),
              const Spacer(),
              // ValueListenableBuilder isolates rebuild to the counter alone!
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _customStatusController,
                builder: (context, value, _) {
                  final len = value.text.length;
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$len/30',
                      style: GoogleFonts.poppins(
                        color: len >= 30 ? _kPinkSoft : Colors.white54,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Sculpted Glass Input Capsule
          Container(
            height: 60,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.22),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: _emojiTrayOpen
                    ? _kPinkSoft.withOpacity(0.7)
                    : Colors.white.withOpacity(0.2),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.16),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                // Integrated Emoji Button with subtle lens effect
                BouncingButton(
                  onTap: () {
                    setState(() => _emojiTrayOpen = !_emojiTrayOpen);
                    if (_hapticOnUpdate) HapticFeedback.selectionClick();
                  },
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [
                          _kPink.withOpacity(0.4),
                          _kViolet.withOpacity(0.3),
                        ],
                      ),
                      border: Border.all(
                        color: Colors.white.withOpacity(0.4),
                        width: 1.2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _kPink.withOpacity(0.25),
                          blurRadius: 8,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Text(_selectedEmoji,
                          style: const TextStyle(fontSize: 22)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // Text Input
                Expanded(
                  child: TextField(
                    controller: _customStatusController,
                    maxLength: 30,
                    cursorColor: _kPinkSoft,
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                    decoration: InputDecoration(
                      hintText: "What's on your mind? ☕",
                      hintStyle: GoogleFonts.poppins(
                        color: Colors.white38,
                        fontSize: 13,
                      ),
                      border: InputBorder.none,
                      counterText: '',
                      contentPadding: EdgeInsets.zero,
                      isDense: true,
                    ),
                    onSubmitted: (_) => _submitCustomStatus(),
                  ),
                ),
                const SizedBox(width: 8),

                // Radiant Send Action Button
                BouncingButton(
                  onTap: _isUpdating ? () {} : _submitCustomStatus,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [_kPink, _kPinkSoft],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _kPink.withOpacity(0.5),
                          blurRadius: 14,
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
                          : const Icon(CupertinoIcons.arrow_up,
                              color: Colors.white, size: 20),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Expandable Emoji Drawer
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: _emojiTrayOpen
                ? Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: Colors.white.withOpacity(0.15)),
                      ),
                      child: GridView.builder(
                        shrinkWrap: true,
                        padding: EdgeInsets.zero,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 7,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        itemCount: _emojiOptions.length,
                        itemBuilder: (context, index) {
                          final emoji = _emojiOptions[index];
                          final isSelected = emoji == _selectedEmoji;
                          return GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedEmoji = emoji;
                                _emojiTrayOpen = false;
                              });
                              if (_hapticOnUpdate) {
                                HapticFeedback.selectionClick();
                              }
                            },
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isSelected
                                    ? _kPink.withOpacity(0.85)
                                    : Colors.transparent,
                                border: isSelected
                                    ? Border.all(
                                        color: Colors.white, width: 1.5)
                                    : null,
                                boxShadow: isSelected
                                    ? [
                                        BoxShadow(
                                          color: _kPink.withOpacity(0.5),
                                          blurRadius: 10,
                                        )
                                      ]
                                    : [],
                              ),
                              child: Center(
                                child: Text(emoji,
                                    style: const TextStyle(fontSize: 21)),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════
  //  PAGE 2 — SCRIBBLE PLUS
  // ═══════════════════════════════════════════
  Widget _buildScribblePlusPage(AppState appState) {
    final canvasWidth = MediaQuery.sizeOf(context).width - 40;

    return Padding(
      key: const ValueKey('scribble_page'),
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            icon: CupertinoIcons.pencil_outline,
            title: 'ScribblePlus Canvas',
            subtitle: "Doodle a note that renders on your partner's widget",
          ),
          const SizedBox(height: 16),

          // Color selector tiles
          Row(
            children: [
              Expanded(
                child: _buildColorSelectorTile(
                  label: 'Canvas',
                  color: _canvasBgColor,
                  onTap: () => _pickColor(forCanvas: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildColorSelectorTile(
                  label: 'Pencil',
                  color: _penColor,
                  onTap: () => _pickColor(forCanvas: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildPenToolbar(),
          const SizedBox(height: 14),
          _buildCanvasArea(canvasWidth),
          const SizedBox(height: 26),
          _buildWidgetPreview(appState, canvasWidth),
          const SizedBox(height: 22),
          _buildSendScribbleButton(canvasWidth),
          const SizedBox(height: 26),
          _buildReceivedScribbleCard(appState),
        ],
      ),
    );
  }

  /// Shows the latest scribble the partner sent — exactly what is on
  /// the user's own ScribblePlus home-screen widget right now.
  Widget _buildReceivedScribbleCard(AppState appState) {
    return ValueListenableBuilder<ReceivedScribble?>(
      valueListenable: HomeWidgetService.incomingScribble,
      builder: (context, received, _) {
        final sender = received?.senderName ?? appState.effectivePartnerName;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionHeader(
              icon: CupertinoIcons.heart_circle,
              title: 'On Your Home Screen',
              subtitle: received == null
                  ? "Waiting for $sender's first scribble"
                  : "Latest scribble from $sender",
            ),
            const SizedBox(height: 14),
            Center(
              child: AnimatedBuilder(
                animation: _glowAnimation,
                builder: (context, _) {
                  final glowVal = _glowAnimation.value;
                  return Container(
                    width: 200,
                    height: 200,
                    padding: const EdgeInsets.all(1.5),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color.lerp(const Color(0xFFA6E0AA), const Color(0xFFF3C4FB), (glowVal - 0.35) / 0.4)!,
                          Color.lerp(const Color(0xFF9D4EDD), const Color(0xFFE056FD), (glowVal - 0.35) / 0.4)!,
                          const Color(0xFFFF75A0),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFF9D4EDD).withOpacity(0.35 + glowVal * 0.45),
                          blurRadius: 16 + glowVal * 12,
                          spreadRadius: glowVal * 1.5,
                          offset: const Offset(0, 4),
                        ),
                        BoxShadow(
                          color: const Color(0xFFE056FD).withOpacity(0.20 + glowVal * 0.35),
                          blurRadius: 24 + glowVal * 8,
                          spreadRadius: -2,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xCC1C091E), Color(0xD9200816), Color(0xE6160610)],
                        ),
                        borderRadius: BorderRadius.circular(26.5),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(26.5),
                        child: Stack(
                          children: [
                            // Soft ambient glow
                            const Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: RadialGradient(
                                    center: Alignment.center,
                                    radius: 0.72,
                                    colors: [
                                      Color(0x40FF4D8D),
                                      Color(0x14FF75A0),
                                      Colors.transparent,
                                    ],
                                    stops: [0.0, 0.58, 1.0],
                                  ),
                                ),
                              ),
                            ),
                            Positioned.fill(
                              child: received != null
                                  ? Image.memory(
                                      received.bytes,
                                      fit: BoxFit.cover,
                                      gaplessPlayback: true,
                                    )
                                  : const Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Opacity(
                                          opacity: 0.55,
                                          child: AestheticHeartBadge(size: 44),
                                        ),
                                        SizedBox(height: 8),
                                        Text(
                                          'Scribble?',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: Color(0xD9FFE5EC),
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: 0.2,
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
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildColorSelectorTile({
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return BouncingButton(
      scaleFactor: 0.96,
      onTap: onTap,
      child: _glassCard(
        radius: 20,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(12),
                border:
                    Border.all(color: Colors.white.withOpacity(0.55), width: 1.5),
                boxShadow: [
                  BoxShadow(color: color.withOpacity(0.5), blurRadius: 12),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.poppins(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    _hexOf(color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.poppins(
                      color: Colors.white54,
                      fontSize: 10.5,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(CupertinoIcons.chevron_right,
                color: Colors.white38, size: 14),
          ],
        ),
      ),
    );
  }

  Widget _buildPenToolbar() {
    final canEdit = _strokes.isNotEmpty;
    return _glassCard(
      radius: 20,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            height: 26,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                width: _penSize + 3,
                height: _penSize + 3,
                decoration: BoxDecoration(
                  color: _penColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withOpacity(0.5)),
                ),
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: _kPinkSoft,
                inactiveTrackColor: Colors.white.withOpacity(0.15),
                thumbColor: Colors.white,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
                overlayColor: _kPink.withOpacity(0.2),
              ),
              child: Slider(
                value: _penSize,
                min: 1,
                max: 14,
                onChanged: (v) => setState(() => _penSize = v),
              ),
            ),
          ),
          SizedBox(
            width: 26,
            child: Text(
              '${_penSize.round()}',
              textAlign: TextAlign.center,
              style: GoogleFonts.poppins(
                  color: Colors.white60,
                  fontSize: 11,
                  fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(width: 6),
          _buildToolButton(
            icon: CupertinoIcons.arrow_uturn_left,
            enabled: canEdit,
            onTap: () {
              setState(() {
                _strokes.removeLast();
                _lastCapturedScribbleBytes = null;
              });
              if (_hapticOnUpdate) HapticFeedback.lightImpact();
            },
          ),
          const SizedBox(width: 8),
          _buildToolButton(
            icon: CupertinoIcons.trash,
            enabled: canEdit,
            onTap: () {
              setState(() {
                _strokes.clear();
                _lastCapturedScribbleBytes = null;
              });
              if (_hapticOnUpdate) HapticFeedback.mediumImpact();
            },
          ),
        ],
      ),
    );
  }

  Widget _buildToolButton({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return BouncingButton(
      onTap: enabled ? onTap : () {},
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: enabled ? 1 : 0.4,
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.1),
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: Colors.white.withOpacity(0.2)),
          ),
          child: Icon(icon, color: Colors.white, size: 17),
        ),
      ),
    );
  }

  Widget _buildCanvasArea(double canvasWidth) {
    final isEmpty = _strokes.isEmpty && _currentPoints.isEmpty;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: AspectRatio(
          aspectRatio: 1.0,
          child: Container(
            decoration: BoxDecoration(
              color: _canvasBgColor,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withOpacity(0.3), width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: _kPink.withOpacity(0.16),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final side = constraints.maxWidth;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanDown: (details) {
                      setState(() {
                        _isDrawing = true;
                        _lastCapturedScribbleBytes = null;
                        _currentPoints
                          ..clear()
                          ..add(_clampToCanvas(details.localPosition, side));
                      });
                    },
                    onPanStart: (details) {
                      if (_currentPoints.isEmpty) {
                        setState(() {
                          _isDrawing = true;
                          _lastCapturedScribbleBytes = null;
                          _currentPoints.add(_clampToCanvas(details.localPosition, side));
                        });
                      }
                    },
                    onPanUpdate: (details) {
                      setState(() {
                        _isDrawing = true;
                        _currentPoints.add(_clampToCanvas(details.localPosition, side));
                      });
                    },
                    onPanEnd: (_) {
                      _activePointer = null;
                      _commitStroke();
                    },
                    onPanCancel: () {
                      _activePointer = null;
                      _commitStroke();
                    },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // RepaintBoundary contains exact canvas background + isolated CustomPaint
                        RepaintBoundary(
                          key: _scribbleBoundaryKey,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: Container(
                              color: _canvasBgColor,
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _ScribblePainter(
                                    strokes: _strokes,
                                    activeStroke: _currentPoints.isNotEmpty
                                        ? _DrawingStroke(
                                            points: _currentPoints,
                                            color: _penColor,
                                            width: _penSize,
                                          )
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (isEmpty)
                          IgnorePointer(
                            child: Center(
                              child: Text(
                                'Draw something sweet ✍️',
                                style: GoogleFonts.poppins(
                                  color: _contrastOn(_canvasBgColor).withOpacity(0.35),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWidgetPreview(AppState appState, double canvasWidth) {
    final partnerName = appState.effectivePartnerName;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionHeader(
          icon: CupertinoIcons.device_phone_portrait,
          title: 'Home Screen Preview',
          subtitle: "How it appears on $partnerName's phone",
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: Container(
            height: 236,
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [
                  Color(0xFF2B1240),
                  Color(0xFF5A1E4A),
                  Color(0xFF1A0F2E),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              border: Border.all(color: Colors.white.withOpacity(0.15)),
              borderRadius: BorderRadius.circular(26),
            ),
            child: Stack(
              children: [
                Positioned(
                  top: -40,
                  right: -30,
                  child: Container(
                    width: 150,
                    height: 150,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _kPink.withOpacity(0.18),
                    ),
                  ),
                ),
                Positioned(
                  bottom: -50,
                  left: -30,
                  child: Container(
                    width: 160,
                    height: 160,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _kViolet.withOpacity(0.16),
                    ),
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedBuilder(
                        animation: _glowAnimation,
                        builder: (context, _) {
                          final glowVal = _glowAnimation.value;
                          return Container(
                            width: 200,
                            height: 200,
                            padding: const EdgeInsets.all(1.5),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(28),
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  Color.lerp(const Color(0xFFA6E0AA), const Color(0xFFF3C4FB), (glowVal - 0.35) / 0.4)!,
                                  Color.lerp(const Color(0xFF9D4EDD), const Color(0xFFE056FD), (glowVal - 0.35) / 0.4)!,
                                  const Color(0xFFFF75A0),
                                ],
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(0xFF9D4EDD).withOpacity(0.35 + glowVal * 0.45),
                                  blurRadius: 16 + glowVal * 12,
                                  spreadRadius: glowVal * 1.5,
                                  offset: const Offset(0, 4),
                                ),
                                BoxShadow(
                                  color: const Color(0xFFE056FD).withOpacity(0.20 + glowVal * 0.35),
                                  blurRadius: 24 + glowVal * 8,
                                  spreadRadius: -2,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    Color(0xCC1C091E),
                                    Color(0xD9200816),
                                    Color(0xE6160610),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(26.5),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(26.5),
                                child: Stack(
                                  children: [
                              // Soft pink ambient glow (#40FF4D8D) in the center
                              const Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: RadialGradient(
                                      center: Alignment.center,
                                      radius: 0.72,
                                      colors: [
                                        Color(0x40FF4D8D),
                                        Color(0x14FF75A0),
                                        Colors.transparent,
                                      ],
                                      stops: [0.0, 0.58, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                              if (_lastCapturedScribbleBytes != null ||
                                  _strokes.isNotEmpty ||
                                  _currentPoints.isNotEmpty) ...[
                                Positioned.fill(
                                  child: _lastCapturedScribbleBytes != null
                                      ? Image.memory(
                                          _lastCapturedScribbleBytes!,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                        )
                                      : ClipRRect(
                                          borderRadius: BorderRadius.circular(27),
                                          child: Container(
                                            color: _canvasBgColor,
                                            child: CustomPaint(
                                              size: const Size(200, 200),
                                              painter: _ScribblePainter(
                                                strokes: _strokes,
                                                activeStroke: _currentPoints.isNotEmpty
                                                    ? _DrawingStroke(
                                                        points: _currentPoints,
                                                        color: _penColor,
                                                        width: _penSize,
                                                      )
                                                    : null,
                                              ),
                                            ),
                                          ),
                                        ),
                                ),
                              ] else ...[
                                // Empty state: Clean rose-glass canvas with subtle 3-layer heart & "Scribble?"
                                const Positioned.fill(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Opacity(
                                        opacity: 0.45,
                                        child: AestheticHeartBadge(size: 44),
                                      ),
                                      SizedBox(height: 8),
                                      Text(
                                        'Scribble?',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Color(0xD9FFE5EC),
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  ],
);
  }

  Widget _buildSendScribbleButton(double canvasWidth) {
    final ready = _strokes.isNotEmpty;
    return AnimatedBuilder(
      animation: _glowAnimation,
      builder: (context, child) => BouncingButton(
        onTap: _isSendingScribble ? () {} : () => _sendScribble(canvasWidth),
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 250),
          opacity: ready ? 1 : 0.6,
          child: Container(
            width: double.infinity,
            height: 56,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [_kPink, _kPinkSoft, _kViolet],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: Colors.white.withOpacity(0.35)),
              boxShadow: [
                BoxShadow(
                  color: _kPink
                      .withOpacity(ready ? _glowAnimation.value * 0.75 : 0.2),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: child,
          ),
        ),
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
            borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
            border: Border.all(color: Colors.white.withOpacity(0.2), width: 1),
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
                  children: [
                    Expanded(
                      child: Text(
                        'Add Widgets to Home Screen',
                        style: GoogleFonts.poppins(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
                  physics: const BouncingScrollPhysics(),
                  children: [
                    _buildGuideStep(
                      stepNumber: '1',
                      title: 'Long Press on Home Screen',
                      description:
                          'Find an empty area on your home screen and touch & hold until apps begin to jiggle (iOS) or the options menu appears (Android).',
                    ),
                    const SizedBox(height: 14),
                    _buildGuideStep(
                      stepNumber: '2',
                      title: 'Tap "+" or "Widgets"',
                      description:
                          'On iPhone, tap the "+" in the top-left corner. On Android, tap the "Widgets" option.',
                    ),
                    const SizedBox(height: 14),
                    _buildGuideStep(
                      stepNumber: '3',
                      title: 'Search "Love Plus"',
                      description:
                          'Scroll through the widget gallery or search "Love Plus" to find the Status & Distance and ScribblePlus widgets.',
                    ),
                    const SizedBox(height: 14),
                    _buildGuideStep(
                      stepNumber: '4',
                      title: 'Choose Size & Add',
                      description:
                          'Select your preferred widget size and place it on your home or lock screen.',
                    ),
                    const SizedBox(height: 24),
                    BouncingButton(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        width: double.infinity,
                        height: 50,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [_kPink, _kPinkSoft],
                          ),
                          borderRadius: BorderRadius.circular(25),
                          boxShadow: [
                            BoxShadow(
                              color: _kPink.withOpacity(0.4),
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
              gradient: const LinearGradient(colors: [_kPink, _kPinkSoft]),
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
                  style:
                      GoogleFonts.poppins(color: Colors.white60, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════
//  COLOR PALETTE BOTTOM SHEET
// ═══════════════════════════════════════════════
class _ColorPaletteSheet extends StatefulWidget {
  final String title;
  final Color initialColor;

  const _ColorPaletteSheet({required this.title, required this.initialColor});

  @override
  State<_ColorPaletteSheet> createState() => _ColorPaletteSheetState();
}

class _ColorPaletteSheetState extends State<_ColorPaletteSheet> {
  late Color _current;
  late HSVColor _hsv;
  late final TextEditingController _hexController;

  static const List<Color> _neon = [
    Color(0xFFFF10F0),
    Color(0xFFB026FF),
    Color(0xFF7DF9FF),
    Color(0xFF00F5D4),
    Color(0xFF39FF14),
    Color(0xFFFFE600),
    Color(0xFFFFD700),
    Color(0xFFFF6B00),
  ];

  static const List<Color> _romance = [
    Color(0xFFFF7597),
    Color(0xFFFFC1CC),
    Color(0xFFFFB3C6),
    Color(0xFFE295B4),
    Color(0xFFF43F5E),
    Color(0xFFFF2A6D),
    Color(0xFFC9184A),
    Color(0xFF3D1F2B),
  ];

  static const List<Color> _neutrals = [
    Color(0xFFFFFFFF),
    Color(0xFFFFF5E1),
    Color(0xFFFFE4EC),
    Color(0xFFB8B8C8),
    Color(0xFF4A4458),
    Color(0xFF2D1B3D),
    Color(0xFF1A0A2E),
    Color(0xFF0D0D1A),
  ];

  static final List<Color> _spectrum = () {
    const hues = [350.0, 15.0, 42.0, 140.0, 172.0, 205.0, 262.0, 300.0];
    const lightness = [0.85, 0.7, 0.55, 0.4, 0.25];
    return [
      for (final l in lightness)
        for (final h in hues) HSLColor.fromAHSL(1, h, 0.85, l).toColor(),
    ];
  }();

  @override
  void initState() {
    super.initState();
    _current = widget.initialColor.withAlpha(255);
    _hsv = HSVColor.fromColor(_current);
    _hexController = TextEditingController(text: _hexOf(_current).substring(1));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _setColor(Color c) {
    setState(() {
      _current = c;
      _hsv = HSVColor.fromColor(c);
      _hexController.text = _hexOf(c).substring(1);
    });
    HapticFeedback.selectionClick();
  }

  void _setHsv(HSVColor h) {
    setState(() {
      _hsv = h;
      _current = h.toColor();
      _hexController.text = _hexOf(_current).substring(1);
    });
  }

  void _onHexChanged(String value) {
    final clean = value.replaceAll('#', '').trim();
    if (clean.length != 6) return;
    final parsed = int.tryParse(clean, radix: 16);
    if (parsed == null) return;
    setState(() {
      _current = Color(0xFF000000 | parsed);
      _hsv = HSVColor.fromColor(_current);
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.86),
        decoration: BoxDecoration(
          color: const Color(0xFF140D22).withOpacity(0.97),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
          border: Border(
            top: BorderSide(color: Colors.white.withOpacity(0.2)),
          ),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 10, 10, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: GoogleFonts.poppins(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 6, 22, 16),
                physics: const BouncingScrollPhysics(),
                children: [
                  _buildPreviewRow(),
                  const SizedBox(height: 20),
                  _label('Hue'),
                  _gradientSlider(
                    colors: [
                      for (double h = 0; h <= 360; h += 60)
                        HSVColor.fromAHSV(1, h, 1, 1).toColor(),
                    ],
                    value: _hsv.hue / 360,
                    onChanged: (v) => _setHsv(_hsv.withHue(v * 360)),
                  ),
                  _label('Saturation'),
                  _gradientSlider(
                    colors: [
                      HSVColor.fromAHSV(1, _hsv.hue, 0, _hsv.value).toColor(),
                      HSVColor.fromAHSV(1, _hsv.hue, 1, _hsv.value).toColor(),
                    ],
                    value: _hsv.saturation,
                    onChanged: (v) => _setHsv(_hsv.withSaturation(v)),
                  ),
                  _label('Brightness'),
                  _gradientSlider(
                    colors: [
                      Colors.black,
                      HSVColor.fromAHSV(1, _hsv.hue, _hsv.saturation, 1)
                          .toColor(),
                    ],
                    value: _hsv.value,
                    onChanged: (v) => _setHsv(_hsv.withValue(v)),
                  ),
                  const SizedBox(height: 18),
                  _swatchSection('Neon Accents', _neon),
                  _swatchSection('Romance', _romance),
                  _swatchSection('Full Spectrum', _spectrum),
                  _swatchSection('Neutrals & Night', _neutrals),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 12),
                child: BouncingButton(
                  onTap: () => Navigator.pop(context, _current),
                  child: Container(
                    height: 54,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [_kPink, _kPinkSoft],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: _kPink.withOpacity(0.4),
                          blurRadius: 16,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: _current,
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 2),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'Use This Color',
                          style: GoogleFonts.poppins(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewRow() {
    return Row(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: _current,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withOpacity(0.4), width: 1.5),
            boxShadow: [
              BoxShadow(color: _current.withOpacity(0.5), blurRadius: 18),
            ],
          ),
          child: Align(
            alignment: Alignment.bottomRight,
            child: GestureDetector(
              onTap: () => _setColor(widget.initialColor.withAlpha(255)),
              child: Container(
                margin: const EdgeInsets.all(6),
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  color: widget.initialColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('Hex Code', top: 0),
              Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.07),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withOpacity(0.18)),
                ),
                child: Row(
                  children: [
                    Text(
                      '#',
                      style: GoogleFonts.poppins(
                        color: Colors.white54,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: TextField(
                        controller: _hexController,
                        maxLength: 6,
                        cursorColor: _kPinkSoft,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(
                              RegExp('[0-9a-fA-F]')),
                        ],
                        style: GoogleFonts.poppins(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.5,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          counterText: '',
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: _onHexChanged,
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        Clipboard.setData(
                            ClipboardData(text: _hexOf(_current)));
                        HapticFeedback.lightImpact();
                      },
                      child: const Padding(
                        padding: EdgeInsets.all(6),
                        child: Icon(CupertinoIcons.doc_on_doc,
                            color: Colors.white54, size: 16),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _label(String text, {double top = 10}) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 6),
      child: Text(
        text.toUpperCase(),
        style: GoogleFonts.poppins(
          color: Colors.white54,
          fontSize: 10.5,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.1,
        ),
      ),
    );
  }

  Widget _gradientSlider({
    required List<Color> colors,
    required double value,
    required ValueChanged<double> onChanged,
  }) {
    return SizedBox(
      height: 36,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            height: 14,
            margin: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              gradient: LinearGradient(colors: colors),
              border: Border.all(color: Colors.white.withOpacity(0.2)),
            ),
          ),
          SliderTheme(
            data: SliderThemeData(
              trackHeight: 14,
              activeTrackColor: Colors.transparent,
              inactiveTrackColor: Colors.transparent,
              thumbColor: Colors.white,
              overlayColor: Colors.white.withOpacity(0.15),
              thumbShape:
                  const RoundSliderThumbShape(enabledThumbRadius: 11, elevation: 3),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
            ),
            child: Slider(
              value: value.clamp(0.0, 1.0),
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }

  Widget _swatchSection(String title, List<Color> colors) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(title, top: 0),
          const SizedBox(height: 4),
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 8,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
            ),
            itemCount: colors.length,
            itemBuilder: (context, i) {
              final c = colors[i];
              final selected = c.value == _current.value;
              return GestureDetector(
                onTap: () => _setColor(c),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? Colors.white
                          : Colors.white.withOpacity(0.18),
                      width: selected ? 2.5 : 1,
                    ),
                    boxShadow: selected
                        ? [
                            BoxShadow(
                              color: c.withOpacity(0.6),
                              blurRadius: 12,
                              spreadRadius: 1,
                            ),
                          ]
                        : [],
                  ),
                  child: selected
                      ? Icon(Icons.check_rounded, size: 16, color: _contrastOn(c))
                      : null,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
