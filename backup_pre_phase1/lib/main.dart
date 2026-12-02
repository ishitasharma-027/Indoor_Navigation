import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'services/supabase_service.dart';
import 'ui/screens/user/user_home_screen.dart';
import 'ui/theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Supabase client if configured
  await SupabaseService.instance.init();

  // Set system UI overlay style
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.white,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  runApp(const IndoorNavSlamApp());
}

/// Root Application Widget for Indoor Navigation & SLAM System.
class IndoorNavSlamApp extends StatelessWidget {
  const IndoorNavSlamApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Indoor Navigation & SLAM',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      home: const UserHomeScreen(),
    );
  }
}
