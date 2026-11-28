import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Empty state for the OOTD screen (nobody has posted yet today).
///
/// Shows a "waiting for your partner" header, a rotating cute quote at the
/// bottom, and an always-live animated neon border (pulsing glow + a slowly
/// rotating shimmer) wrapped around the card.
///
/// Neon palette is role based:
///  - BF screen: neon pink  (#FF2E93 / #FF6EC7)
///  - GF screen: neon electric blue (#00D4FF / #2979FF)
///
/// The inner card keeps the app's existing dark glass surface and role-tinted
/// gradient so existing color grading is untouched.
class OotdEmptyState extends StatefulWidget {
  /// True when the current user is the GF.
  final bool isGf;

  /// Existing role accent colour used for the inner (pre-existing) tint.
  final Color roleAccentColor;

  final String partnerDisplayName;

  const OotdEmptyState({
    super.key,
    required this.isGf,
    required this.roleAccentColor,
    required this.partnerDisplayName,
  });

  @override
  State<OotdEmptyState> createState() => _OotdEmptyStateState();
}

class _OotdEmptyStateState extends State<OotdEmptyState>
    with SingleTickerProviderStateMixin {
  static const List<String> _quotes = [
    "Doesn't matter what you wear, you're still my favorite view.",
    "Sweatpants or dressed up—10/10 every single day.",
    "Waiting to see today's fit so I can hype you up.",
    "Whatever you picked today, I already love it.",
    "Your outfit is cute, but your smile is the real accessory.",
    "Plot twist: I'd rate you 11/10 in pajamas too.",
  ];

  late final AnimationController _controller;
  late int _quoteIndex;
  Timer? _quoteTimer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();
    _quoteIndex = math.Random().nextInt(_quotes.length);
    _quoteTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      if (!mounted) return;
      setState(() => _quoteIndex = (_quoteIndex + 1) % _quotes.length);
    });
  }

  @override
  void dispose() {
    _quoteTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // BF -> neon pink, GF -> neon electric blue
    final Color neonA =
        widget.isGf ? const Color(0xFF00D4FF) : const Color(0xFFFF2E93);
    final Color neonB =
        widget.isGf ? const Color(0xFF2979FF) : const Color(0xFFFF6EC7);

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final double t = _controller.value;
          // Smooth 0..1..0 pulse
          final double pulse = 0.5 + 0.5 * math.sin(2 * math.pi * t);
          return Container(
            padding: const EdgeInsets.all(2.2),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(26),
              gradient: SweepGradient(
                colors: [
                  neonA,
                  neonB,
                  neonA.withOpacity(0.30),
                  neonB,
                  neonA,
                ],
                stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
                transform: GradientRotation(2 * math.pi * t),
              ),
              boxShadow: [
                BoxShadow(
                  color: neonA.withOpacity(0.22 + 0.38 * pulse),
                  blurRadius: 14 + 12 * pulse,
                  spreadRadius: 0.5 + 2.0 * pulse,
                ),
                BoxShadow(
                  color: neonB.withOpacity(0.10 + 0.22 * (1 - pulse)),
                  blurRadius: 26,
                  spreadRadius: 1,
                ),
              ],
            ),
            child: child,
          );
        },
        child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF151515).withOpacity(0.92),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              gradient: LinearGradient(
                colors: [
                  Colors.white.withOpacity(0.06),
                  widget.roleAccentColor.withOpacity(0.12),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Column(
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                  child: Column(
                    children: [
                      Text(
                        'Waiting for your partner to upload...',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        "Drop today's fit or nudge them to go first",
                        textAlign: TextAlign.center,
                        style: GoogleFonts.poppins(
                          color: Colors.white60,
                          fontSize: 12.5,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                // Center visual
                SizedBox(
                  height: 280,
                  width: double.infinity,
                  child: Center(
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (context, iconChild) => Transform.scale(
                        scale: 0.94 + 0.08 * _pulseValue,
                        child: iconChild,
                      ),
                      child: Icon(
                        Icons.checkroom,
                        size: 72,
                        color: widget.roleAccentColor.withOpacity(0.85),
                      ),
                    ),
                  ),
                ),
                // Partner footer
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.partnerDisplayName,
                              style: GoogleFonts.poppins(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              'No post yet today',
                              style: GoogleFonts.poppins(
                                fontSize: 14,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                // Quote
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  decoration: BoxDecoration(
                    color: neonA.withOpacity(0.07),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: neonA.withOpacity(0.22)),
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 600),
                    child: Text(
                      '“${_quotes[_quoteIndex]}”',
                      key: ValueKey<int>(_quoteIndex),
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        color: Colors.white.withOpacity(0.88),
                        fontSize: 13,
                        fontStyle: FontStyle.italic,
                        height: 1.4,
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
  }

  double get _pulseValue =>
      0.5 + 0.5 * math.sin(2 * math.pi * _controller.value);
}
