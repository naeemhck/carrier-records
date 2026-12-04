import 'package:carrier_records/app/carrier_records_app.dart';
import 'package:carrier_records/app/language_mode.dart';
import 'package:carrier_records/app/task_design.dart';
import 'package:carrier_records/preview/preview_backend.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> openTask(WidgetTester tester, String label) async {
  final action = find.widgetWithText(BigActionButton, label);
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> openSection(WidgetTester tester, String section) async {
  final item = find.byKey(ValueKey('nav:$section'));
  await tester.ensureVisible(item);
  await tester.tap(item);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  expect(find.byType(DataTable), findsNothing);
}

void main() {
  for (final size in [const Size(1366, 768), const Size(1366, 585)]) {
    testWidgets('staff tasks fit at ${size.width} × ${size.height}', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      LanguageModeStore.instance.mode.value = KarvaanLanguageMode.bilingual;
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final session = PreviewSession();
      addTearDown(session.dispose);
      await tester.pumpWidget(CarrierRecordsApp(session: session));
      await tester.pumpAndSettle();
      expect(find.text('Hello, Demo Administrator'), findsOneWidget);
      await openTask(tester, 'New trip');
      expect(find.text('Step 1 of 5'), findsOneWidget);
      await openTask(tester, 'Next');
      expect(find.text('Step 1 of 5'), findsOneWidget);
      expect(
        find.text('Choose two different offices for the trip.'),
        findsOneWidget,
      );
      final origin = find.widgetWithText(ChoiceCard, 'Karachi');
      await tester.ensureVisible(origin);
      await tester.tap(origin);
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceCard>(origin).selected, isTrue);
      await tester.tap(find.widgetWithText(TextButton, 'Back'));
      await tester.pumpAndSettle();
      expect(find.text('Leave without saving this draft?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Keep editing'));
      await tester.pumpAndSettle();
      expect(tester.widget<ChoiceCard>(origin).selected, isTrue);

      await openSection(tester, 'trips');
      expect(find.byType(RouteCard), findsWidgets);
      await openTask(tester, 'Find a trip');
      expect(find.text('City, vehicle number, or date'), findsOneWidget);
      final search = find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .first;
      await tester.enterText(search, 'Karachi');
      await tester.tap(find.widgetWithText(TextButton, 'Clear'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Find'));
      await tester.pumpAndSettle();

      await openSection(tester, 'money');
      expect(find.byType(MoneyAnswerCard), findsNWidgets(3));
      expect(find.text('Who has to pay us'), findsOneWidget);
      await openTask(tester, 'Take money');
      expect(find.text('Step 1 of 3'), findsOneWidget);
      await openTask(tester, 'Next');
      expect(find.text('Step 1 of 3'), findsOneWidget);
      expect(
        find.text('Choose payer, recipient and recording office.'),
        findsOneWidget,
      );

      await openSection(tester, 'expenses');
      expect(find.text('Money spent this month'), findsOneWidget);
      await openTask(tester, 'Add expense');
      expect(find.text('What was the expense for?'), findsOneWidget);

      await openSection(tester, 'documents');
      expect(find.textContaining('DOC-2026-0043'), findsOneWidget);
      expect(find.text('Generated reports'), findsNothing);

      await openSection(tester, 'reports');
      final earnings = find.text('How much did we earn this month?');
      await tester.tap(earnings);
      await tester.pumpAndSettle();
      expect(find.byType(MoneyAnswerCard), findsOneWidget);
      expect(find.text('Run report'), findsNothing);

      await openSection(tester, 'masters');
      expect(find.text('Karvaan Demo Carriers'), findsOneWidget);
      expect(find.widgetWithText(BigActionButton, 'Change'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
