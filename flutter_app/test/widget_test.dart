import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:heimaocam/main.dart';

void main() {
  Future<void> pumpApp(WidgetTester tester, {Size size = const Size(1280, 800)}) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(const DeepLiveCamApp(autoConnect: false));
    await tester.pump();
  }

  testWidgets('HeimaoCam scaffold renders core controls', (WidgetTester tester) async {
    await pumpApp(tester);

    expect(find.text('HeimaoCam'), findsWidgets);
    expect(find.text('Source face'), findsOneWidget);
    expect(find.text('Camera'), findsWidgets);
    expect(find.text('Start live'), findsOneWidget);
  });

  testWidgets('Compact layout renders without overflow', (WidgetTester tester) async {
    await pumpApp(tester, size: const Size(720, 900));

    expect(find.text('HeimaoCam'), findsWidgets);
    expect(find.text('Source face'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
