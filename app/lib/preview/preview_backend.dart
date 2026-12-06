import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/auth/public_config.dart';
import '../features/auth/secure_session_storage.dart';
import '../features/auth/staff_session.dart';
import '../features/reports/authorized_output.dart';
import 'preview_outputs.dart';

/// Design-preview backend: answers the app's read RPCs with synthetic
/// records so every screen can be reviewed without a Supabase project.
/// Nothing here is reachable from `lib/main.dart`; it is compiled only
/// into the `lib/main_preview.dart` entrypoint. Writes are refused.
class PreviewBackend extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    Map<String, dynamic> params = const {};
    if (request is http.Request && request.body.isNotEmpty) {
      final decoded = jsonDecode(request.body);
      if (decoded is Map) params = Map<String, dynamic>.from(decoded);
    }
    const rpcPrefix = '/rest/v1/rpc/';
    if (path.startsWith(rpcPrefix)) {
      final result = _rpc(path.substring(rpcPrefix.length), params);
      if (result != null) return _json(request, 200, result);
    }
    if (path == '/rest/v1/expense_evidence' && request.method == 'GET') {
      return _json(request, 200, const []);
    }
    return _json(request, 400, {
      'message':
          'This is a read-only sample. Use a test database to save changes.',
      'code': 'PREVIEW',
    });
  }

  http.StreamedResponse _json(
    http.BaseRequest request,
    int status,
    Object body,
  ) {
    final bytes = utf8.encode(jsonEncode(body));
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      contentLength: bytes.length,
      request: request,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );
  }

  Object? _rpc(String name, Map<String, dynamic> params) => switch (name) {
    'list_trips' => _listTrips(params),
    'get_trip_detail' => _tripDetail('${params['trip_id']}'),
    'get_trip_defaults' => _tripDefaults(params),
    'review_trip_overlap' => {
      'review_token': 'sample-review',
      'overlaps': const [],
    },
    'get_trip_history' => {'rows': const []},
    'get_trip_financials' => _tripFinancials(params['trip_id']),
    'list_financial_history' => _financialHistory(params['trip_id']),
    'get_scoped_report' => _report('${params['report_kind']}', params),
    'get_party_held_money' => PreviewOutputs.heldMoney(params),
    'list_master_records' => _filterMasters(params),
    'list_expenses' => _expenses,
    'get_expense_claims' => const [],
    'list_issued_documents' => _listDocuments(params),
    'get_issued_document' => _issuedDocument(params['document_id']),
    'list_import_expense_drafts' => const [],
    'get_import_templates' => {
      'template_version': 1,
      'offices': _offices,
      'category_codes': _masters('CATEGORY'),
      'fields': const {
        'PARTY': [
          'row_key',
          'code',
          'display_name',
          'roles',
          'address',
          'phone',
          'email',
        ],
        'VEHICLE': ['row_key', 'registration', 'owner_code', 'driver_code'],
        'ROUTE': [
          'row_key',
          'code',
          'origin_label',
          'destination_label',
          'suggested_fare',
        ],
        'TRIP_DRAFT': [
          'row_key',
          'vehicle_code',
          'driver_code',
          'origin_code',
          'destination_code',
          'route_code',
          'load_kind',
          'planned_dispatch_date',
          'return_trip_code',
          'notes',
          'overlap_reason',
        ],
        'CONSIGNMENT_DRAFT': [
          'row_key',
          'trip_key',
          'customer_code',
          'broker_code',
          'car_count',
          'quoted_amount',
          'quote_mode',
          'commission_method',
          'commission_value',
          'pickup_stop_key',
          'drop_stop_key',
          'notes',
        ],
        'STOP': ['row_key', 'trip_key', 'position', 'stop_kind', 'address'],
        'CAR': [
          'row_key',
          'consignment_key',
          'identifier',
          'pickup_stop_key',
          'drop_stop_key',
        ],
        'EXPENSE_DRAFT': [
          'row_key',
          'vehicle_code',
          'trip_code',
          'trip_key',
          'office_code',
          'category_code',
          'expense_date',
          'amount',
          'payer_code',
          'cost_bearer_code',
          'funding_source',
          'notes',
        ],
      },
    },
    'get_output_catalogue' => PreviewOutputs.catalogue(
      params['report_kind'] as String,
      params['recipient_kind'] as String,
    ),
    'prepare_output' => PreviewOutputs.prepare(params),
    'prepare_output_export' => PreviewOutputs.prepare(
      params['command'] as Map,
      export: true,
    ),
    'list_output_presets' => const [],
    'list_output_receipts' => PreviewOutputs.receipts(params),
    'list_staff_accounts' => const [],
    'get_backup_status' => {
      'outcome': 'SUCCESS',
      'last_verified_success_at': '2026-11-25T21:10:00Z',
      'last_attempt_at': '2026-11-25T21:10:00Z',
      'schedule': const {},
      'metrics': const {},
    },
    _ => null,
  };

  static const _offices = [
    {'id': 'office-khi', 'code': 'KHI', 'name': 'Karachi'},
    {'id': 'office-lhe', 'code': 'LHE', 'name': 'Lahore'},
    {'id': 'office-isb', 'code': 'ISB', 'name': 'Islamabad'},
  ];

  static Map<String, dynamic> _trip(
    int n,
    String state,
    String origin,
    String destination,
    String registration,
    String owner,
    String date, {
    String? arrival,
    int cars = 6,
  }) => {
    'id': '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}',
    'trip_number': 'TRP-${n.toString().padLeft(6, '0')}',
    'state': state,
    'load_kind': 'LOADED',
    'registration': registration,
    'owner_name': owner,
    'origin_name': origin,
    'destination_name': destination,
    'planned_dispatch_date': date,
    'dispatch_date': state == 'DRAFT' ? null : date,
    'arrival_date': arrival,
    'return_of_trip_id': null,
    'car_count': cars,
    'created_at': '${date}T08:30:00Z',
    'notes': '',
  };

  static final _trips = [
    _trip(
      118,
      'DRAFT',
      'Karachi',
      'Lahore',
      'DEMO-TKA-482',
      'Demo Owner A',
      '2026-11-27',
    ),
    _trip(
      117,
      'DISPATCHED',
      'Karachi',
      'Islamabad',
      'DEMO-JZ-9031',
      'ڈیمو مالک ب',
      '2026-11-25',
      cars: 7,
    ),
    _trip(
      116,
      'DISPATCHED',
      'Lahore',
      'Karachi',
      'DEMO-LES-2207',
      'Demo Owner C',
      '2026-11-24',
      cars: 5,
    ),
    _trip(
      115,
      'ARRIVED',
      'Karachi',
      'Lahore',
      'DEMO-TKA-482',
      'Demo Owner A',
      '2026-11-21',
      arrival: '2026-11-23',
    ),
    _trip(
      114,
      'ARRIVED',
      'Islamabad',
      'Karachi',
      'DEMO-JZ-9031',
      'ڈیمو مالک ب',
      '2026-11-19',
      arrival: '2026-11-22',
      cars: 8,
    ),
    _trip(
      113,
      'ARRIVED',
      'Karachi',
      'Islamabad',
      'DEMO-LES-2207',
      'Demo Owner C',
      '2026-11-16',
      arrival: '2026-11-18',
    ),
    _trip(
      112,
      'CANCELLED',
      'Lahore',
      'Islamabad',
      'DEMO-TKA-482',
      'Demo Owner A',
      '2026-11-14',
      cars: 4,
    ),
    _trip(
      111,
      'ARRIVED',
      'Karachi',
      'Lahore',
      'DEMO-JZ-9031',
      'ڈیمو مالک ب',
      '2026-11-11',
      arrival: '2026-11-13',
    ),
  ];

  Map<String, dynamic> _listTrips(Map<String, dynamic> p) {
    final state = p['trip_state'] as String?;
    final search = '${p['search_text'] ?? ''}'.toLowerCase();
    final offset = (p['page_offset'] as int?) ?? 0;
    final office = p['office_id'];
    final city = PreviewOutputs.offices[office];
    final registration = _masters('VEHICLE')
        .where((row) => row['id'] == p['vehicle_id'])
        .firstOrNull?['registration'];
    final from = p['date_from'] as String?;
    final to = p['date_to'] as String?;
    final rows = _trips
        .where((t) {
          final day =
              (t['dispatch_date'] ?? t['planned_dispatch_date']) as String;
          return (state == null || t['state'] == state) &&
              (office == null ||
                  city == t['origin_name'] ||
                  city == t['destination_name']) &&
              (p['vehicle_id'] == null || registration == t['registration']) &&
              (from == null || day.compareTo(from) >= 0) &&
              (to == null || day.compareTo(to) <= 0) &&
              '${t['trip_number']} ${t['registration']} ${t['owner_name']}'
                  .toLowerCase()
                  .contains(search);
        })
        .skip(offset)
        .take(50)
        .toList();
    return {'scope': 'ALL_OFFICES', 'rows': rows};
  }

  Map<String, dynamic>? _tripDetail(String id) {
    final row = _trips.where((t) => t['id'] == id).firstOrNull;
    if (row == null) return null;
    final vehicle = const {
      'DEMO-TKA-482': 'vehicle-1',
      'DEMO-JZ-9031': 'vehicle-2',
      'DEMO-LES-2207': 'vehicle-3',
    }[row['registration']];
    String? officeFor(Object? city) => PreviewOutputs.offices.entries
        .where((entry) => entry.value == city)
        .firstOrNull
        ?.key;
    final fixture = PreviewOutputs.fixtures
        .where((f) => f.trip == id)
        .firstOrNull;
    Map<String, dynamic> consignment(
      String id,
      String party,
      int fare,
      int commission,
      int count,
    ) => {
      'id': id,
      'customer_name': PreviewOutputs.names[party],
      'customer_id': party,
      'state': 'ACTIVE',
      'car_count': count,
      'quoted_amount': PreviewOutputs.money(fare),
      'quote_mode': 'DEDUCTED',
      'commission_method': 'FIXED',
      'commission_value': PreviewOutputs.money(commission),
      'customer_charge': PreviewOutputs.money(fare),
      'commission': PreviewOutputs.money(commission),
      'owner_entitlement': PreviewOutputs.money(fare - commission),
      'pickup_stop_id': null,
      'drop_stop_id': null,
      'notes': '',
      'cars': const [],
    };
    final consignments = fixture == null
        ? [
            consignment('consignment-1', 'party-1', 18000000, 900000, 4),
            consignment('consignment-2', 'party-2', 13500000, 600000, 3),
          ]
        : [
            consignment(
              'consignment-1',
              fixture.customer,
              fixture.fare,
              fixture.fare ~/ 10,
              row['car_count'] as int,
            ),
          ];
    return {
      ...row,
      'vehicle_id': vehicle,
      'owner_id': PreviewOutputs.names.entries
          .where((entry) => entry.value == row['owner_name'])
          .firstOrNull
          ?.key,
      'version': 3,
      'driver_name': 'Demo Driver',
      'driver_id': 'party-7',
      'origin_office_id': officeFor(row['origin_name']),
      'destination_office_id': officeFor(row['destination_name']),
      'owner_snapshot': {'display_name': row['owner_name']},
      'route_snapshot': {'code': 'KHI-ISB'},
      'notes': '',
      'overlap_confirmed': false,
      'overlap_reason': null,
      'earnings_recognized': row['state'] != 'DRAFT',
      'linked_returns': const [],
      'stops': const [],
      'consignments': consignments,
      'can_cancel_consignment': false,
      'totals': {
        'customer_charge': fixture == null
            ? '315000.00'
            : PreviewOutputs.money(fixture.fare),
        'commission': fixture == null
            ? '15000.00'
            : PreviewOutputs.money(fixture.fare ~/ 10),
        'owner_entitlement': fixture == null
            ? '300000.00'
            : PreviewOutputs.money(fixture.fare - fixture.fare ~/ 10),
        'car_count': fixture == null ? 7 : row['car_count'],
      },
    };
  }

  Map<String, dynamic> _tripFinancials(Object? id) {
    final fixture = PreviewOutputs.fixtures
        .where((f) => f.trip == id)
        .firstOrNull;
    Map<String, dynamic> balance(String purpose, String party, int amount) => {
      'account_purpose': purpose,
      'party_id': party,
      'balance': amount < 0
          ? '-${PreviewOutputs.money(-amount)}'
          : PreviewOutputs.money(amount),
    };
    return {
      'scope': 'TRIP',
      'complete': true,
      'balances': [
        if (fixture != null) ...[
          balance(
            'CUSTOMER_RECEIVABLE',
            fixture.customer,
            fixture.fare - fixture.paid,
          ),
          balance(
            'OWNER_PAYABLE',
            fixture.owner,
            -(fixture.fare - fixture.fare ~/ 10),
          ),
          balance('CUSTODY_RECEIVABLE', fixture.holder, fixture.paid),
        ],
      ],
      'claims': fixture == null
          ? const []
          : [
              for (final (index, purpose, party, amount) in [
                (
                  1,
                  'CUSTOMER_RECEIVABLE',
                  fixture.customer,
                  fixture.fare - fixture.paid,
                ),
                (
                  2,
                  'OWNER_PAYABLE',
                  fixture.owner,
                  fixture.fare - fixture.fare ~/ 10,
                ),
                (3, 'CUSTODY_RECEIVABLE', fixture.holder, fixture.paid),
              ])
                {
                  'account_purpose': purpose,
                  'party_id': party,
                  'consignment_id': 'consignment-1',
                  'line_id':
                      '${fixture.trip.toString().substring(0, 24)}${fixture.number.substring(4).padLeft(10, '0')}0$index',
                  'effective_date': fixture.day,
                  'remaining': PreviewOutputs.money(amount),
                  'version': 1,
                },
            ],
    };
  }

  Map<String, dynamic> _tripDefaults(Map<String, dynamic> params) {
    final vehicle = _masters('VEHICLE')
        .where((row) => row['id'] == params['vehicle_id'])
        .firstOrNull;
    final route = _masters('ROUTE')
        .where((row) => row['id'] == params['route_id'])
        .firstOrNull;
    return {
      if (vehicle != null)
        'owner_snapshot': {'display_name': vehicle['current_owner_name']},
      'suggested_fare': route?['suggested_fare'],
    };
  }

  List<Map<String, dynamic>> _financialHistory(Object? trip) => [
    for (final fixture in PreviewOutputs.fixtures)
      if (fixture.trip == trip)
        {
          'kind': 'CUSTOMER_RECEIPT',
          'effective_date': fixture.day,
          'recorded_at': '${fixture.day}T10:00:00Z',
          'amount': PreviewOutputs.money(fixture.paid),
          'payer': PreviewOutputs.names[fixture.customer],
          'payee': PreviewOutputs.names[fixture.holder],
          'can_correct': false,
        },
  ];

  Map<String, dynamic> _report(String kind, Map<String, dynamic> params) {
    final filters = (params['filters'] as Map?) ?? const {};
    final kindForOutput = switch (kind) {
      'CLAIMS' => 'CUSTOMER_STATEMENT',
      'MONTHLY_OWNER' => 'OWNER_STATEMENT',
      _ => kind,
    };
    Map<String, dynamic> read(String recipient, [String? party]) =>
        PreviewOutputs.prepare({
          'report_kind': kindForOutput,
          'recipient_kind': recipient,
          'recipient_id': party,
          'filters': filters,
          'field_order': PreviewOutputs.catalogue(
            kindForOutput,
            recipient,
          )['defaults'],
        });
    final data = read('INTERNAL');
    final balances = <String, Map<String, String>>{};
    for (final entry in PreviewOutputs.names.entries) {
      final values = <String, String>{};
      for (final (metric, total) in [
        (
          'customer_outstanding',
          PreviewOutputs.balance(entry.key, filters, owner: false),
        ),
        ('owner_due', PreviewOutputs.balance(entry.key, filters, owner: true)),
        (
          'custody',
          PreviewOutputs.heldMoney({
                'holder_id': entry.key,
                'filters': {...filters, 'to': filters['to'] ?? '9999-12-31'},
              })['total']
              as String,
        ),
      ]) {
        if (total != '0.00') values[metric] = total;
      }
      if (values.isNotEmpty) balances[entry.key] = values;
    }
    final rows = <Map<String, dynamic>>[];
    if (kind == 'CLAIMS') {
      for (final entry in balances.entries) {
        rows.add({
          'id': entry.key,
          'name': PreviewOutputs.names[entry.key],
          'values': entry.value,
        });
      }
    } else if (kind == 'MONTHLY_OWNER') {
      for (final entry in PreviewOutputs.names.entries) {
        if (!const ['party-3', 'party-4', 'party-5'].contains(entry.key)) {
          continue;
        }
        final scoped = read('OWNER', entry.key);
        if (scoped['row_count'] == 0) continue;
        rows.add({
          'id': entry.key,
          'name': entry.value,
          'values': scoped['totals'],
        });
      }
    } else {
      for (final row in data['rows'] as List) {
        rows.add({
          'id': row['record_name'],
          'name': row['record_name'],
          'values': row,
        });
      }
    }
    return {
      'totals': {
        ...data['totals'] as Map,
        if (kind == 'MONTHLY_VEHICLE' || kind == 'CLAIMS') ...{
          'custody': PreviewOutputs.totalHeldMoney(filters),
          'customer_outstanding': PreviewOutputs.balance(
            null,
            filters,
            owner: false,
          ),
          'owner_due': PreviewOutputs.balance(null, filters, owner: true),
        },
      },
      'rows': rows,
      'row_count': rows.length,
      'has_more': false,
      'scope': data['metadata']['scope'],
      'offices': data['metadata']['offices'],
      'period': {'from': filters['from'], 'to': filters['to']},
      'lifetime': kind == 'TRIP_PROFIT',
      'generated_at': data['metadata']['generated_at'],
    };
  }

  List<Map<String, dynamic>> _filterMasters(Map<String, dynamic> params) {
    final search = (params['search_text'] as String? ?? '')
        .toLowerCase()
        .trim();
    return _masters('${params['kind']}')
        .where(
          (row) =>
              [
                'code',
                'name',
                'display_name',
                'registration',
                'origin_label',
                'destination_label',
              ].any(
                (key) =>
                    (row[key] as String? ?? '').toLowerCase().contains(search),
              ),
        )
        .skip(params['page_offset'] as int? ?? 0)
        .take(50)
        .toList();
  }

  Map<String, dynamic> _listDocuments(Map<String, dynamic> params) {
    final search = ((params['filters'] as Map?)?['search'] as String? ?? '')
        .toLowerCase()
        .trim();
    return {
      'rows': [
        for (final row in _documents)
          if ('${row['permanent_number']} ${row['recipient']}'
              .toLowerCase()
              .contains(search))
            row,
      ],
      'has_more': false,
    };
  }

  Map<String, dynamic>? _issuedDocument(Object? id) {
    final doc = _documents.where((row) => row['id'] == id).firstOrNull;
    if (doc == null) return null;
    final invoice = id == 'document-3';
    final report = invoice ? 'CUSTOMER_INVOICE' : 'OWNER_STATEMENT';
    final recipient = invoice ? 'CUSTOMER' : 'OWNER';
    final party = invoice
        ? 'party-1'
        : id == 'document-2'
        ? 'party-4'
        : 'party-3';
    final snapshot = PreviewOutputs.prepare({
      'report_kind': report,
      'recipient_kind': recipient,
      'recipient_id': party,
      'filters': {
        'from': '2026-11-01',
        'to': '2026-11-30',
        if (invoice) 'trip_id': PreviewOutputs.fixtures.first.trip,
      },
      'field_order': PreviewOutputs.catalogue(report, recipient)['defaults'],
    }, export: true);
    snapshot['metadata'] = <String, dynamic>{
      ...Map<String, dynamic>.from(snapshot['metadata'] as Map),
      'document_number': doc['permanent_number'],
      'document_date': (doc['issued_at'] as String).substring(0, 10),
      'generated_at': doc['issued_at'],
    };
    snapshot['issued'] = true;
    (snapshot['presentation'] as Map)['title'] = PreviewOutputs.pair(
      outputTitles[report]!,
    );
    final canonical = jsonEncode(snapshot);
    return {
      ...doc,
      'snapshot': snapshot,
      'canonical_content': canonical,
      'content_digest': sha256.convert(utf8.encode(canonical)).toString(),
      'can_supersede': false,
      if (doc['superseded'] == true) 'superseded_by_number': 'DOC-2026-0042',
    };
  }

  List<Map<String, dynamic>> _masters(String kind) => switch (kind) {
    'OFFICE' => [
      for (final o in _offices) {...o, 'version': 1, 'archived_at': null},
    ],
    'PARTY' => [
      for (final (i, name) in const [
        'Demo Motors (Pvt) Ltd',
        'ڈیمو آٹوز',
        'Demo Owner A',
        'ڈیمو مالک ب',
        'Demo Owner C',
        'Demo Broker',
        'Demo Driver',
      ].indexed)
        {
          'id': 'party-${i + 1}',
          'version': 1,
          'code': 'P-${(i + 1).toString().padLeft(3, '0')}',
          'display_name': name,
          'roles': i < 2
              ? ['CUSTOMER']
              : i < 5
              ? ['OWNER']
              : i == 5
              ? ['BROKER']
              : ['DRIVER'],
          'archived_at': null,
        },
    ],
    'VEHICLE' => [
      for (final (i, reg) in const [
        'DEMO-TKA-482',
        'DEMO-JZ-9031',
        'DEMO-LES-2207',
      ].indexed)
        {
          'id': 'vehicle-${i + 1}',
          'version': 1,
          'registration': reg,
          'current_owner_id': 'party-${i + 3}',
          'current_owner_name': PreviewOutputs.names['party-${i + 3}'],
          'default_driver_id': 'party-7',
          'default_driver_name': 'Demo Driver',
          'archived_at': null,
        },
    ],
    'ROUTE' => const [
      {
        'id': 'route-1',
        'version': 1,
        'code': 'KHI-LHE',
        'origin_label': 'Karachi',
        'destination_label': 'Lahore',
        'suggested_fare': '45000.00',
        'archived_at': null,
      },
      {
        'id': 'route-2',
        'version': 1,
        'code': 'KHI-ISB',
        'origin_label': 'Karachi',
        'destination_label': 'Islamabad',
        'suggested_fare': '52000.00',
        'archived_at': null,
      },
    ],
    'CATEGORY' => [
      for (final (i, name) in const [
        'Diesel',
        'Tolls',
        'Driver allowance',
        'Repairs',
        'Tyres',
      ].indexed)
        {
          'id': 'category-${i + 1}',
          'version': 1,
          'name': name,
          'code': ['DIESEL', 'TOLLS', 'DRIVER', 'REPAIRS', 'TYRES'][i],
          'archived_at': null,
        },
    ],
    'COMPANY' => const [
      {
        'id': 'company-1',
        'version': 1,
        'name': 'Karvaan Demo Carriers',
        'address': 'Synthetic address, Karachi',
        'phone': '',
        'email': '',
        'archived_at': null,
      },
    ],
    _ => const [],
  };

  static final _expenses = [
    for (final (index, fixture) in PreviewOutputs.fixtures.indexed)
      {
        'id': 'expense-${index + 1}',
        'expense_date': fixture.day,
        'trip_id': index == 0 ? null : fixture.trip,
        'vehicle_id': fixture.vehicle,
        'amount': PreviewOutputs.money(fixture.cost),
        'notes': ['Tyres', 'Diesel', 'Tolls'][index],
        'funding_source': index == 1 ? 'HELD_TRIP_FUNDS' : 'PERSONAL_FUNDS',
        'effective': true,
      },
    {
      'id': 'expense-4',
      'expense_date': '2026-11-21',
      'trip_id': PreviewOutputs.fixtures.first.trip,
      'amount': '8600.00',
      'notes': 'Driver allowance',
      'funding_source': 'PERSONAL_FUNDS',
      'effective': false,
      'replaces_expense_id': null,
      'correction_reason': null,
    },
  ];

  static const _documents = [
    {
      'id': 'document-3',
      'permanent_number': 'DOC-2026-0043',
      'recipient': 'Demo Motors (Pvt) Ltd',
      'issued_at': '2026-11-24T10:12:00Z',
      'issuer': 'Demo Administrator',
      'superseded': false,
    },
    {
      'id': 'document-2',
      'permanent_number': 'DOC-2026-0042',
      'recipient': 'ڈیمو مالک ب',
      'issued_at': '2026-11-22T15:40:00Z',
      'issuer': 'Demo Administrator',
      'superseded': false,
    },
    {
      'id': 'document-1',
      'permanent_number': 'DOC-2026-0041',
      'recipient': 'Demo Owner A',
      'issued_at': '2026-11-19T09:05:00Z',
      'issuer': 'Demo Administrator',
      'superseded': true,
    },
  ];
}

