import 'bilingual_finders.dart';

import 'dart:async';
import 'dart:io';

import 'package:carrier_records/app/task_design.dart';
import 'package:carrier_records/app/karvaan_choice_field.dart';
import 'package:carrier_records/core/domain/record_context.dart';
import 'package:carrier_records/features/finance/financial_repository.dart';
import 'package:carrier_records/features/finance/payment_model.dart';
import 'package:carrier_records/features/finance/payment_workspace.dart';
import 'package:carrier_records/features/masters/master_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'trip_workspace_test.dart' show FakeTrips, FakeMasters;

const tripId = '11111111-1111-4111-8111-111111111111';

class PaymentTrips extends FakeTrips {
  @override
  Future<Map<String, dynamic>> detail(String id) async => {
    'trip_number': 'TRP-001',
    'consignments': [
      {
        'id': 'consignment',
        'customer_id': 'customer',
        'customer_name': 'Customer',
        'broker_id': 'broker',
        'broker_name': 'Broker',
        'car_count': 1,
      },
    ],
  };
}

class PaymentMasters extends FakeMasters {
  @override
  Future<List<MasterRecord>> list(
    MasterKind kind, {
    String search = '',
    int offset = 0,
    bool archived = false,
  }) async => [
    MasterRecord({
      'id': 'customer',
      'display_name': 'Customer',
      'roles': ['CUSTOMER'],
    }),
    MasterRecord({
      'id': 'broker',
      'display_name': 'Broker',
      'roles': ['BROKER'],
    }),
  ];
}

class PaymentsFake implements FinancialCommands {
  final requests = <String>[];
  final bodies = <Map<String, dynamic>>[];
  Completer<Map<String, dynamic>> pending = Completer();
  @override
  Future<Map<String, dynamic>> trip(RecordId id) async => {
    'balances': [],
    'claims': [
      {
        'line_id': 'claim',
        'party_id': 'customer',
        'account_purpose': 'CUSTOMER_RECEIVABLE',
        'consignment_id': 'consignment',
        'effective_date': '2026-01-30',
        'remaining': '10.00',
        'version': 1,
      },
    ],
  };
  @override
  Future<Map<String, dynamic>> post(
    String kind,
    String request,
    Map<String, dynamic> payload,
  ) {
    requests.add(request);
    bodies.add(payload);
    return pending.future;
  }
}

class MultipleClaimsPayments extends PaymentsFake {
  @override
  Future<Map<String, dynamic>> trip(RecordId id) async {
    final ledger = await super.trip(id);
    final claims = (ledger['claims'] as List).cast<Map<String, dynamic>>();
    return {
      ...ledger,
      'claims': [
        ...claims,
        {...claims.single, 'line_id': 'second', 'remaining': '20.00'},
      ],
    };
  }
}

