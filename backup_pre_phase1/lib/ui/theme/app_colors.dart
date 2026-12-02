import 'package:flutter/material.dart';

/// Design tokens and semantic colors for Indoor Navigation & SLAM.
class AppColors {
  // Primary brand / engineering accents
  static const Color primary = Color(0xFF1565C0); // Deep robotics blue
  static const Color primaryDark = Color(0xFF0D47A1);
  static const Color primaryLight = Color(0xFFE3F2FD);
  static const Color accent = Color(0xFF00ACC1); // Cyan telemetry accent

  // Neutral background & surfaces
  static const Color background = Color(0xFFF8FAFC);
  static const Color surface = Colors.white;
  static const Color surfaceDark = Color(0xFF1E293B);
  static const Color divider = Color(0xFFE2E8F0);

  // Map elements
  static const Color mapBackground = Color(0xFFF1F5F9);
  static const Color mapGridLines = Color(0xFFE2E8F0);
  static const Color wallColor = Color(0xFF334155);
  static const Color wallOutline = Color(0xFF1E293B);
  static const Color corridorFloor = Color(0xFFFFFFFF);
  static const Color doorColor = Color(0xFF64748B);
  static const Color doorArc = Color(0xFF94A3B8);
  static const Color textPrimary = Color(0xFF1E293B);
  static const Color textSecondary = Color(0xFF64748B);

  // Navigation path & markers
  static const Color routeLine = Color(0xFF2563EB);
  static const Color routeLineHalo = Color(0x332563EB);
  static const Color startMarker = Color(0xFF16A34A);
  static const Color destinationMarker = Color(0xFFDC2626);
  static const Color robotMarker = Color(0xFF0284C7);
  static const Color robotHeadingCone = Color(0x330284C7);
  static const Color lidarRayColor = Color(0x4400E5FF);

  // Status badges
  static const Color statusDemo = Color(0xFFF59E0B);
  static const Color statusRobot = Color(0xFF10B981);
  static const Color statusError = Color(0xFFEF4444);
}