/// A signed-in session that never contacts a backend. Any username and
/// password signs in as the synthetic administrator.
class PreviewSession extends StaffSession {
  PreviewSession._(super.client, super.config, super.storage) {
    profile = Map.of(_administrator);
  }

  factory PreviewSession() => PreviewSession._(
    SupabaseClient(
      'http://preview.invalid',
      'preview',
      httpClient: PreviewBackend(),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    ),
    const PublicConfig(
      environment: 'local',
      url: 'http://preview.invalid',
      key: 'preview',
      businessId: '00000000-0000-4000-8000-000000000000',
    ),
    SecureSessionStorage(namespace: 'preview', keyPrefix: 'karvaan.preview'),
  );

  static const _administrator = <String, dynamic>{
    'id': 'preview-admin',
    'role': 'ADMIN',
    'display_name': 'Demo Administrator',
    'must_change_password': false,
    'version': 1,
    'offices': PreviewBackend._offices,
  };

  @override
  Future<void> refresh() async {}

  @override
  Future<void> signIn(String username, String password) async {
    profile = Map.of(_administrator);
    error = null;
    notifyListeners();
  }

  @override
  Future<void> signOut() async {
    profile = null;
    notifyListeners();
  }

  @override
  Future<void> changePassword(String current, String next) => signOut();

  @override
  Future<dynamic> command(Map<String, dynamic> body) async =>
      throw StateError('Design preview: account changes are disabled.');

  @override
  Future<List<Map<String, dynamic>>> accounts() async => const [];
}
