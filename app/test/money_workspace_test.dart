import 'package:carrier_records/app/bilingual.dart';
import 'package:carrier_records/app/karvaan_design.dart';
import 'package:carrier_records/app/task_presentation.dart';
import 'package:carrier_records/features/finance/financial_repository.dart';
import 'package:carrier_records/features/finance/money_workspace.dart';
import 'package:carrier_records/features/finance/held_money_workspace.dart';
import 'package:carrier_records/features/reports/report_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MoneyFake implements ReportCommands {
  final kinds = <String>[];
  String outstanding = '12000.00';
  @override
  Future<Map<String, dynamic>> report(
    String kind,
    Map<String, dynamic> f, {
    int offset = 0,
  }) async {
    kinds.add(kind);
    if (kind == 'CLAIMS') {
      return {
        'totals': const <String, dynamic>{},
        'rows': [
          {
            'name': 'Synthetic customer',
            'values': {
              'customer_outstanding': '12000.00',
              'owner_due': '0.00',
              'custody': '3000.00',
            },
          },
          {
            'id': 'driver',
            'name': 'Synthetic driver',
            'values': {'custody': '4500.00'},
          },
          {
            'name': 'Settled party',
            'values': {
              'customer_outstanding': '0.00',
              'owner_due': '0.00',
              'custody': '0.00',
            },
          },
        ],
        'row_count': 2,
        'has_more': false,
        'scope': 'scope',
        'offices': const [],
        'period': const {},
        'lifetime': false,
        'generated_at': '2026-10-11T00:00:00Z',
      };
    }
    return {
      'totals': {
        for (final key in reportLabels.keys) key: '0.00',
        'customer_outstanding': outstanding,
        'owner_due': '95000.00',
        'custody': '3000.00',
      },
      'rows': const [],
      'row_count': 0,
      'has_more': false,
      'scope': 'scope',
      'offices': const [],
      'period': const {},
      'lifetime': false,
      'generated_at': '2026-10-11T00:00:00Z',
    };
  }
}

void main() {
  testWidgets('Confirmed payment refreshes Money without reopening it', (
    tester,
  ) async {
    final reports = MoneyFake();
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    final client = (await tester.runAsync(
      () async => SupabaseClient(
        'https://example.invalid',
        'test',
        httpClient: MockClient((request) async {
          expect(request.url.path, endsWith('/post_financial_event'));
          reports.outstanding = '11000.00';
          return http.Response(
            '{}',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      ),
    ))!;
    final finance = FinancialRepository(
      client,
      onPosted: () => changes.value++,
    );
    await tester.pumpWidget(
      TaskPresentation(
        child: MaterialApp(
          home: MoneyWorkspace(
            reports: reports,
            balanceChanges: changes,
            onViewTrips: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('PKR 12,000.00'), findsOneWidget);
    await finance.post('CUSTOMER_RECEIPT', 'synthetic-request', {});
    await tester.pumpAndSettle();
    expect(find.text('PKR 11,000.00'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(client.dispose);
  });

  testWidgets('a driver opens held money with the selected period', (t) async {
    final opened = <Object>[];
    await t.pumpWidget(
      MaterialApp(
        home: MoneyWorkspace(
          reports: MoneyFake(),
          onViewTrips: () {},
          onHeldMoney: (id, name, filters) =>
              opened.addAll([id, name, filters]),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Synthetic driver'));
    expect(opened.take(2), ['driver', 'Synthetic driver']);
    expect(opened.last, contains('to'));
  });

  testWidgets('held money shows the scoped total and links only trip rows', (
    t,
  ) async {
    final opened = <String>[];
    await t.pumpWidget(
      MaterialApp(
        home: HeldMoneyWorkspace(
          holderName: 'Synthetic driver',
          load: (_) async => {
            'scope': 'All offices',
            'as_of': '2026-11-30',
            'total': '4500.00',
            'has_more': false,
            'rows': [
              {
                'trip_id': 'trip-1',
                'trip_number': 'TRP-01',
                'registration': 'DEMO-11',
                'amount': '3000.00',
              },
              {'trip_id': null, 'trip_number': null, 'amount': '1500.00'},
            ],
          },
          openTrip: opened.add,
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('PKR 4,500.00'), findsOneWidget);
    await t.tap(find.text('No linked trip'));
    expect(opened, isEmpty);
    await t.tap(find.text('TRP-01'));
    expect(opened, ['trip-1']);
    expect(t.takeException(), isNull);
  });

  testWidgets('money workspace is balances-first with a party table', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var tripsOpened = 0;
    final fake = MoneyFake();
    await t.pumpWidget(
      MaterialApp(
        theme: KarvaanDesign.theme(),
        home: MoneyWorkspace(reports: fake, onViewTrips: () => tripsOpened++),
      ),
    );
    await t.pumpAndSettle();
    // Both reads happen: monthly totals for the band, claims for parties.
    expect(fake.kinds, containsAll(['MONTHLY_VEHICLE', 'CLAIMS']));
    // KPI band figures.
    expect(find.text('PKR 12,000.00'), findsWidgets);
    expect(find.text('PKR 95,000.00'), findsOneWidget);
    expect(find.text('PKR 3,000.00'), findsWidgets);
    // Party table: nonzero party shows, all-zero party is hidden.
    expect(find.text('Synthetic customer'), findsOneWidget);
    expect(find.text('Settled party'), findsNothing);
    // View trips opens the money-mode trip list.
    await t.tap(find.text(L10n.viewTrips.en));
    expect(tripsOpened, 1);
    // Tapping a party row also goes to the trips behind the balance.
    await t.tap(find.text('Synthetic customer'));
    expect(tripsOpened, 2);
    expect(t.takeException(), isNull);
  });
}
