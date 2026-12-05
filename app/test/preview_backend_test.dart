import 'dart:io';
import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:carrier_records/features/expenses/expense_repository.dart';
import 'package:carrier_records/features/finance/financial_repository.dart';
import 'package:carrier_records/features/masters/master_repository.dart';
import 'package:carrier_records/features/reports/document_repository.dart';
import 'package:carrier_records/features/reports/bilingual_output.dart';
import 'package:carrier_records/features/reports/output_export_service.dart';
import 'package:carrier_records/features/reports/output_repository.dart';
import 'package:carrier_records/features/reports/output_workspace.dart';
import 'package:carrier_records/features/reports/report_repository.dart';
import 'package:carrier_records/features/trips/trip_repository.dart';
import 'package:carrier_records/preview/preview_backend.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// The design preview must feed the real repositories, so its payloads
/// are exercised through them rather than asserted as raw JSON.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('preview session is a signed-in synthetic administrator', () async {
    final session = PreviewSession();
    expect(session.profile!['role'], 'ADMIN');
    expect(session.profile!['must_change_password'], false);
    await session.signOut();
    expect(session.profile, isNull);
    await session.signIn('anyone', 'anything');
    expect(session.profile!['display_name'], 'Demo Administrator');
  });

  test('read repositories load synthetic records', () async {
    final client = PreviewSession().client;
    final trips = SupabaseTripRepository(client);
    final page = await trips.list();
    expect(page.rows, isNotEmpty);
    expect((await trips.list(state: 'DRAFT')).rows, hasLength(1));
    final detail = await trips.detail(page.rows.first['id'] as String);
    expect(detail['consignments'], isNotEmpty);

    final report = await ReportRepository(client).report('MONTHLY_VEHICLE', {});
    expect((report['totals'] as Map).keys, contains('customer_fare'));
    expect(
      await SupabaseMasterRepository(client).list(MasterKind.vehicle),
      hasLength(3),
    );
    expect(await ExpenseRepository(client).list(), isNotEmpty);
    expect((await DocumentRepository(client).list({}, 0))['rows'], isNotEmpty);
  });

  test('writes are refused', () async {
    final trips = SupabaseTripRepository(PreviewSession().client);
    await expectLater(
      trips.save('id', 'request', 0, {}),
      throwsA(
        isA<PostgrestException>().having((e) => e.code, 'code', 'PREVIEW'),
      ),
    );
  });

  test(
    'sample reads match the expense ledger and carry balances into December',
    () async {
      final client = PreviewSession().client;
      final reports = ReportRepository(client);
      final booked = (await ExpenseRepository(client).list())
          .where((row) => row['effective'] == true)
          .fold(
            BigInt.zero,
            (sum, row) => sum + LedgerAmount.fromJson(row['amount']).paisa,
          );
      final november = await reports.report('MONTHLY_VEHICLE', {
        'from': '2026-11-01',
        'to': '2026-11-30',
      });
      expect(
        LedgerAmount.fromJson(november['totals']['vehicle_cost']).paisa,
        booked,
      );
      final december = await reports.report('CLAIMS', {
        'from': '2026-12-01',
        'to': '2026-12-31',
      });
      expect(december['totals']['customer_outstanding'], '245000.00');
      expect(december['totals']['owner_due'], '495000.00');
    },
  );

  test(
    'documents and masters honor search and a sample document can be exported',
    () async {
      final client = PreviewSession().client;
      final masters = SupabaseMasterRepository(client);
      expect(
        (await masters.list(MasterKind.category, search: 'Tyres')).single.label,
        'Tyres',
      );
      expect(await masters.list(MasterKind.category, search: 'zzz'), isEmpty);
      final documents = DocumentRepository(client);
      final rows =
          (await documents.list({'search': '0042'}, 0))['rows'] as List;
      expect(rows.single['permanent_number'], 'DOC-2026-0042');
      final snapshot = await OutputExportService(
        ExportRepository(client),
        documents,
      ).issued(rows.single['id'] as String);
      expect(snapshot['metadata']['document_number'], 'DOC-2026-0042');
    },
  );

  test('preview driver custody reconciles to the contributing trips', () async {
    final reports = ReportRepository(PreviewSession().client);
    final filters = {'from': '2026-11-01', 'to': '2026-11-30'};
    final claims = await reports.report('CLAIMS', filters);
    final monthly = await reports.report('MONTHLY_VEHICLE', filters);
    expect(monthly['totals']['custody'], '305000.00');
    expect(monthly['totals']['custody'], claims['totals']['custody']);
    final driver = (claims['rows'] as List).singleWhere(
      (row) => row['name'] == 'Demo Driver',
    );
    final details = await reports.heldMoney(driver['id'] as String, filters);
    expect(details['total'], driver['values']['custody']);
    expect(details['total'], '190000.00');
    expect((details['rows'] as List).map((row) => row['trip_number']), [
      'TRP-000115',
      'TRP-000116',
    ]);
  });

  testWidgets(
    'invoice language changes the preview without reloading records',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = PreviewSession().client;
      await tester.pumpWidget(
        MaterialApp(
          home: OutputWorkspace(
            commands: OutputRepository(client),
            masters: SupabaseMasterRepository(client),
            trips: SupabaseTripRepository(client),
            offices: const [],
            administrator: true,
            previewOnOpen: true,
            initialCommand: const {
              'report_kind': 'CUSTOMER_INVOICE',
              'recipient_kind': 'CUSTOMER',
              'recipient_id': 'party-1',
              'recipient_name': 'Demo Motors (Pvt) Ltd',
              'filters': {'trip_id': '00000000-0000-4000-8000-000000000115'},
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final preview = find.byType(OutputPreview);
      Finder inPreview(String label) =>
          find.descendant(of: preview, matching: find.text(label));
      expect(inPreview('Customer invoice'), findsOneWidget);
      await tester.tap(find.text('Bilingual').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Urdu'));
      await tester.pumpAndSettle();
      expect(inPreview('گاہک کا بل'), findsOneWidget);
      expect(inPreview('Customer invoice'), findsNothing);
      expect(inPreview('TRP-000115'), findsOneWidget);
    },
  );

  test('report preview matches PDF and Excel export payloads', () async {
    final client = PreviewSession().client;
    final outputs = OutputRepository(client);
    final service = OutputExportService(
      ExportRepository(client),
      DocumentRepository(client),
    );
    for (final (kind, recipient, trip, event, key, total) in [
      ('MONTHLY_VEHICLE', 'INTERNAL', null, null, 'customer_fare', '185000.00'),
      (
        'CUSTOMER_INVOICE',
        'CUSTOMER',
        '00000000-0000-4000-8000-000000000115',
        null,
        'invoice_total',
        '185000.00',
      ),
      (
        'PAYMENT_RECEIPT',
        'CUSTOMER',
        null,
        'payment-00000000-0000-4000-8000-000000000115',
        'receipt_amount',
        '100000.00',
      ),
    ]) {
      final catalogue = await outputs.catalogue(kind, recipient);
      final command = <String, dynamic>{
        'report_kind': kind,
        'recipient_kind': recipient,
        'recipient_id': recipient == 'CUSTOMER' ? 'party-1' : null,
        'filters': {
          'from': '2026-11-01',
          'to': '2026-11-30',
          'vehicle_id': 'vehicle-1',
          'trip_id': trip,
        },
        'event_id': event,
        'field_order': catalogue['defaults'],
      };
      final preview = await outputs.prepare(command);
      final export = await service.live(command);
      expect(preview['rows'], export['rows']);
      expect(preview['row_count'], 1);
      expect(preview['totals'], export['totals']);
      expect(preview['totals'][key], total);
      final languages = kind == 'CUSTOMER_INVOICE'
          ? InvoiceLanguage.values
          : [InvoiceLanguage.bilingual];
      for (final language in languages) {
        for (final (format, signature) in [('pdf', '%PDF'), ('xlsx', 'PK')]) {
          final bytes = await service.generate(
            export,
            format,
            language: language,
          );
          expect(String.fromCharCodes(bytes.take(signature.length)), signature);
          if (kind == 'CUSTOMER_INVOICE' && format == 'xlsx') {
            final sheet = ZipDecoder()
                .decodeBytes(bytes)
                .findFile('xl/worksheets/sheet1.xml')!;
            final xml = utf8.decode(sheet.content);
            expect(xml, contains('TRP-000115'));
            expect(xml, contains('<v>$total</v>'));
            expect(
              xml.contains('rightToLeft="1"'),
              language == InvoiceLanguage.urdu,
            );
            expect(
              xml.contains('Customer fare'),
              language != InvoiceLanguage.urdu,
            );
            expect(
              xml.contains('گاہک کا کرایہ'),
              language != InvoiceLanguage.english,
            );
          }
          if (const bool.fromEnvironment('write_report_samples')) {
            final directory = Directory('build/report-samples')
              ..createSync(recursive: true);
            final suffix = language == InvoiceLanguage.bilingual
                ? ''
                : '-${language.name}';
            File('${directory.path}/$kind$suffix.$format')
                .writeAsBytesSync(bytes);
          }
        }
      }
    }
  });
}
