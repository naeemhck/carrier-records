import 'dart:async';

import 'text_layout_qa_test.dart' show captureTextQa;

import 'package:carrier_records/app/bilingual.dart';
import 'package:carrier_records/app/karvaan_components.dart';
import 'package:carrier_records/app/karvaan_design.dart';
import 'package:carrier_records/features/trips/trip_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'trip_workspace_test.dart' show FakeTrips;
import 'trip_lifecycle_test.dart' show journey;

class DetailFixture extends FakeTrips {
  DetailFixture({this.state = 'DISPATCHED'});
  final String state;
  int details = 0, histories = 0;
  @override
  Future<Map<String, dynamic>> detail(String id) async {
    details++;
    return {
      ...journey(),
      'state': state,
      'origin_office_id': 'khi',
      'trip_number': 'QA-GUI-000001',
      'registration': 'SYNTHETIC-123',
      'origin_name': 'Karachi',
      'destination_name': 'Islamabad',
      'destination_office_id': 'isb',
      'owner_snapshot': {'display_name': 'Synthetic owner'},
      'linked_returns': [],
      'consignments': [
        {
          'id': 'synthetic-consignment',
          'customer_name': 'Synthetic customer',
          'state': 'ACTIVE',
          'car_count': 1,
          'quoted_amount': '100000.00',
          'quote_mode': 'DEDUCTED',
          'commission_method': 'FIXED',
          'commission_value': '5000.00',
          'customer_charge': '100000.00',
          'commission': '5000.00',
          'owner_entitlement': '95000.00',
          'pickup_stop_id': null,
          'drop_stop_id': null,
          'notes': 'Synthetic opaque note',
          'cars': [],
        },
      ],
      'totals': {
        'customer_charge': '100000.00',
        'commission': '5000.00',
        'owner_entitlement': '95000.00',
        'car_count': 1,
      },
    };
  }

  @override
  Future<List<Map<String, dynamic>>> history(
    String id, {
    int offset = 0,
  }) async {
    histories++;
    return [];
  }
}

class _RefreshingDetail extends DetailFixture {
  final nextDetail = Completer<Map<String, dynamic>>();

  @override
  Future<Map<String, dynamic>> detail(String id) async {
    final original = await super.detail(id);
    if (details > 1) return nextDetail.future;
    return {
      ...original,
      'totals': {
        'customer_charge': '25000.00',
        'commission': '0.00',
        'owner_entitlement': '25000.00',
        'car_count': 1,
      },
    };
  }
}

