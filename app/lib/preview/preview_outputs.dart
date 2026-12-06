import '../app/bilingual.dart';
import '../features/reports/authorized_output.dart';
import '../features/reports/bilingual_output.dart';
import '../features/reports/report_repository.dart';

/// Synthetic reporting fixtures used by the standalone design preview.
class PreviewOutputs {
  static const fixtures = [
    (
      vehicle: 'vehicle-1',
      plate: 'DEMO-TKA-482',
      trip: '00000000-0000-4000-8000-000000000115',
      number: 'TRP-000115',
      day: '2026-11-21',
      from: 'office-khi',
      to: 'office-lhe',
      customer: 'party-1',
      owner: 'party-3',
      broker: 'party-6',
      holder: 'party-7',
      fare: 18500000,
      cost: 4100000,
      paid: 10000000,
    ),
    (
      vehicle: 'vehicle-2',
      plate: 'DEMO-JZ-9031',
      trip: '00000000-0000-4000-8000-000000000117',
      number: 'TRP-000117',
      day: '2026-11-25',
      from: 'office-khi',
      to: 'office-isb',
      customer: 'party-2',
      owner: 'party-4',
      broker: 'party-6',
      holder: 'party-6',
      fare: 23500000,
      cost: 5000000,
      paid: 11500000,
    ),
    (
      vehicle: 'vehicle-3',
      plate: 'DEMO-LES-2207',
      trip: '00000000-0000-4000-8000-000000000116',
      number: 'TRP-000116',
      day: '2026-11-24',
      from: 'office-lhe',
      to: 'office-khi',
      customer: 'party-1',
      owner: 'party-5',
      broker: 'party-6',
      holder: 'party-7',
      fare: 13000000,
      cost: 3100000,
      paid: 9000000,
    ),
  ];
  static const names = {
    'party-1': 'Demo Motors (Pvt) Ltd',
    'party-2': 'ڈیمو آٹوز',
    'party-3': 'Demo Owner A',
    'party-4': 'ڈیمو مالک ب',
    'party-5': 'Demo Owner C',
    'party-6': 'Demo Broker',
    'party-7': 'Demo Driver',
  };
  static const offices = {
    'office-khi': 'Karachi',
    'office-lhe': 'Lahore',
    'office-isb': 'Islamabad',
  };
  static const labels = {
    'scope': 'Scope',
    'period': 'Period',
    'generated_at': 'Generated at',
    'recipient_name': 'Recipient',
    'record_name': 'Record',
    'trip_number': 'Trip number',
    'vehicle_registration': 'Vehicle registration',
    'dispatch_date': 'Dispatch date',
    'receipt_amount': 'Receipt amount',
    'invoice_total': 'Invoice total',
    'company_name': 'Company',
    'issuer_name': 'Issuer',
    'document_number': 'Document number',
    'document_date': 'Document date',
    'payment_date': 'Payment date',
    'allocation_amount': 'Allocation amount',
  };
  static const identity = ['scope', 'period', 'generated_at', 'recipient_name'];
  static const documents = [
    'company_name',
    'issuer_name',
    'document_number',
    'document_date',
  ];
  static const moneyKeys = {
    'customer_fare',
    'vehicle_cost',
    'operating_profit',
    'owner_earnings',
    'owner_cost',
    'owner_profit',
    'owner_due',
    'customer_outstanding',
    'receipts',
    'brokerage',
    'brokerage_due',
    'custody',
    'invoice_total',
    'receipt_amount',
    'allocation_amount',
  };

  static String money(int paisa) =>
      '${paisa ~/ 100}.${(paisa % 100).toString().padLeft(2, '0')}';

  static String balance(String? party, Map filters, {required bool owner}) {
    final office = filters['office_id'];
    final asOf = filters['to'] as String? ?? '9999-12-31';
    var total = 0;
    for (final row in fixtures) {
      if ((party == null || party == (owner ? row.owner : row.customer)) &&
          row.day.compareTo(asOf) <= 0 &&
          (office == null || office == row.from || office == row.to) &&
          (filters['vehicle_id'] == null ||
              row.vehicle == filters['vehicle_id']) &&
          (filters['owner_id'] == null || row.owner == filters['owner_id']) &&
          (filters['trip_id'] == null || row.trip == filters['trip_id'])) {
        total += owner ? row.fare - row.fare ~/ 10 : row.fare - row.paid;
      }
    }
    return money(total);
  }

  static Iterable<({String trip, String number, String plate, int paid})>
  _heldMoneyRows(Map filters, {String? holder}) {
    final asOf = filters['to'] as String? ?? '9999-12-31';
    final office = filters['office_id'];
    return [
      for (final row in fixtures)
        if ((holder == null || row.holder == holder) &&
            row.day.compareTo(asOf) <= 0 &&
            (office == null || office == row.from || office == row.to))
          (
            trip: row.trip,
            number: row.number,
            plate: row.plate,
            paid: row.paid,
          ),
    ];
  }

  static String totalHeldMoney(Map filters) =>
      money(_heldMoneyRows(filters).fold(0, (total, row) => total + row.paid));

