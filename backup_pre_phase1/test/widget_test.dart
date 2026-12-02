import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/main.dart';

void main() {
  testWidgets('Visitor Dashboard launch and Admin portal navigation test', (WidgetTester tester) async {
    await tester.pumpWidget(const IndoorNavSlamApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 1. Verify User Navigation App Bar & Building Name
    expect(find.textContaining('Engineering & Technology Block'), findsOneWidget);
    expect(find.textContaining('Indoor Navigation • Published Map'), findsOneWidget);

    // 2. Verify Visitor Search Box and Categories
    expect(find.text('Search rooms, labs, offices, stairs, elevators...'), findsOneWidget);
    expect(find.text('All Places'), findsOneWidget);
    expect(find.text('Entrances'), findsOneWidget);

    // 3. Verify Admin button is present in the App Bar
    final adminBtn = find.text('Admin');
    expect(adminBtn, findsOneWidget);

    // 4. Tap Admin button to navigate to Admin Portal Login
    await tester.tap(adminBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 5. Verify Admin Login screen elements
    expect(find.text('Admin & Developer Portal'), findsOneWidget);
    expect(find.text('Admin Email'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign In as Admin'), findsOneWidget);

    final sandboxFinder = find.text('Local Admin Sandbox (Offline Mode)');
    expect(sandboxFinder, findsOneWidget);

    // Ensure sandbox button is scrolled into view in test window (800x600)
    await tester.ensureVisible(sandboxFinder);
    await tester.pump(const Duration(milliseconds: 300));

    // 6. Tap Local Admin Sandbox mode to enter Admin Dashboard
    await tester.tap(sandboxFinder);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    // 7. Verify Admin Dashboard modules
    expect(find.text('Admin Dashboard'), findsOneWidget);
    expect(find.text('2D Floor Map Upload & Replacement'), findsOneWidget);
    expect(find.text('Landmarks & OpenCV Reference Images'), findsOneWidget);
    expect(find.text('Destinations & POI Manager'), findsOneWidget);
    expect(find.text('Save Drafts & Publish Map Version'), findsOneWidget);
  });
}
