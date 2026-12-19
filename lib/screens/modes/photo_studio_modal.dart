import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// OOTD photo editor ("Studio").
/// Layout: full-bleed photo over a live pink aurora, glass buttons on top,
/// a floating glass dock (Filters / Adjust / Crop) and a floating glass
/// tool card above it. Adjust uses round dials plus a scroll ruler.
class PhotoStudioModal extends StatefulWidget {
  final String imagePath;
  const PhotoStudioModal({Key? key, required this.imagePath}) : super(key: key);

  @override
  State<PhotoStudioModal> createState() => _PhotoStudioModalState();
}

enum _Tool { filters, adjust, crop }

enum _Adjust { brightness, contrast, vignette }

class _PhotoStudioModalState extends State<PhotoStudioModal> {
  final GlobalKey _previewKey = GlobalKey();

  // Glowing pink palette.
  static const Color _pink = Color(0xFFFF2A6D);
  static const Color _pinkHot = Color(0xFFFF3D85);
  static const Color _pinkSoft = Color(0xFFFF85B3);
  static const Color _pinkPale = Color(0xFFFFB6D9);

  double _brightness = 0.0; // -0.5 to 0.5
  double _contrast = 1.0; // 0.5 to 1.5
  double _vignette = 0.0; // 0.0 to 1.0
  String _aspectRatio = 'Original'; // Original (3:4), 1:1, 4:5
  String _filterName = 'Original';

  _Tool _tool = _Tool.filters;
  bool _panelOpen = true;
  _Adjust _adjust = _Adjust.brightness;
  bool _comparing = false;
  bool _exporting = false;

  final Map<String, List<double>> _filters = {
    'Original': [
      1,0,0,0,0,
      0,1,0,0,0,
      0,0,1,0,0,
      0,0,0,1,0,
    ],
    'Warm Rosé': [
      1.1, 0, 0, 0, 10,
      0, 0.9, 0, 0, 5,
      0, 0, 0.8, 0, 0,
      0, 0, 0, 1, 0,
    ],
    'Golden Hour': [
      1.1, 0, 0, 0, 20,
      0, 1.0, 0, 0, 10,
      0, 0, 0.7, 0, -10,
      0, 0, 0, 1, 0,
    ],
    'Vintage Film': [
      0.9, 0.2, 0.1, 0, 0,
      0.2, 0.8, 0.1, 0, 0,
      0.1, 0.2, 0.7, 0, 0,
      0, 0, 0, 1, 0,
    ],
    'Moody Noir': [
      0.33, 0.33, 0.33, 0, -20,
      0.33, 0.33, 0.33, 0, -20,
      0.33, 0.33, 0.33, 0, -20,
      0, 0, 0, 1, 0,
    ],
    'Ethereal Glow': [
      1.2, 0.1, 0.1, 0, 10,
      0.1, 1.1, 0.2, 0, 15,
      0.1, 0.1, 1.2, 0, 20,
      0, 0, 0, 1, 0,
    ],
    'Cyber Bloom': [
      1.3, 0, 0, 0, 10,
      0, 0.8, 0.3, 0, 0,
      0, 0.2, 1.4, 0, 20,
      0, 0, 0, 1, 0,
    ],
  };

  List<double> _getColorMatrix() {
    double b = _brightness * 255.0;
    double c = _contrast;
    double t = (1.0 - c) * 255.0 / 2.0;

    return [
      c, 0, 0, 0, b + t,
      0, c, 0, 0, b + t,
      0, 0, c, 0, b + t,
      0, 0, 0, 1, 0,
    ];
  }

  bool get _hasEdits =>
      _brightness != 0.0 ||
      _contrast != 1.0 ||
      _vignette != 0.0 ||
      _aspectRatio != 'Original' ||
      _filterName != 'Original';

  // ---- Adjust values shown as whole numbers (-100..100 or 0..100) ----