void main() {
  for (final (action, name, english, urdu) in [
    (
      PaymentAction.owner,
      'Give money explains a payment total mismatch at Check and confirm',
      'The amounts for each trip must add up to the payment total.',
      'ہر ٹرپ کی رقم جمع کریں۔ مجموعہ ادائیگی کی کل رقم کے برابر ہونا چاہیے۔',
    ),
    (
      PaymentAction.receipt,
      'Take money includes customer credit in the payment total guidance',
      'Trip amounts and any customer credit must add up to the payment total.',
      'ہر ٹرپ کی رقم اور گاہک کے کھاتے میں بچنے والی رقم جمع کریں۔ مجموعہ ادائیگی کی کل رقم کے برابر ہونا چاہیے۔',
    ),
  ]) {
    testWidgets(name, (tester) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final finance = PaymentsFake();
      await tester.pumpWidget(
        TaskPresentation(
          child: MaterialApp(
            home: PaymentWorkspace(
              finance: finance,
              trips: PaymentTrips(),
              masters: PaymentMasters(),
              initialTrip: null,
              offices: const [
                {'id': 'khi', 'name': 'Karachi'},
              ],
              initialPayer: action == PaymentAction.owner
                  ? 'broker'
                  : 'customer',
              initialPayee: action == PaymentAction.owner ? 'owner' : 'broker',
              initialAction: action,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(BigActionButton, 'Next'));
      await tester.pumpAndSettle();
      for (final (label, value) in [
        ('Total amount (PKR)', '500'),
        ('Reason / reference', 'Owner payment'),
      ]) {
        final input = find.byWidgetPredicate(
          (w) => w is TextField && hasEnglishLabel(w.decoration, label),
        );
        await tester.ensureVisible(input);
        await tester.enterText(input, value);
      }
      final check = find.widgetWithText(BigActionButton, 'Check and confirm');
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.text(english), findsOneWidget);
      expect(find.text(urdu), findsOneWidget);
      expect(finance.requests, isEmpty);
    });
  }
  testWidgets('Give money explains why the selected trip cannot be paid', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TaskPresentation(
        child: MaterialApp(
          home: PaymentWorkspace(
            finance: PaymentsFake(),
            trips: PaymentTrips(),
            masters: PaymentMasters(),
            offices: const [
              {'id': 'office', 'name': 'Origin'},
            ],
            initialTrip: tripId,
            initialAction: PaymentAction.owner,
            initialPayer: 'broker',
            initialPayee: 'owner',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(BigActionButton, 'Next'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'This trip has no matching amount to pay with money held by this payer.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Tapping a receipt claim card selects the dropdown claim', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TaskPresentation(
        child: MaterialApp(
          home: PaymentWorkspace(
            finance: MultipleClaimsPayments(),
            trips: PaymentTrips(),
            masters: PaymentMasters(),
            offices: const [
              {'id': 'office', 'name': 'Origin'},
            ],
            initialTrip: tripId,
            initialPayer: 'customer',
            initialPayee: 'broker',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(BigActionButton, 'Next'));
    await tester.pumpAndSettle();
    final card = find.byType(ChoiceCard).first;
    final dropdown = find.byWidgetPredicate(
      (widget) =>
          widget is KarvaanChoiceField<String> &&
          widget.items?.any((option) => option.value == 'claim') == true,
    );
    expect(tester.widget<ChoiceCard>(card).selected, isFalse);
    await tester.ensureVisible(card);
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceCard>(card).selected, isTrue);
    expect(
      tester.widget<KarvaanChoiceField<String>>(dropdown).initialValue,
      'claim',
    );
    await tester.ensureVisible(dropdown);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    final secondOption = find.ancestor(
      of: englishTextContaining('20.00'),
      matching: find.byWidgetPredicate((widget) => widget is PopupMenuItem),
    );
    await tester.tap(secondOption);
    await tester.pumpAndSettle();
    expect(
      tester.widget<KarvaanChoiceField<String>>(dropdown).initialValue,
      'second',
    );
    expect(tester.widget<ChoiceCard>(card).selected, isFalse);
    expect(
      tester.widget<ChoiceCard>(find.byType(ChoiceCard).last).selected,
      isTrue,
    );
  });

  testWidgets('Removing the last allocation leaves the form usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentWorkspace(
          finance: PaymentsFake(),
          trips: PaymentTrips(),
          masters: PaymentMasters(),
          offices: const [
            {'id': 'office', 'name': 'Origin'},
          ],
          initialTrip: tripId,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final remove = find.widgetWithText(TextButton, 'Remove allocation');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(remove, findsNothing);
    expect(
      find.widgetWithText(TextButton, 'Add trip allocation'),
      findsOneWidget,
    );
  });

  testWidgets('revoked scope hides payment form and its open party picker', (
    tester,
  ) async {
    final access = ValueNotifier(true);
    Widget guard(Widget child) => ValueListenableBuilder<bool>(
      valueListenable: access,
      builder: (_, allowed, _) =>
          allowed ? child : const Scaffold(body: Text('Access changed')),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: guard(
          PaymentWorkspace(
            finance: PaymentsFake(),
            trips: PaymentTrips(),
            masters: PaymentMasters(),
            offices: const [
              {'id': 'office', 'name': 'Origin'},
            ],
            initialTrip: tripId,
            guard: guard,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The Phase 6 balances & custody summary sits above the form, so the
    // party buttons may start below the fold: scroll them into view first.
    final payerButton = find.widgetWithText(
      TextButton,
      'Payer: Choose',
      skipOffstage: false,
    );
    await tester.ensureVisible(payerButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Payer: Choose'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Customer'), findsOneWidget);
    access.value = false;
    await tester.pumpAndSettle();
    expect(find.byType(PaymentWorkspace), findsNothing);
    expect(find.widgetWithText(ListTile, 'Customer'), findsNothing);
    expect(find.text('Access changed'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    access.dispose();
  });
  testWidgets(
    'await commit, preserve ambiguous request and require conflict review',
    (tester) async {
      tester.view.resetPhysicalSize();
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fake = PaymentsFake();
      await tester.pumpWidget(
        MaterialApp(
          home: PaymentWorkspace(
            finance: fake,
            trips: PaymentTrips(),
            masters: PaymentMasters(),
            offices: const [
              {'id': 'office', 'name': 'Origin'},
            ],
            initialTrip: tripId,
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap(find.widgetWithText(TextButton, 'Payer: Choose'));
      await tap(find.widgetWithText(ListTile, 'Customer'));
      await tap(find.widgetWithText(TextButton, 'Recipient: Choose'));
      await tap(find.widgetWithText(ListTile, 'Broker'));
      Future<void> enter(String label, String text) async {
        final f = find.byWidgetPredicate(
          (w) => w is TextField && hasEnglishLabel(w.decoration, label),
        );
        await tester.ensureVisible(f);
        await tester.enterText(f, text);
        await tester.pump();
      }

      Future<void> prepare() async {
        await enter('Payment date (YYYY-MM-DD)', '2026-03-05');
        await enter('Total amount (PKR)', '5.00');
        await enter('Reason / reference', 'Synthetic review');
        await tap(
          find.byWidgetPredicate(
            (w) =>
                w is InputDecorator &&
                hasEnglishLabel(w.decoration, 'Outstanding claim'),
          ),
        );
        await tap(englishTextContaining('Customer outstanding').last);
        await enter('Allocated amount (PKR)', '5.00');
        await tap(find.widgetWithText(FilledButton, 'Review payment'));
      }

      await prepare();
      // The review section renders at the bottom of a long form; find it
      // even while below the fold, then scroll it into view.
      final confirm = find.widgetWithText(
        FilledButton,
        'Confirm payment',
        skipOffstage: false,
      );
      await tester.ensureVisible(confirm);
      await tester.pump();
      await tester.tap(confirm);
      await tester.pump();
      expect(find.text('Payment confirmed. Balances reloaded.'), findsNothing);
      expect(fake.requests.length, 1);
      fake.pending.completeError(const SocketException('Lost response'));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic review'), findsOneWidget);
      fake.pending = Completer();
      await tester.ensureVisible(confirm);
      await tester.pump();
      await tester.tap(confirm);
      await tester.pump();
      expect(fake.requests.length, 2);
      expect(fake.requests[1], fake.requests[0]);
      expect(fake.bodies[1], fake.bodies[0]);
      fake.pending.complete({'record_id': 'confirmed'});
      await tester.pumpAndSettle();
      expect(
        find.text('Payment confirmed. Balances reloaded.'),
        findsOneWidget,
      );
      // The confirmation snackbar overlays the bottom of the form (where the
      // Phase 6 summary now places the Review button); let it time out so
      // later taps land on the form instead of the snackbar.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await prepare();
      fake.pending = Completer();
      await tester.ensureVisible(confirm);
      await tester.pump();
      await tester.tap(confirm);
      await tester.pump();
      fake.pending.completeError(
        const PostgrestException(
          message: 'CLAIM_VERSION_CONFLICT',
          code: 'PT409',
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tap(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message?.startsWith('Reload balances.') == true,
        ),
      );
      expect(find.text('Confirm payment'), findsNothing);
      expect(find.text('Synthetic review'), findsOneWidget);
    },
  );
}
