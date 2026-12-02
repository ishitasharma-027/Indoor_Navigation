import 'package:flutter_test/flutter_test.dart';
import 'package:indoor_nav_slam/main.dart';

void main() {
  testWidgets('Visitor Dashboard launch and user-facing navigation test without admin links', (WidgetTester tester) async {
    await tester.pumpWidget(const IndoorNavSlamApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    // 1. Verify User Navigation App Bar & Building Name
    expect(find.textContaining('Engineering & Technology Block'), findsOneWidget);
    expect(find.textContaining('Indoor Navigation • Published Map'), findsOneWidget);

    // 2. Verify Admin button has been completely removed
    expect(find.text('Admin'), findsNothing);

    // 3. Verify Visitor Search Box and Categories
    expect(find.text('Search rooms, labs, offices, stairs, elevators...'), findsOneWidget);
    expect(find.text('All Places'), findsOneWidget);
    expect(find.text('Entrances'), findsOneWidget);

    // 4. Test category filtering interaction
    await tester.tap(find.text('Entrances'));
    await tester.pumpAndSettle();
  });
}
