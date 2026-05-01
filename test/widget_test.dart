import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lens_studio/main.dart';

void main() {
  testWidgets('LensStudio app smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(
      LensStudioApp(cameras: const []),
    );
    expect(find.byType(MaterialApp), findsOneWidget);
  });
}