  static Map<String, dynamic> heldMoney(Map params) {
    final filters = params['filters'] as Map;
    final asOf = filters['to'] as String;
    final offset = params['page_offset'] as int? ?? 0;
    final selected = _heldMoneyRows(
      filters,
      holder: params['holder_id'] as String,
    );
    return {
      'scope': offices[filters['office_id']] ?? 'All offices',
      'as_of': asOf,
      'total': money(selected.fold(0, (total, row) => total + row.paid)),
      'has_more': selected.length > offset + 50,
      'rows': [
        for (final row in selected.skip(offset).take(50))
          {
            'trip_id': row.trip,
            'trip_number': row.number,
            'registration': row.plate,
            'amount': money(row.paid),
          },
      ],
    };
  }

  static Map<String, dynamic> field(String key, Set<String> headers) => {
    'field_key': key,
    'label': labels[key] ?? reportLabels[key]!,
    'field_group': moneyKeys.contains(key) ? 'Balances' : 'Identity',
    'value_type': moneyKeys.contains(key)
        ? 'MONEY'
        : key.endsWith('_date')
        ? 'DATE'
        : 'TEXT',
    'header': headers.contains(key),
    'required': headers.contains(key) || key == 'record_name',
  };

  static Map<String, dynamic> catalogue(String report, String recipient) {
    final header = <String>{...identity};
    if (report == 'CUSTOMER_INVOICE') {
      header.addAll([...documents, 'invoice_total']);
    }
    if (report == 'PAYMENT_RECEIPT') {
      header.addAll([...documents, 'receipt_amount']);
    }
    final metrics = switch (recipient) {
      'OWNER' => ['owner_earnings', 'owner_cost', 'owner_profit', 'owner_due'],
      'CUSTOMER' => ['customer_fare', 'receipts', 'customer_outstanding'],
      'BROKER' => ['brokerage', 'brokerage_due', 'custody'],
      _ => [
        'customer_fare',
        'vehicle_cost',
        'operating_profit',
        'owner_due',
        'customer_outstanding',
      ],
    };
    final fields = [
      ...header,
      'record_name',
      if (report != 'MONTHLY_VEHICLE') 'trip_number',
      'vehicle_registration',
      'dispatch_date',
      if (report == 'PAYMENT_RECEIPT') ...[
        'payment_date',
        'allocation_amount',
      ] else
        ...metrics,
    ];
    return {
      'fields': [for (final key in fields) field(key, header)],
      'defaults': [
        for (final key in fields)
          if (key != 'trip_number' &&
              !(report == 'MONTHLY_VEHICLE' &&
                  ['dispatch_date', 'vehicle_registration'].contains(key)))
            key,
      ],
    };
  }

