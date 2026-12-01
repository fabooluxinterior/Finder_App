import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/profile_builder/photo_grid.dart';

void main() {
  testWidgets('refused photo pop-up shows the reason in the app style and closes', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showPhotoRefused(
                context,
                title: 'Image not allowed',
                reasons: ['This photo contains nudity or sexual content.'],
              ),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Image not allowed'), findsOneWidget);
    expect(find.textContaining('nudity'), findsOneWidget);
    await tester.tap(find.text('Choose another photo'));
    await tester.pumpAndSettle();
    expect(find.text('Image not allowed'), findsNothing);
  });
}