  int _units(_Adjust a) {
    switch (a) {
      case _Adjust.brightness:
        return (_brightness * 200).round();
      case _Adjust.contrast:
        return ((_contrast - 1.0) * 200).round();
      case _Adjust.vignette:
        return (_vignette * 100).round();
    }
  }

  void _setUnits(_Adjust a, double units) {
    switch (a) {
      case _Adjust.brightness:
        _brightness = (units.clamp(-100.0, 100.0)) / 200.0;
        break;
      case _Adjust.contrast:
        _contrast = 1.0 + (units.clamp(-100.0, 100.0)) / 200.0;
        break;
      case _Adjust.vignette:
        _vignette = (units.clamp(0.0, 100.0)) / 100.0;
        break;
    }
  }

  bool _isBipolar(_Adjust a) => a != _Adjust.vignette;

  void _resetAll() {
    HapticFeedback.mediumImpact();
    setState(() {
      _brightness = 0.0;
      _contrast = 1.0;
      _vignette = 0.0;
      _aspectRatio = 'Original';
      _filterName = 'Original';
    });
  }

  void _selectTool(_Tool t) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_tool == t) {
        _panelOpen = !_panelOpen; // tap the active tool again to hide the card
      } else {
        _tool = t;
        _panelOpen = true;
      }
    });
  }

  Future<void> _exportAndReturn() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _comparing = false;
    });
    // Let the frame without the compare state paint first.
    await WidgetsBinding.instance.endOfFrame;
    try {
      RenderRepaintBoundary boundary = _previewKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      // Pick a pixel ratio that gives a high-resolution export (~2160 px wide).
      final previewWidth = boundary.size.width > 0 ? boundary.size.width : MediaQuery.of(context).size.width;
      const targetWidth = 2160.0;
      final clampedRatio = (targetWidth / previewWidth).clamp(2.0, 6.0); // avoid OOM
      ui.Image image = await boundary.toImage(pixelRatio: clampedRatio);
      ByteData? byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData != null) {
        Uint8List pngBytes = byteData.buffer.asUint8List();
        if (mounted) Navigator.pop(context, pngBytes);
      } else {
        if (mounted) Navigator.pop(context, null);
      }
    } catch (e) {
      if (mounted) Navigator.pop(context, null);
    }
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final double ar = _aspectRatio == '1:1'
        ? 1.0
        : _aspectRatio == '4:5'
            ? 0.8
            : 3 / 4;
    final media = MediaQuery.of(context);
    final double bottomInset = media.padding.bottom;
    final double dockBottom = bottomInset + 14;
    const double dockHeight = 72;

    return Scaffold(
      backgroundColor: const Color(0xFF1A0E1C),
      body: Stack(
        children: [
          const Positioned.fill(child: _StudioAurora()),

          // Photo: full width, centred in the space above the dock.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: dockBottom + dockHeight * 0.5,
            child: Center(
              child: GestureDetector(
                onLongPressStart: (_) => setState(() => _comparing = true),
                onLongPressEnd: (_) => setState(() => _comparing = false),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(color: _pink.withOpacity(0.28), blurRadius: 40, spreadRadius: -6),
                    ],
                  ),
                  child: RepaintBoundary(
                    key: _previewKey,
                    child: AspectRatio(
                      aspectRatio: ar,
                      child: _buildPhoto(),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Soft scrims so the glass controls read on any photo.
          IgnorePointer(
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                height: media.padding.top + 110,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [const Color(0xFF1A0818).withOpacity(0.70), const Color(0x001A0818)],
                  ),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                height: 320 + bottomInset,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [const Color(0xFF1A0818).withOpacity(0.85), const Color(0x001A0818)],
                  ),
                ),
              ),
            ),
          ),

          // Top bar.
          Positioned(
            top: media.padding.top + 8,
            left: 16,
            right: 16,
            child: _buildTopBar(),
          ),

          // "Original" badge while comparing.
          if (_comparing)
            Positioned(
              top: media.padding.top + 70,
              left: 0,
              right: 0,
              child: Center(
                child: _glass(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                  child: Text('ORIGINAL', style: _caps(color: Colors.white)),
                ),
              ),
            ),

          // Floating tool card.
          Positioned(
            left: 14,
            right: 14,
            bottom: dockBottom + dockHeight + 12,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero).animate(anim),
                  child: child,
                ),
              ),
              child: _panelOpen
                  ? KeyedSubtree(key: ValueKey(_tool), child: _buildToolCard())
                  : const SizedBox.shrink(key: ValueKey('closed')),
            ),
          ),

          // Floating dock.
          Positioned(
            left: 0,
            right: 0,
            bottom: dockBottom,
            child: Center(child: _buildDock(dockHeight)),
          ),
        ],
      ),
    );
  }

  Widget _buildPhoto() {
    final showEdits = !_comparing;
    return Stack(
      fit: StackFit.expand,
      children: [
        ColorFiltered(
          colorFilter: ColorFilter.matrix(showEdits ? _getColorMatrix() : _filters['Original']!),
          child: ColorFiltered(
            colorFilter: ColorFilter.matrix(showEdits ? _filters[_filterName]! : _filters['Original']!),
            child: Image.file(
              File(widget.imagePath),
              fit: BoxFit.cover,
            ),
          ),
        ),
        if (showEdits && _vignette > 0)
          Container(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                colors: [Colors.transparent, Colors.black.withOpacity(_vignette)],
                stops: const [0.4, 1.0],
                radius: 0.8,
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------- top bar

  Widget _buildTopBar() {
    return Row(
      children: [
        _circleButton(
          icon: Icons.arrow_back_ios_new_rounded,
          onTap: () => Navigator.maybePop(context),
          tooltip: 'Back',
        ),
        const Spacer(),
        _circleButton(
          icon: Icons.restart_alt_rounded,
          onTap: _hasEdits ? _resetAll : null,
          tooltip: 'Reset',
        ),
        const SizedBox(width: 10),
        // Hold to compare with the untouched photo.
        GestureDetector(
          onTapDown: (_) {
            HapticFeedback.selectionClick();
            setState(() => _comparing = true);
          },
          onTapUp: (_) => setState(() => _comparing = false),
          onTapCancel: () => setState(() => _comparing = false),
          child: _circleButton(
            icon: Icons.compare_rounded,
            active: _comparing,
            tooltip: 'Hold to compare',
          ),
        ),
        const Spacer(),
        GestureDetector(
          onTap: _exportAndReturn,
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(21),
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [_pinkSoft, _pinkHot, _pink],
              ),
              boxShadow: [
                BoxShadow(color: _pinkHot.withOpacity(0.55), blurRadius: 20, offset: const Offset(0, 6)),
              ],
            ),
            child: _exporting
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : Text('Done', style: GoogleFonts.outfit(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
          ),
        ),
      ],
    );
  }

  Widget _circleButton({required IconData icon, VoidCallback? onTap, bool active = false, String? tooltip}) {
    final enabled = onTap != null || active || tooltip == 'Hold to compare';
    final btn = _glass(
      radius: 21,
      tint: active ? _pinkHot : _pinkSoft,
      glow: active,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Icon(icon, size: 18, color: Colors.white.withOpacity(enabled ? 0.95 : 0.35)),
      ),
    );
    return Semantics(
      button: true,
      label: tooltip,
      child: onTap == null ? btn : GestureDetector(onTap: onTap, child: btn),
    );
  }

  // ---------------------------------------------------------------- dock

  Widget _buildDock(double height) {
    Widget item(_Tool t, IconData icon, String label) {
      final sel = _tool == t && _panelOpen;
      return GestureDetector(
        onTap: () => _selectTool(t),
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
          width: 78,
          height: height - 16,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: sel
                ? const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [_pinkHot, _pink],
                  )
                : null,
            boxShadow: sel
                ? [BoxShadow(color: _pinkHot.withOpacity(0.6), blurRadius: 20, offset: const Offset(0, 6))]
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 20, color: Colors.white.withOpacity(sel ? 1 : 0.62)),
              const SizedBox(height: 3),
              Text(
                label,
                style: GoogleFonts.outfit(
                  fontSize: 11,
                  fontWeight: sel ? FontWeight.w600 : FontWeight.w500,
                  color: Colors.white.withOpacity(sel ? 1 : 0.62),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _glass(
      radius: 34,
      padding: const EdgeInsets.all(8),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item(_Tool.filters, Icons.auto_awesome_rounded, 'Filters'),
          const SizedBox(width: 6),
          item(_Tool.adjust, Icons.tune_rounded, 'Adjust'),
          const SizedBox(width: 6),
          item(_Tool.crop, Icons.crop_rounded, 'Crop'),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- tool card

  Widget _buildToolCard() {
    switch (_tool) {
      case _Tool.filters:
        return _buildFiltersCard();
      case _Tool.adjust:
        return _buildAdjustCard();
      case _Tool.crop:
        return _buildCropCard();
    }
  }

  Widget _cardHeader(String title, String trailing) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: Row(
        children: [
          Text(title, style: _caps()),
          const Spacer(),
          Text(trailing, style: _caps(color: _pinkSoft)),
        ],
      ),
    );
  }

  Widget _buildFiltersCard() {
    return _glass(
      radius: 26,
      padding: const EdgeInsets.only(top: 16, bottom: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _cardHeader('Filters', _filterName),
          SizedBox(
            height: 86,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              itemCount: _filters.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) {
                final name = _filters.keys.elementAt(i);
                final sel = name == _filterName;
                return GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _filterName = name);
                  },
                  child: SizedBox(
                    width: 60,
                    child: Column(
                      children: [
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: 58,
                          height: 58,
                          padding: EdgeInsets.all(sel ? 2.2 : 0),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            gradient: sel
                                ? const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [_pinkPale, _pinkHot, _pink],
                                  )
                                : null,
                            border: sel ? null : Border.all(color: Colors.white.withOpacity(0.14)),
                            boxShadow: sel
                                ? [BoxShadow(color: _pinkHot.withOpacity(0.65), blurRadius: 16)]
                                : null,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(sel ? 13.5 : 15),
                            child: Opacity(
                              opacity: sel ? 1 : 0.82,
                              child: ColorFiltered(
                                colorFilter: ColorFilter.matrix(_filters[name]!),
                                child: Image.file(
                                  File(widget.imagePath),
                                  fit: BoxFit.cover,
                                  cacheWidth: 180,
                                  gaplessPlayback: true,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 10.5,
                            fontWeight: sel ? FontWeight.w600 : FontWeight.w400,
                            color: sel ? _pinkSoft : Colors.white.withOpacity(0.62),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAdjustCard() {
    final units = _units(_adjust);
    final bipolar = _isBipolar(_adjust);
    final label = bipolar && units > 0 ? '+$units' : '$units';

    Widget dial(_Adjust a, IconData icon, String name) {
      final sel = a == _adjust;
      final u = _units(a);
      return GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() => _adjust = a);
        },
        // Double-tap a dial to reset just that value.
        onDoubleTap: () {
          HapticFeedback.lightImpact();
          setState(() => _setUnits(a, 0));
        },
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 84,
          child: Column(
            children: [
              SizedBox(
                width: 56,
                height: 56,
                child: CustomPaint(
                  painter: _DialPainter(
                    fraction: u / 100.0,
                    selected: sel,
                    color: _pinkHot,
                  ),
                  child: Center(
                    child: Icon(icon, size: 20, color: Colors.white.withOpacity(sel ? 1 : 0.65)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(name, style: _caps(color: sel ? _pinkSoft : null)),
            ],
          ),
        ),
      );
    }

    return _glass(
      radius: 26,
      padding: const EdgeInsets.only(top: 18, bottom: 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              dial(_Adjust.brightness, Icons.wb_sunny_rounded, 'Bright'),
              dial(_Adjust.contrast, Icons.tonality_rounded, 'Contrast'),
              dial(_Adjust.vignette, Icons.blur_circular_rounded, 'Vignette'),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            label,
            style: GoogleFonts.outfit(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: Colors.white,
              shadows: [Shadow(color: _pinkHot.withOpacity(units == 0 ? 0 : 0.8), blurRadius: 14)],
            ),
          ),
          const SizedBox(height: 4),
          _ScrollRuler(
            key: ValueKey(_adjust),
            value: units.toDouble(),
            min: bipolar ? -100 : 0,
            max: 100,
            color: _pinkHot,
            onChanged: (v) => setState(() => _setUnits(_adjust, v)),
          ),
        ],
      ),
    );
  }

  Widget _buildCropCard() {
    const options = [
      ['Original', '3:4', 0.75],
      ['1:1', 'Square', 1.0],
      ['4:5', 'Portrait', 0.8],
    ];
    return _glass(
      radius: 26,
      padding: const EdgeInsets.fromLTRB(14, 16, 14, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(children: [Text('Crop', style: _caps()), const Spacer()]),
          ),
          const SizedBox(height: 12),
          Row(
            children: options.map((o) {
              final key = o[0] as String;
              final sub = o[1] as String;
              final ratio = o[2] as double;
              final sel = _aspectRatio == key;
              return Expanded(
                child: GestureDetector(
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _aspectRatio = key);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      color: sel ? _pinkHot.withOpacity(0.22) : Colors.white.withOpacity(0.05),
                      border: Border.all(
                        color: sel ? _pinkHot.withOpacity(0.85) : Colors.white.withOpacity(0.10),
                        width: sel ? 1.4 : 1,
                      ),
                      boxShadow: sel ? [BoxShadow(color: _pinkHot.withOpacity(0.35), blurRadius: 16)] : null,
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 34,
                          child: Center(
                            child: Container(
                              width: 34 * ratio,
                              height: 34,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: sel ? Colors.white : Colors.white.withOpacity(0.55),
                                  width: 1.6,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          key,
                          style: GoogleFonts.outfit(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: sel ? Colors.white : Colors.white.withOpacity(0.7),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(sub, style: _caps(color: sel ? _pinkSoft : null, size: 9.5)),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- helpers

  TextStyle _caps({Color? color, double size = 10.5}) => GoogleFonts.outfit(
        fontSize: size,
        letterSpacing: 2.2,
        fontWeight: FontWeight.w600,
        color: color ?? Colors.white.withOpacity(0.6),
      );

  /// Frosted pink glass with a sheen and a thin glowing edge.
  Widget _glass({
    required Widget child,
    double radius = 24,
    EdgeInsetsGeometry padding = EdgeInsets.zero,
    Color tint = _pinkSoft,
    bool glow = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white.withOpacity(0.36), Colors.white.withOpacity(0.06), tint.withOpacity(0.36)],
        ),
        boxShadow: [
          BoxShadow(color: (glow ? _pinkHot : tint).withOpacity(glow ? 0.5 : 0.12), blurRadius: glow ? 18 : 26, offset: const Offset(0, 8)),
          BoxShadow(color: const Color(0xFF12040E).withOpacity(0.30), blurRadius: 16, offset: const Offset(0, 6)),
        ],
      ),
      padding: const EdgeInsets.all(1),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius - 1),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(tint.withOpacity(glow ? 0.35 : 0.20), const Color(0x592A0F26)),
                  const Color(0x732A0F26),
                  Color.alphaBlend(tint.withOpacity(0.08), const Color(0x8C200A1E)),
                ],
                stops: const [0.0, 0.55, 1.0],
              ),
            ),
            child: DecoratedBox(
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
}

// ==================================================================== dial

class _DialPainter extends CustomPainter {
  _DialPainter({required this.fraction, required this.selected, required this.color});

  final double fraction; // -1..1
  final bool selected;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 2.5;

    // Body.
    canvas.drawCircle(
      center,
      r,
      Paint()..color = selected ? color.withOpacity(0.22) : Colors.white.withOpacity(0.06),
    );
    // Track.
    canvas.drawCircle(
      center,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = selected ? color.withOpacity(0.45) : Colors.white.withOpacity(0.16),
    );

    if (fraction.abs() < 0.005) return;
    final rect = Rect.fromCircle(center: center, radius: r);
    final sweep = 2 * math.pi * fraction.clamp(-1.0, 1.0);
    // Glow then crisp arc.
    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..color = color.withOpacity(0.7)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawArc(
      rect,
      -math.pi / 2,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: 2 * math.pi,
          colors: const [Color(0xFFFFB6D9), Color(0xFFFF3D85), Color(0xFFFFB6D9)],
          transform: const GradientRotation(-math.pi / 2),
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _DialPainter old) =>
      old.fraction != fraction || old.selected != selected || old.color != color;
}

// ==================================================================== ruler

/// Horizontal scroll ruler: drag left/right to change the value.
/// One small tick = 2 units, a tall tick every 10. Snaps to 0 with a tap
/// of haptics, and ticks lightly every 10.
class _ScrollRuler extends StatefulWidget {
  const _ScrollRuler({
    Key? key,
    required this.value,
    required this.min,
    required this.max,
    required this.color,
    required this.onChanged,
  }) : super(key: key);

  final double value;
  final double min;
  final double max;
  final Color color;
  final ValueChanged<double> onChanged;

  @override
  State<_ScrollRuler> createState() => _ScrollRulerState();
}

class _ScrollRulerState extends State<_ScrollRuler> {
  static const double _pxPerUnit = 4.0; // 2 units per 8 px tick
  late double _raw = widget.value;

  @override
  void didUpdateWidget(covariant _ScrollRuler oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.value - _raw.roundToDouble()).abs() >= 1) _raw = widget.value;
  }

  void _drag(double dx) {
    final before = _raw.round();
    _raw = (_raw - dx / _pxPerUnit).clamp(widget.min, widget.max);
    var v = _raw.roundToDouble();
    // Gentle snap around 0.
    if (v.abs() <= 2 && widget.min < 0) v = 0;
    final after = v.round();
    if (after != before) {
      if (after == 0 || after == widget.min || after == widget.max) {
        HapticFeedback.mediumImpact();
      } else if (after ~/ 10 != before ~/ 10) {
        HapticFeedback.selectionClick();
      }
    }
    widget.onChanged(v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragUpdate: (d) => _drag(d.delta.dx),
      onHorizontalDragEnd: (_) => _raw = widget.value,
      onDoubleTap: () {
        HapticFeedback.lightImpact();
        _raw = 0;
        widget.onChanged(0);
      },
      child: SizedBox(
        height: 44,
        width: double.infinity,
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
            stops: [0.0, 0.22, 0.78, 1.0],
          ).createShader(rect),
          child: CustomPaint(
            painter: _RulerPainter(
              value: widget.value,
              min: widget.min,
              max: widget.max,
              pxPerUnit: _pxPerUnit,
              color: widget.color,
            ),
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.value,
    required this.min,
    required this.max,
    required this.pxPerUnit,
    required this.color,
  });

  final double value, min, max, pxPerUnit;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final midY = size.height / 2;
    final minor = Paint()
      ..color = Colors.white.withOpacity(0.38)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final major = Paint()
      ..color = Colors.white.withOpacity(0.8)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final filled = Paint()
      ..color = color.withOpacity(0.9)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;

    for (int u = min.toInt(); u <= max.toInt(); u += 2) {
      final x = cx + (u - value) * pxPerUnit;
      if (x < -10 || x > size.width + 10) continue;
      final isMajor = u % 10 == 0;
      final h = isMajor ? 22.0 : 12.0;
      // Ticks between the neutral point and the value glow pink.
      final origin = min < 0 ? 0.0 : min;
      final inRange = (u >= math.min(origin, value) && u <= math.max(origin, value)) && value != origin;
      canvas.drawLine(
        Offset(x, midY - h / 2),
        Offset(x, midY + h / 2),
        inRange ? filled : (isMajor ? major : minor),
      );
    }

    // Centre indicator with glow.
    canvas.drawLine(
      Offset(cx, midY - 17),
      Offset(cx, midY + 17),
      Paint()
        ..color = color.withOpacity(0.8)
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawLine(
      Offset(cx, midY - 17),
      Offset(cx, midY + 17),
      Paint()
        ..color = color
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RulerPainter old) =>
      old.value != value || old.min != min || old.max != max || old.color != color;
}

// ==================================================================== aurora

/// Live, slowly drifting blurry pink aurora (same look as Settings).
/// Soft radial blobs on one canvas, no per-frame blur filters.
/// Freezes when the system asks for reduced motion.
class _StudioAurora extends StatefulWidget {
  const _StudioAurora();

  @override
  State<_StudioAurora> createState() => _StudioAuroraState();
}

class _StudioAuroraState extends State<_StudioAurora> with SingleTickerProviderStateMixin {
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
        painter: _StudioAuroraPainter(_controller),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class _StudioAuroraBlob {
  final Color color;
  final Offset anchor;
  final Offset drift;
  final double radius;
  final double phase;

  const _StudioAuroraBlob(this.color, this.anchor, this.drift, this.radius, this.phase);
}

class _StudioAuroraPainter extends CustomPainter {
  _StudioAuroraPainter(this.animation) : super(repaint: animation);

  final Animation<double> animation;

  static const List<_StudioAuroraBlob> _blobs = [
    _StudioAuroraBlob(Color(0xFFFF3D85), Offset(0.10, 0.08), Offset(0.22, 0.10), 0.48, 0.0),
    _StudioAuroraBlob(Color(0xFFFF7EB0), Offset(0.90, 0.26), Offset(0.16, 0.14), 0.42, 1.7),
    _StudioAuroraBlob(Color(0xFFE0307A), Offset(0.25, 0.62), Offset(0.22, 0.12), 0.46, 3.1),
    _StudioAuroraBlob(Color(0xFFFF2A6D), Offset(0.72, 0.90), Offset(0.18, 0.08), 0.40, 4.4),
    _StudioAuroraBlob(Color(0xFFFFA3C4), Offset(0.98, 0.60), Offset(0.10, 0.14), 0.30, 5.2),
  ];

  @override
  void paint(Canvas canvas, Size size) {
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
        size.width * (b.anchor.dx + b.drift.dx * math.sin(t + b.phase)),
        size.height * (b.anchor.dy + b.drift.dy * math.cos(t + b.phase * 0.7)),
      );
      final r = longest * b.radius * (0.92 + 0.08 * math.sin(t + b.phase));
      final rect = Rect.fromCircle(center: center, radius: r);
      canvas.drawCircle(
        center,
        r,
        Paint()
          ..blendMode = BlendMode.screen
          ..shader = RadialGradient(
            colors: [b.color.withOpacity(0.62), b.color.withOpacity(0.24), b.color.withOpacity(0.0)],
            stops: const [0.0, 0.45, 1.0],
          ).createShader(rect),
      );
    }
    canvas.drawRect(base, Paint()..color = const Color(0x33140A18));
  }

  @override
  bool shouldRepaint(covariant _StudioAuroraPainter oldDelegate) => false;
}