void main() {
  testWidgets('Trip header hides previous totals while a refresh is pending', (
    tester,
  ) async {
    final repo = _RefreshingDetail();
    await tester.pumpWidget(
      MaterialApp(
        home: TripDetail(
          repository: repo,
          id: 'trip',
          onEdit: (_) async {},
          canReturn: (_) => false,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final total = find.byKey(const ValueKey('trip-total-customer_charge'));
    expect(total, findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    expect(total, findsNothing);
    final fresh = await DetailFixture().detail('trip');
    repo.nextDetail.complete(fresh);
    await tester.pumpAndSettle();
    expect(total, findsOneWidget);
    expect(
      find.descendant(of: total, matching: find.text('PKR 100,000.00')),
      findsOneWidget,
    );
  });
  for (final allowed in [true, false]) {
    testWidgets('Arrived linked return respects destination access: $allowed', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? returnOrigin;
      await tester.pumpWidget(
        MaterialApp(
          home: TripDetail(
            repository: DetailFixture(state: 'ARRIVED'),
            id: 'trip',
            canReturn: (office) => allowed && office == 'isb',
            onEdit: (draft) async => returnOrigin = draft.origin,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.text(L10n.createLinkedReturn.en);
      if (allowed) {
        await tester.ensureVisible(action);
        await tester.tap(action);
        expect(returnOrigin, 'isb');
      } else {
        expect(action, findsNothing);
        expect(
          find.text('Ask the destination office to create the linked return.'),
          findsOneWidget,
        );
      }
    });
  }

  for (final width in [320.0, 1280.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('detail keeps money separate and lazy tabs $width/$scale', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final captureKey = GlobalKey();
        final repo = DetailFixture();
        var expensesOpened = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: KarvaanDesign.theme(),
            builder: (_, child) =>
                RepaintBoundary(key: captureKey, child: child!),
            home: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(scale)),
              child: TripDetail(
                repository: repo,
                id: 'trip',
                canReturn: (_) => false,
                onEdit: (_) async {},
                onExpenses: () async {
                  expensesOpened++;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => captureTextQa(tester, captureKey, 'trip-detail-$width-$scale'),
        );
        expect(repo.details, 1);
        expect(repo.histories, 0);
        // Redesign §5.4: the consignment money block is the ledger strip —
        // fare -> −commission -> =net, each amount shown once.
        final page = find.byKey(const ValueKey('trip-detail-scroll'));
        final heading = find.text(L10n.tripDetails.en);
        final summary = find.byKey(
          const ValueKey('trip-total-customer_charge'),
        );
        final tabsFinder = find.byKey(const ValueKey('detail-tabs'));
        final summaryY = tester.getTopLeft(summary).dy;
        final tabsY = tester.getTopLeft(tabsFinder).dy;
        final headingY = tester.getTopLeft(heading).dy;
        await tester.ensureVisible(find.byType(LedgerStrip).first);
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(summary).dy, lessThan(summaryY));
        expect(
          tester.getTopLeft(heading).dy - headingY,
          closeTo(tester.getTopLeft(summary).dy - summaryY, 1),
          reason: 'The Trip details header scrolls with the summary',
        );
        expect(
          tester.getTopLeft(tabsFinder).dy - tabsY,
          closeTo(tester.getTopLeft(summary).dy - summaryY, 1),
        );
        expect(find.ancestor(of: summary, matching: page), findsOneWidget);
        final strip = tester.widget<LedgerStrip>(
          find.byType(LedgerStrip).first,
        );
        final fare = strip.segments.singleWhere(
          (s) => s.label.key == L10n.agreedFare.key,
        );
        expect(fare.formattedValue, contains('100,000.00'));
        expect(fare.label.ur, contains('طے شدہ کرایہ'));
        final commission = strip.segments.singleWhere(
          (s) => s.label.key == L10n.brokerCommissionFixed.key,
        );
        expect(commission.formattedValue, contains('5,000.00'));
        expect(commission.label.ur, isNot(contains('DEDUCTED')));
        final net = strip.segments.singleWhere(
          (s) => s.label.key == L10n.netOwnerShare.key,
        );
        expect(net.formattedValue, contains('95,000.00'));
        final stopText = tester
            .widgetList<BilingualText>(find.byType(BilingualText))
            .singleWhere((w) => w.text.key == L10n.pickupDrop.key);
        expect(stopText.text.ur, isNot(contains('None')));
        await tester.runAsync(
          () => captureTextQa(tester, captureKey, 'consignment-$width-$scale'),
        );

        expect(find.text('Dispatch'), findsNothing);
        // Horizontal tab strip remains reachable at narrow width and200% scale.
        await tester.ensureVisible(find.byKey(const ValueKey('detail-tab-2')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('detail-tab-2')));
        await tester.pumpAndSettle();
        final expensesAction = find.text(L10n.expensesAndReimbursements.en);
        expect(expensesOpened, 0);
        final notice = tester.getRect(expensesAction);
        await tester.tap(expensesAction);
        expect(expensesOpened, 1);
        final tabs = tester.getRect(find.byKey(const ValueKey('detail-tabs')));
        expect(
          notice.top,
          greaterThanOrEqualTo(tabs.bottom),
          reason: 'Selected tab content stays below the tab bar',
        );
        expect(
          notice.top,
          lessThan(640),
          reason: 'Selecting a tab reveals its content, not only its offscreen element',
        );

        await tester.runAsync(
          () => captureTextQa(tester, captureKey, 'trip-detail-$width-$scale'),
        );
        expect(repo.details, 1);
        expect(repo.histories, 0);
        await tester.ensureVisible(find.byKey(const ValueKey('detail-tab-3')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('detail-tab-3')));
        await tester.pumpAndSettle();
        expect(repo.histories, 1);
        expect(find.text(L10n.noRecordedHistoryInThisScope.en), findsOneWidget);
        expect(repo.requests, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
