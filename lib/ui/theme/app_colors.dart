import 'package:flutter/material.dart';

/// Design tokens and semantic colors for Indoor Navigation & SLAM.
/// Dark Graphite Theme: Deep slate/graphite canvas, dark surfaces,
/// warm off-white typography, and restrained emerald/teal accents.
class AppColors {
  // Dark Graphite & Deep Slate Base Palette
  static const Color bgCanvas = Color(0xFF0E1318); // Dark graphite base canvas
  static const Color bgDark = Color(0xFF0E1318); // Base background token
  static const Color surfaceDark = Color(0xFF141D26); // Deep slate card/container surface
  static const Color surfaceElevated = Color(0xFF1C2532); // Raised cards / dialogs / sheets
  static const Color surfaceHighlight = Color(0xFF222F3E); // Interactive container highlight
  static const Color borderSubtle = Color(0xFF1E293B); // Slate 800 structural borders
  static const Color borderMedium = Color(0xFF263342); // Focused / emphasized borders

  // Restrained Emerald & Teal Accents
  static const Color emerald = Color(0xFF10B981); // Primary action & guidance (Emerald 500)
  static const Color emeraldDark = Color(0xFF059669); // Deep emerald (Emerald 600)
  static const Color emeraldLight = Color(0xFF34D399); // Bright emerald (Emerald 400)
  static const Color teal = Color(0xFF0D9488); // Secondary telemetry accent (Teal 600)
  static const Color tealDark = Color(0xFF0F766E); // Deep teal (Teal 700)
  static const Color cyanAccent = Color(0xFF00E5FF); // Highlight cyan telemetry tint

  // Semantic Alert & Status
  static const Color warningAmber = Color(0xFFF59E0B); // Amber 500 non-blocking notice / calibration
  static const Color coralOrange = Color(0xFFF97316); // Orange 500 high-priority status change
  static const Color errorRed = Color(0xFFEF4444); // Red 500 tracking lost / wrong path

  // High-Contrast Warm Typography
  static const Color textPrimary = Color(0xFFF8FAFC); // Slate 50 crisp warm white primary text
  static const Color textSecondary = Color(0xFF94A3B8); // Slate 400 body and description text
  static const Color textMuted = Color(0xFF64748B); // Slate 500 captions and placeholders

  // Gradients (Subtle and restrained for dark theme)
  static const LinearGradient emeraldGradient = LinearGradient(
    colors: [Color(0xFF059669), Color(0xFF0D9488)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient subtleGlow = LinearGradient(
    colors: [Color(0x2210B981), Color(0x100D9488)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // Legacy compatibility tokens
  static const Color primary = emerald;
  static const Color primaryDark = emeraldDark;
  static const Color primaryLight = Color(0xFF064E3B);
  static const Color accent = teal;

  static const Color background = bgDark;
  static const Color surface = surfaceDark;
  static const Color divider = borderSubtle;

  // Map elements (Dark Blueprint & 3D Foundation)
  static const Color mapBackground = Color(0xFF0E1318); // Dark canvas
  static const Color mapGridLines = Color(0xFF1E293B); // Subtle metric grid
  static const Color wallColor = Color(0xFF151D28); // Shaded architectural walls
  static const Color wallOutline = Color(0xFF263342); // Structural wall edge
  static const Color corridorFloor = Color(0xFF1C2532); // Deep slate walkable pathway
  static const Color doorColor = Color(0xFF64748B); // Slate door openings
  static const Color doorArc = Color(0xFF475569); // Subtle door swing arcs

  // Navigation path & markers
  static const Color routeLine = Color(0xFF10B981); // Bright emerald route core
  static const Color routeLineHalo = Color(0x4006B6D4); // Luminescent cyan glow
  static const Color startMarker = Color(0xFF10B981); // Start flag
  static const Color destinationMarker = Color(0xFFF43F5E); // Rose 500 goal pin
  static const Color robotMarker = Color(0xFF00E5FF); // Cyan navigation chevron
  static const Color robotHeadingCone = Color(0x3000E5FF); // Translucent FOV sweep
  static const Color lidarRayColor = Color(0x4000E5FF); // Light radar overlay

  // Status badges
  static const Color statusDemo = warningAmber;
  static const Color statusRobot = emerald;
  static const Color statusError = errorRed;
}