  static Map<String, dynamic> prepare(Map command, {bool export = false}) {
    final report = command['report_kind'] as String;
    final recipient = command['recipient_kind'] as String;
    final party = command['recipient_id'];
    final filters = command['filters'] as Map? ?? const {};
    final search = (filters['search'] as String? ?? '').toLowerCase();
    final lifetime = report == 'TRIP_PROFIT' || report == 'CUSTOMER_INVOICE';
    final isPayment = report == 'PAYMENT_RECEIPT';
    final selected = (command['field_order'] as List).cast<String>();
    final fields = (catalogue(report, recipient)['fields'] as List).cast<Map>();
    final ordered = selected
        .map((key) => fields.singleWhere((f) => f['field_key'] == key))
        .toList();
    final options = command['format_options'] as Map? ?? const {};
    final raw = <Map<String, dynamic>>[];
    final totals = <String, int>{};
    for (final f in fixtures) {
      if (!lifetime &&
          (f.day.compareTo(filters['from'] as String? ?? '0000') < 0 ||
              f.day.compareTo(filters['to'] as String? ?? '9999') > 0)) {
        continue;
      }
      if (!([null, f.vehicle].contains(filters['vehicle_id']) &&
          [null, f.owner].contains(filters['owner_id']) &&
          [null, f.trip].contains(filters['trip_id']) &&
          [null, f.from, f.to].contains(filters['office_id']))) {
        continue;
      }
      if (!'${f.number} ${f.plate} ${names[f.owner]}'.toLowerCase().contains(
        search,
      )) {
        continue;
      }
      if (isPayment && command['event_id'] != 'payment-${f.trip}') continue;
      if (recipient != 'INTERNAL' &&
          party !=
              switch (recipient) {
                'OWNER' => f.owner,
                'BROKER' => f.broker,
                _ => f.customer,
              }) {
        continue;
      }
      final amounts = isPayment
          ? {'receipt_amount': f.paid, 'allocation_amount': f.paid}
          : {
              'customer_fare': f.fare,
              'receipts': f.paid,
              'customer_outstanding': f.fare - f.paid,
              'vehicle_cost': f.cost,
              'operating_profit': f.fare - f.fare ~/ 10 - f.cost,
              'owner_earnings': f.fare * 9 ~/ 10,
              'owner_cost': f.cost,
              'owner_profit': f.fare * 9 ~/ 10 - f.cost,
              'owner_due': f.fare * 9 ~/ 10,
              'brokerage': f.fare ~/ 10,
              'brokerage_due': f.fare ~/ 10,
              'custody': recipient == 'BROKER' && party != f.holder
                  ? 0
                  : f.paid,
              if (report == 'CUSTOMER_INVOICE') 'invoice_total': f.fare,
            };
      for (final key in amounts.keys.where(
        (key) => fields.any((f) => f['field_key'] == key),
      )) {
        totals.update(
          key,
          (value) => value + amounts[key]!,
          ifAbsent: () => amounts[key]!,
        );
      }
      raw.add({
        'record_name': report == 'MONTHLY_VEHICLE' ? f.plate : f.number,
        'trip_number': f.number,
        'vehicle_registration': f.plate,
        'dispatch_date': f.day,
        'payment_date': f.day,
        for (final entry in amounts.entries) entry.key: money(entry.value),
      });
    }
    final offset = export ? 0 : (command['page_offset'] as int? ?? 0);
    final rows = raw.skip(offset).take(export ? raw.length : 50);
    final scope = offices[filters['office_id']];
    final summaries = fields
        .where((f) => totals.containsKey(f['field_key']))
        .toList();
    final result = <String, dynamic>{
      'schema_version': 1,
      'template_version': 2,
      'issued': false,
      'report_kind': report,
      'recipient_kind': recipient,
      'fields': ordered,
      'field_order': selected,
      'summary_fields': summaries,
      'format_options': {
        'orientation': 'AUTO',
        'sheet_name': 'Records',
        ...options,
      },
      'metadata': {
        'scope': scope ?? 'All offices',
        'offices': scope == null ? offices.values.toList() : [scope],
        'period': lifetime
            ? 'Trip lifetime'
            : "${filters['from']} to ${filters['to']}",
        'generated_at': DateTime.now().toUtc().toIso8601String(),
        'recipient_name': names[party] ?? 'Internal',
        if (report == 'CUSTOMER_INVOICE' || isPayment) ...{
          'company_name': 'Karvaan Demo Transport',
          'issuer_name': 'Demo Administrator',
          'document_number': 'Not issued — preview',
          'document_date': DateTime.now()
              .toUtc()
              .add(const Duration(hours: 5))
              .toIso8601String()
              .substring(0, 10),
        },
        for (final key in ['invoice_total', 'receipt_amount'])
          if (totals.containsKey(key)) key: money(totals[key]!),
      },
      'totals': {for (final e in totals.entries) e.key: money(e.value)},
      'row_count': raw.length,
      'page_offset': offset,
      'page_size': 50,
      'has_more': !export && raw.length > offset + 50,
      'rows': [
        for (final row in rows)
          {
            for (final f in ordered.where((f) => f['header'] == false))
              f['field_key']: row[f['field_key']],
          },
      ],
    };
    if (export) {
      result['presentation'] = {
        'version': 2,
        'font_set': 'noto-karvaan-20261013',
        'brand': pair('Karvaan'),
        'title': pair('${outputTitles[report]} - not issued'),
        'fields': {
          for (final f in ordered) f['field_key']: pair(f['label'] as String),
        },
        'summaries': {
          for (final f in summaries) f['field_key']: pair(f['label'] as String),
        },
        'frames': {
          for (final key in BilingualOutput.frameKeys)
            key: pair(frameLabels[key]!),
        },
        'date_bases': <String, dynamic>{},
      };
    }
    return result;
  }

  static Map<String, String> pair(String en) {
    final value = ownedMessage(en);
    final title = ownedMessage(en.replaceFirst(' - not issued', ''));
    final ur = switch (en) {
      'Period' => 'مدت',
      'Issuer' => 'جاری کرنے والا',
      'Invoice total' => 'بل کی کل رقم',
      'Receipt amount' => 'رسید کی رقم',
      'Summary' => 'خلاصہ',
      'Row' => 'قطار',
      'Records' => 'ریکارڈ',
      'Totals · {0} records' => 'کل · {0} ریکارڈ',
      _ when en.endsWith(' - not issued') && title.ur.isNotEmpty =>
        '${title.ur} · غیر جاری شدہ',
      _ => value.ur,
    };
    return {'en': en, 'ur': ur.isEmpty ? en : ur};
  }

  static const frameLabels = {
    'offices': 'Offices',
    'date_bases': 'Date bases',
    'currency': 'Currency',
    'records': 'Records',
    'supersedes': 'Supersedes',
    'row': 'Row',
    'summary': 'Summary',
    'no_records': 'No records in this period/scope',
    'selected': 'Selected columns',
    'page': 'Page {0} of {1}',
    'issued': 'Issued document',
    'live': 'Live report',
    'continuation': 'Continued',
    'precision': 'Amounts in PKR',
    'totals': 'Totals · {0} records',
  };

  static List<Map<String, dynamic>> receipts(Map params) => [
    for (final f in fixtures)
      if (params['recipient_kind'] == 'INTERNAL' ||
          params['recipient_id'] == f.customer)
        {
          'id': 'payment-${f.trip}',
          'label': '${f.number} · PKR ${money(f.paid)}',
        },
  ];
}
