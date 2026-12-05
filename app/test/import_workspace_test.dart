import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:carrier_records/features/imports/import_workbook.dart';
import 'package:carrier_records/features/imports/import_workspace.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _WorkbookFiles implements ImportFiles {
  @override
  Future<Uint8List?> pick() async => importTemplate(
    const {
      'EXPENSE_DRAFT': ['row_key', 'notes'],
    },
    rows: const [
      {
        'kind': 'EXPENSE_DRAFT',
        'row_key': 'EXP-FUEL-001',
        'data': {'notes': 'Diesel for Karachi departure'},
      },
    ],
  );

  @override
  Future<bool> save(Uint8List bytes) async => true;
}

void main() {
  testWidgets(
    'Nested import dialog cancels, retries and shows the committed expense draft',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final attempts = <Map<String, dynamic>>[];
      final commit = Completer<bool>();
      var committed = false;
      Map<String, dynamic>? reviewed;
      final client = (await tester.runAsync(
        () async => SupabaseClient(
          'https://example.invalid',
          'test',
          httpClient: MockClient((request) async {
            final rpc = request.url.pathSegments.last;
            var status = 200;
            Object body;
            switch (rpc) {
              case 'get_import_templates':
                body = {
                  'template_version': 1,
                  'fields': {
                    'EXPENSE_DRAFT': ['row_key', 'notes'],
                  },
                  'offices': [
                    {'code': 'KHI', 'name': 'Karachi'},
                  ],
                  'category_codes': [],
                };
              case 'list_import_expense_drafts':
                body = committed
                    ? [
                        {
                          'payload': {
                            'effective_date': '2026-12-05',
                            'amount': '500.00',
                            'reason': 'Diesel for Karachi departure',
                          },
                          'category': {'name': 'Diesel'},
                          'vehicle': {'registration': 'KHI-801'},
                        },
                      ]
                    : [];
              case 'validate_import':
                reviewed =
                    (jsonDecode(request.body) as Map)['command']
                        as Map<String, dynamic>;
                body = {
                  'review_token': 'review-1',
                  'errors': [],
                  'warnings': [],
                  'rows': [
                    {
                      'kind': 'EXPENSE_DRAFT',
                      'row_key': 'EXP-FUEL-001',
                      'values': {},
                    },
                  ],
                };
              case 'commit_import':
                attempts.add(jsonDecode(request.body) as Map<String, dynamic>);
                if (attempts.length == 1) {
                  status = 403;
                  body = {'code': '42501', 'message': 'FORBIDDEN'};
                } else {
                  committed = await commit.future;
                  body = {'committed': committed, 'rows': []};
                }
              default:
                fail('Unexpected RPC: $rpc');
            }
            return http.Response(
              jsonEncode(body),
              status,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }),
        ),
      ))!;
      addTearDown(client.dispose);
      final inner = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            key: inner,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Home')),
            ),
          ),
        ),
      );
      inner.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => ImportWorkspace(
            client: client,
            offices: const [],
            guard: (w) => w,
            files: _WorkbookFiles(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(TextButton, 'Choose XLSX'));
        for (var attempt = 0; attempt < 100; attempt++) {
          await tester.pump();
          if (find.text('Read 1 rows.').evaluate().isNotEmpty) return;
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Read 1 rows.'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Validate and preview'));
      await tester.pumpAndSettle();
      expect(find.text('EXPENSE_DRAFT EXP-FUEL-001'), findsOneWidget);

      Future<void> openConfirmation() async {
        await tester.tap(
          find.widgetWithText(FilledButton, 'Confirm reviewed import'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
      }

      await openConfirmation();
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(attempts, isEmpty);
      expect(find.byType(ImportWorkspace), findsOneWidget);

      await openConfirmation();
      final confirm = find.widgetWithText(FilledButton, 'Confirm import');
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(find.textContaining('office access'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(confirm);
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(attempts, [
        {
          'command': reviewed,
          'review_token': 'review-1',
          'confirm_overlap': false,
        },
        {
          'command': reviewed,
          'review_token': 'review-1',
          'confirm_overlap': false,
        },
      ]);
      commit.complete(true);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.textContaining('Import committed.'), findsOneWidget);
      expect(
        find.textContaining('Diesel for Karachi departure'),
        findsOneWidget,
      );
      expect(find.text('Home'), findsNothing);
    },
  );
}
