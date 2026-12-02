// Basic smoke test for the DevLog dashboard.
//
// Sets up an isolated, temporary Hive database (so the test doesn't touch
// real user data and doesn't need the path_provider plugin) and verifies
// the app boots straight into the dashboard.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:dev_log/main.dart';
import 'package:dev_log/models/module.dart';
import 'package:dev_log/models/note.dart';
import 'package:dev_log/models/user_model.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('dev_log_test');
    Hive.init(tempDir.path);
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ModuleAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(UserModelAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(NoteAdapter());
    await Hive.openBox<Module>('modules');
    await Hive.openBox<UserModel>('userBox');
    await Hive.openBox<Note>('notes');
  });

  tearDown(() async {
    await Hive.deleteFromDisk();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('DevLogApp boots into the dashboard', (WidgetTester tester) async {
    await tester.pumpWidget(const DevLogApp());
    await tester.pumpAndSettle();

    expect(find.text('DevLog'), findsOneWidget);
    expect(find.textContaining('Welcome back'), findsOneWidget);
  });

  testWidgets('the dashboard lays out without overflow on a narrow window',
      (WidgetTester tester) async {
    // The recent-notes card is about 270px wide in the two-column layout, and
    // its header used to overflow by 91px there. An overflow throws during
    // layout, so reaching the expectations at all is most of the assertion.
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DevLogApp());
    await tester.pumpAndSettle();

    expect(find.text('Your modules'), findsOneWidget);
    expect(find.text('Recent notes'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('and shows both section headings in full on a normal window',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const DevLogApp());
    await tester.pumpAndSettle();

    // The ellipsis added for narrow windows must not kick in at the width the
    // app actually runs at.
    for (final heading in ['Your modules', 'Recent notes']) {
      final text = tester.widget<Text>(find.text(heading));
      final painter = TextPainter(
        text: TextSpan(text: text.data, style: text.style),
        textDirection: TextDirection.ltr,
      )..layout();

      // The slot the heading sits in is wide enough for all of it on one
      // line, so neither the ellipsis nor a wrap can be in play.
      expect(tester.getSize(find.text(heading)).width,
          greaterThanOrEqualTo(painter.width));
    }
  });
}
