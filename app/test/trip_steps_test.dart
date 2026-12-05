import 'package:carrier_records/app/bilingual.dart';
import 'package:carrier_records/app/karvaan_design.dart';
import 'package:carrier_records/app/task_design.dart';
import 'package:carrier_records/features/trips/trip_draft.dart';
import 'package:carrier_records/features/trips/trip_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'trip_workspace_test.dart' show FakeTrips, FakeMasters, emptyDraft;

void main() {
  testWidgets('Typed planned date advances and saves as ISO', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final draft = emptyDraft();
    final repository = FakeTrips();
    await tester.pumpWidget(
      TaskPresentation(
        child: MaterialApp(
          home: TripEditor(
            repository: repository,
            masters: FakeMasters(),
            offices: const [
              {'id': 'origin', 'name': 'Karachi'},
              {'id': 'destination', 'name': 'Islamabad'},
            ],
            draft: draft,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('planned:')),
      '۲۰۲۶‑۱۲‑۰۵',
    );
    for (var i = 0; i < 4; i++) {
      final next = find.widgetWithText(BigActionButton, 'Next');
      await tester.ensureVisible(next);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.text('Step ${i + 2} of 5'), findsOneWidget);
    }
    final save = find.byWidgetPredicate(
      (widget) =>
          widget is BigActionButton && widget.label == L10n.reviewAndSaveDraft,
    );
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text(TripStrings.confirm));
    await tester.pumpAndSettle();
    expect(repository.bodies.single['planned_dispatch_date'], '2026-12-05');
  });

  for (final reduced in [false, true]) {
    testWidgets('steps retain entry, no implicit save, reduced=$reduced', (
      tester,
    ) async {
      final draft = emptyDraft();
      final repository = FakeTrips();
      await tester.pumpWidget(
        MaterialApp(
          theme: KarvaanDesign.theme(),
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: TripEditor(
              repository: repository,
              masters: FakeMasters(),
              offices: const [
                {'id': 'origin', 'name': 'Karachi'},
                {'id': 'destination', 'name': 'Islamabad'},
              ],
              draft: draft,
            ),
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('notes:')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(
        find.byKey(const ValueKey('notes:')),
        'Synthetic QA 123 / Urdu retained',
      );
      await tester.tap(find.byKey(const Key('trip-next')));
      await tester.pumpAndSettle();
      expect(find.text(L10n.pickupDropStops.en), findsOneWidget);
      await tester.tap(find.byKey(const Key('trip-next')));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic QA 123 / Urdu retained'), findsOneWidget);
      expect(repository.requests, isEmpty);
      expect(repository.reviews, 0);
      await tester.tap(find.byKey(const ValueKey('trip-step-0')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('notes:')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Synthetic QA 123 / Urdu retained'), findsOneWidget);
      // Interrupt a transition with a second selection. Latest step wins.
      await tester.tap(find.byKey(const ValueKey('trip-step-1')));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tap(find.byKey(const ValueKey('trip-step-2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('trip-step-content-2')), findsOneWidget);
      expect(repository.requests, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }
}
