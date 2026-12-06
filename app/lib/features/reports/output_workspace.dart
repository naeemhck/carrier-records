import '../../app/karvaan_typography.dart';

import 'package:carrier_records/app/karvaan_choice_field.dart';
import 'package:carrier_records/app/bilingual.dart';
import 'package:flutter/material.dart';

import '../../app/karvaan_design.dart';
import '../../app/shell_header.dart';
import '../../app/task_design.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/domain/business_date.dart';
import '../masters/master_repository.dart';
import '../trips/trip_repository.dart';
import '../trips/trip_workspace.dart';
import 'output_repository.dart';
import '../../app/karvaan_components.dart';
import 'authorized_output.dart' show integerKeys, isBalanceDueKey, outputTitles;
import 'bilingual_output.dart' show InvoiceLanguage, invoiceMetadataInUrdu;
import 'document_repository.dart';
import 'document_workspace.dart';
import 'output_export_service.dart';
import 'output_file_actions.dart';

const outputReports = {
  'MONTHLY_VEHICLE': 'Vehicle monthly',
  'OWNER_STATEMENT': 'Owner statement',
  'BROKER_MONTHLY': 'Broker monthly',
  'CUSTOMER_STATEMENT': 'Customer statement',
  'TRIP_PROFIT': 'Lifetime trip profit',
  'CUSTOMER_INVOICE': 'Customer invoice preview',
  'PAYMENT_RECEIPT': 'Payment receipt preview',
};
String outputError(Object error) => error is FormatException
    ? error.message
    : error is PostgrestException && error.code == 'PT409'
    ? 'Preset changed. Reload presets and review before saving again.'
    : 'Unable to prepare output or manage preset. Check the required filters and current permission, then retry.';

class OutputWorkspace extends StatefulWidget {
  const OutputWorkspace({
    super.key,
    required this.commands,
    required this.masters,
    required this.trips,
    required this.offices,
    required this.administrator,
    this.guard = unguardedTrip,
    this.documents,
    this.exporter,
    this.initialCommand,
    this.supersedesId,
    this.openPartyPayment,
    this.previewOnOpen = false,
    this.documentFirst = false,
    this.onCompanySetup,
  });
  final OutputCommands commands;
  final MasterRepository masters;
  final TripRepository trips;
  final List<Map<String, dynamic>> offices;
  final bool administrator;
  final Widget Function(Widget) guard;
  final DocumentCommands? documents;
  final OutputExportService? exporter;
  final Map<String, dynamic>? initialCommand;
  final String? supersedesId;
  final bool previewOnOpen;
  final bool documentFirst;
  final VoidCallback? onCompanySetup;
  final Future<void> Function(
    String trip,
    String party,
    String name,
    String role,
  )?
  openPartyPayment;
  @override
  State<OutputWorkspace> createState() => _OutputWorkspaceState();
}

class _OutputWorkspaceState extends State<OutputWorkspace> {
  String report = 'MONTHLY_VEHICLE',
      recipient = 'INTERNAL',
      orientation = 'AUTO';
  String? party,
      partyName,
      office,
      vehicle,
      vehicleName,
      owner,
      ownerName,
      trip,
      tripName,
      event,
      eventName,
      presetId;
  late final from = TextEditingController(
    text:
        '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-01',
  );
  late final to = TextEditingController(
    text: DateTime(
      DateTime.now().year,
      DateTime.now().month + 1,
      0,
    ).toIso8601String().substring(0, 10),
  );
  final search = TextEditingController(),
      sheet = TextEditingController(text: 'Records');
  OutputSelection? selection;
  KarvaanLanguageMode invoiceLanguage = KarvaanLanguageMode.bilingual;
  List<Map<String, dynamic>> presets = [];
  Map<String, dynamic>? preview;
  String? error;
  Bilingual? validationMessage;
  bool busy = false;
  bool setupRequired = false;
  bool get isDocument =>
      report == 'CUSTOMER_INVOICE' || report == 'PAYMENT_RECEIPT';
  bool get needsTrip => report == 'TRIP_PROFIT' || report == 'CUSTOMER_INVOICE';
  bool get needsPayment => report == 'PAYMENT_RECEIPT';
  String get today => DateTime.now()
      .toUtc()
      .add(const Duration(hours: 5))
      .toIso8601String()
      .substring(0, 10);
  Map<String, dynamic> get filters => {
    'from': needsTrip ? today : from.text.trim(),
    'to': needsTrip ? today : to.text.trim(),
    'office_id': office,
    'vehicle_id': vehicle,
    'owner_id': owner,
    'trip_id': trip,
    'search': search.text.trim(),
  };
  @override
  void initState() {
    super.initState();
    if (widget.documentFirst) {
      report = 'CUSTOMER_INVOICE';
      recipient = 'CUSTOMER';
    }
    final initial = widget.initialCommand;
    if (initial != null) {
      report = initial['report_kind'] as String;
      recipient = initial['recipient_kind'] as String;
      party = initial['recipient_id'] as String?;
      final f = initial['filters'] as Map;
      from.text = f['from'] as String? ?? from.text;
      to.text = f['to'] as String? ?? to.text;
      office = f['office_id'] as String?;
      vehicle = f['vehicle_id'] as String?;
      owner = f['owner_id'] as String?;
      trip = f['trip_id'] as String?;
      search.text = f['search'] as String? ?? '';
      event = initial['event_id'] as String?;
      partyName =
          initial['recipient_name'] as String? ??
          (party == null ? null : 'Saved document recipient');
      vehicleName = initial['vehicle_name'] as String?;
      ownerName = initial['owner_name'] as String?;
      tripName =
          initial['trip_name'] as String? ??
          (trip == null ? null : 'Saved document trip');
      eventName =
          initial['event_name'] as String? ??
          (event == null ? null : 'Saved document payment');
    }
    load(restoreInitial: true).then((_) {
      if (mounted && widget.previewOnOpen && selection != null) prepare();
    });
  }

  @override
  void dispose() {
    from.dispose();
    to.dispose();
    search.dispose();
    sheet.dispose();
    super.dispose();
  }

  List<String> get recipients => switch (report) {
    'OWNER_STATEMENT' || 'MONTHLY_VEHICLE' => ['INTERNAL', 'OWNER'],
    'BROKER_MONTHLY' => ['INTERNAL', 'BROKER'],
    'CUSTOMER_STATEMENT' => ['INTERNAL', 'CUSTOMER'],
    'CUSTOMER_INVOICE' => ['CUSTOMER'],
    _ => ['INTERNAL', 'CUSTOMER', 'OWNER', 'BROKER'],
  };
  Future<void> load({bool restoreInitial = false}) async {
    setState(() {
      busy = true;
      selection = null;
      preview = null;
      error = null;
      setupRequired = false;
      presetId = null;
    });
    try {
      final c = await widget.commands.catalogue(report, recipient);
      final p = await widget.commands.presets(report, recipient);
      if (!mounted) return;
      setState(() {
        selection = OutputSelection(c);
        presets = p;
        orientation = 'AUTO';
        sheet.text = 'Records';
        if (restoreInitial && widget.initialCommand?['field_order'] != null) {
          selection!.load(
            (widget.initialCommand!['field_order'] as List).cast<String>(),
          );
          orientation =
              widget.initialCommand!['format_options']['orientation'] ?? 'AUTO';
          sheet.text =
              widget.initialCommand!['format_options']['sheet_name'] ??
              'Records';
        }
      });
    } catch (e) {
      if (mounted) setState(() => error = outputError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void changed() {
    setState(() {
      preview = null;
      error = null;
      validationMessage = null;
      setupRequired = false;
    });
  }

  Future<void> pick(String kind) async {
    final rows = await showDialog<Map<String, dynamic>>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (_) => widget.guard(
        _OutputChoice(
          commands: widget.commands,
          masters: widget.masters,
          trips: widget.trips,
          kind: kind,
          recipient: recipient,
          party: party,
          filters: filters,
        ),
      ),
    );
    if (rows == null || !mounted) return;
    setState(() {
      switch (kind) {
        case 'RECIPIENT':
          party = rows['id'];
          partyName = rows['label'];
          event = eventName = null;
        case 'VEHICLE':
          vehicle = rows['id'];
          vehicleName = rows['label'];
        case 'OWNER':
          owner = rows['id'];
          ownerName = rows['label'];
        case 'TRIP':
          trip = rows['id'];
          tripName = rows['label'];
          event = eventName = null;
        case 'RECEIPT':
          event = rows['id'];
          eventName = rows['label'];
      }
      preview = null;
      validationMessage = null;
    });
  }

  Bilingual? validationError() {
    if (recipient != 'INTERNAL' && party == null) return L10n.selectRecipient;
    if (needsTrip && trip == null) {
      return const Bilingual(
        'output.tripRequired',
        'Select a trip for this report.',
        'اس رپورٹ کے لیے ٹرپ منتخب کریں۔',
      );
    }
    if (needsPayment && event == null) return L10n.selectActualPaymentReceipt;
    if (needsTrip) return null;
    try {
      final first = BusinessDate.parse(from.text.trim());
      final last = BusinessDate.parse(to.text.trim());
      if (first.compareTo(last) <= 0) return null;
    } on FormatException {
      // Both dates are required by the report service.
    }
    return const Bilingual(
      'output.periodInvalid',
      'Choose a valid start and end date.',
      'درست ابتدائی اور آخری تاریخ منتخب کریں۔',
    );
  }

  Map<String, dynamic> get command => {
    'report_kind': report,
    'recipient_kind': recipient,
    'recipient_id': party,
    'filters': filters,
    'field_order': List.of(selection!.order),
    'format_options': {
      'orientation': orientation,
      'sheet_name': sheet.text.trim(),
    },
    'preset_id': presetId,
    'event_id': event,
  };

  Future<void> prepare({int start = 0}) async {
    final invalid = validationError();
    if (invalid != null) {
      setState(() => validationMessage = invalid);
      return;
    }
    final request = command;
    setState(() {
      busy = true;
      validationMessage = null;
      if (start == 0) preview = null;
      error = null;
      setupRequired = false;
    });
    try {
      final data = await widget.commands.prepare({
        ...request,
        'page_offset': start,
      });
      if (mounted) setState(() => preview = data);
    } catch (e) {
      if (mounted) {
        setState(() {
          setupRequired =
              e is PostgrestException && e.message == 'COMPANY_SETUP_REQUIRED';
          if (!setupRequired) error = outputError(e);
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> usePreset(String? id) async {
    if (id == null) {
      setState(() {
        presetId = null;
        selection!.reset();
        orientation = 'AUTO';
        sheet.text = 'Records';
        preview = null;
      });
      return;
    }
    final p = presets.firstWhere((p) => p['id'] == id);
    try {
      if (p['valid'] == false) {
        throw const FormatException(
          'Preset is incompatible with the current catalogue. Reset and review a new selection.',
        );
      }
      selection!.load((p['field_order'] as List).cast<String>());
      setState(() {
        presetId = id;
        orientation = p['format_options']['orientation'] ?? 'AUTO';
        sheet.text = p['format_options']['sheet_name'] ?? 'Records';
        preview = null;
        error = null;
      });
      // Backend checks this preset and current filters on every use; no cached preview.
      await prepare();
    } catch (e) {
      if (mounted) {
        setState(() {
          presetId = null;
          preview = null;
          error = outputError(e);
        });
      }
    }
  }

  Future<void> issueDocument() async {
    final committed = await showDialog<Map<String, dynamic>>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      barrierDismissible: false,
      builder: (_) => widget.guard(
        IssueDocumentDialog(
          commands: widget.documents!,
          superseding: widget.supersedesId != null,
          payload: {
            'report_kind': report,
            'recipient_kind': recipient,
            'recipient_id': party,
            'filters': filters,
            'field_order': List.of(selection!.order),
            'format_options': {
              'orientation': orientation,
              'sheet_name': sheet.text.trim(),
            },
            'preset_id': presetId,
            'event_id': event,
            'supersedes_id': widget.supersedesId,
          },
        ),
      ),
    );
    if (committed != null && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => widget.guard(
            IssuedDocumentView(
              document: committed,
              actions: widget.exporter == null
                  ? null
                  : OutputFileActions(
                      service: widget.exporter!,
                      load: () =>
                          widget.exporter!.issued(committed['id'] as String),
                    ),
            ),
          ),
        ),
      );
      if (mounted) setState(() => preview = null);
    }
  }

  void supersede(Map<String, dynamic> contextCommand, String id) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => widget.guard(
          OutputWorkspace(
            commands: widget.commands,
            masters: widget.masters,
            trips: widget.trips,
            offices: widget.offices,
            administrator: widget.administrator,
            guard: widget.guard,
            documents: widget.documents,
            exporter: widget.exporter,
            initialCommand: contextCommand,
            supersedesId: id,
            onCompanySetup: widget.onCompanySetup,
          ),
        ),
      ),
    );
  }

  Widget previewPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (report == 'CUSTOMER_INVOICE')
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SizedBox(
            width: 320,
            child: KarvaanChoiceField<KarvaanLanguageMode>(
              initialValue: invoiceLanguage,
              decoration: bilingualDecoration(
                context,
                const InputDecoration(
                  label: BilingualCaption(
                    Bilingual(
                      'invoice.language',
                      'Invoice language',
                      'بل کی زبان',
                    ),
                  ),
                ),
              ),
              items: [
                for (final mode in KarvaanLanguageMode.values)
                  DropdownMenuItem(
                    value: mode,
                    child: BilingualText(mode.label),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (mode) => setState(() => invoiceLanguage = mode!),
            ),
          ),
        ),
      if (widget.documents != null &&
          isDocument &&
          recipient != 'INTERNAL' &&
          (preview!['rows'] as List).isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: FilledButton(
            onPressed: busy ? null : issueDocument,
            child: const BilingualCaption(L10n.issueDocument),
          ),
        ),
      if (isDocument && (preview!['rows'] as List).isEmpty)
        const BilingualText(
          Bilingual(
            'output.issue.empty',
            'No matching records to issue. Check the recipient and selected record.',
            'اجرا کے لیے کوئی متعلقہ ریکارڈ نہیں۔ وصول کنندہ اور منتخب ریکارڈ چیک کریں۔',
          ),
        ),
      if (widget.exporter != null)
        OutputFileActions(
          key: ValueKey(
            report == 'CUSTOMER_INVOICE' ? invoiceLanguage : report,
          ),
          service: widget.exporter!,
          load: () => widget.exporter!.live(command),
          invoiceLanguage: report == 'CUSTOMER_INVOICE'
              ? InvoiceLanguage.values.byName(invoiceLanguage.name)
              : null,
        ),
      const SizedBox(height: 12),
      invoicePreview(
        OutputPreview(
          data: preview!,
          onPage: (start) => prepare(start: start),
          busy: busy,
          reportKind: report,
          onRecordPayment:
              [
                    'CUSTOMER_STATEMENT',
                    'OWNER_STATEMENT',
                    'BROKER_MONTHLY',
                  ].contains(report) &&
                  party != null &&
                  widget.openPartyPayment != null
              ? (number) => widget.openPartyPayment!(
                  number,
                  party!,
                  partyName ?? '',
                  recipient,
                )
              : null,
        ),
      ),
    ],
  );

  Widget invoicePreview(Widget child) => report == 'CUSTOMER_INVOICE'
      ? PreviewLanguageScope(mode: invoiceLanguage, child: child)
      : child;

  Future<void> manage({
    Map<String, dynamic>? existing,
    bool deleting = false,
  }) async {
    final done = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      barrierDismissible: false,
      builder: (_) => widget.guard(
        _PresetDialog(
          commands: widget.commands,
          report: report,
          recipient: recipient,
          fields: List.of(selection!.order),
          options: {
            'orientation': orientation,
            'sheet_name': sheet.text.trim(),
          },
          administrator: widget.administrator,
          existing: existing,
          deleting: deleting,
        ),
      ),
    );
    if (done == true && mounted) {
      try {
        final p = await widget.commands.presets(report, recipient);
        if (mounted) {
          setState(() {
            presets = p;
            presetId = null;
            preview = null;
          });
        }
      } catch (_) {
        if (mounted) {
          setState(
            () => error = 'Preset command committed, but refreshing presets failed. Reload catalogue and presets.',
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = selection;
    final current = presets.where((p) => p['id'] == presetId).firstOrNull;
    final wide = MediaQuery.sizeOf(context).width >= 1100;
    final chooseReport = KarvaanSection(
      title: L10n.chooseReportStep,
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          SizedBox(
            width: 260,
            child: KarvaanChoiceField<String>(
              initialValue: report,
              decoration: bilingualDecoration(
                context,
                InputDecoration(label: BilingualCaption(L10n.reportOutputType)),
              ),
              items: [
                for (final e in outputReports.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: BilingualOwnedText(e.value),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (v) {
                      setState(() {
                        report = v!;
                        recipient = isDocument ? 'CUSTOMER' : recipients.first;
                        trip = tripName = null;
                        validationMessage = null;
                        party = partyName = event = eventName = null;
                      });
                      load();
                    },
            ),
          ),
          SizedBox(
            width: 200,
            child: KarvaanChoiceField<String>(
              key: ValueKey('recipient-$report'),
              initialValue: recipient,
              decoration: bilingualDecoration(
                context,
                InputDecoration(
                  label: BilingualCaption(L10n.recipientTemplate),
                ),
              ),
              items: [
                for (final r in recipients)
                  DropdownMenuItem(value: r, child: BilingualOwnedText(r)),
              ],
              onChanged: busy
                  ? null
                  : (v) {
                      setState(() {
                        recipient = v!;
                        validationMessage = null;
                        party = partyName = event = eventName = null;
                      });
                      load();
                    },
            ),
          ),
          if (recipient != 'INTERNAL')
            OutlinedButton(
              onPressed: busy ? null : () => pick('RECIPIENT'),
              child: BilingualCaption(
                (partyName != null
                    ? Bilingual.data(partyName)
                    : L10n.selectRecipient),
              ),
            ),
          if (needsTrip)
            OutlinedButton(
              onPressed: busy ? null : () => pick('TRIP'),
              child: BilingualCaption(
                tripName == null ? L10n.selectTrip : Bilingual.data(tripName),
              ),
            ),
          if (needsPayment)
            OutlinedButton(
              onPressed: busy ? null : () => pick('RECEIPT'),
              child: BilingualCaption(
                (eventName != null
                    ? Bilingual.data(eventName)
                    : L10n.selectActualPaymentReceipt),
              ),
            ),
          if (isDocument)
            BilingualText(
              recipient == 'INTERNAL'
                  ? const Bilingual(
                      'output.issue.internal',
                      'Internal receipts are for export. To issue a numbered receipt, choose a customer, owner or broker.',
                      'اندرونی رسید برآمد کی جا سکتی ہے۔ نمبر والی رسید کے لیے گاہک، مالک یا بروکر منتخب کریں۔',
                    )
                  : const Bilingual(
                      'output.issue.afterPreview',
                      'Choose the recipient and record, then preview to issue a numbered document.',
                      'وصول کنندہ اور ریکارڈ منتخب کریں، پھر نمبر والی دستاویز جاری کرنے کے لیے پیش منظر دیکھیں۔',
                    ),
            ),
        ],
      ),
    );
    final recordFilters = ExpansionTile(
      title: const BilingualText(L10n.filters),
      initiallyExpanded:
          office != null ||
          vehicle != null ||
          owner != null ||
          search.text.isNotEmpty,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 200,
                child: TextField(
                  controller: search,
                  enabled: !busy,
                  decoration: bilingualDecoration(
                    context,
                    InputDecoration(
                      label: BilingualCaption(L10n.tripVehicleSearch),
                    ),
                  ),
                  onChanged: (_) => changed(),
                ),
              ),
              SizedBox(
                width: 220,
                child: KarvaanChoiceField<String>(
                  key: ValueKey(office),
                  initialValue: office,
                  decoration: bilingualDecoration(
                    context,
                    InputDecoration(label: BilingualCaption(L10n.officeScope)),
                  ),
                  items: [
                    const DropdownMenuItem<String>(
                      value: null,
                      child: BilingualText(L10n.allPermittedOffices),
                    ),
                    for (final o in widget.offices)
                      DropdownMenuItem(
                        value: o['id'] as String,
                        child: Text(o['name'] as String),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (v) => setState(() {
                          office = v;
                          preview = null;
                        }),
                ),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => pick('VEHICLE'),
                child: BilingualCaption(
                  (vehicleName != null
                      ? Bilingual.data(vehicleName)
                      : L10n.selectVehicle),
                ),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => pick('OWNER'),
                child: BilingualCaption(
                  (ownerName != null
                      ? Bilingual.data(ownerName)
                      : L10n.selectHistoricalOwner),
                ),
              ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        vehicle = vehicleName = owner = ownerName = null;
                        office = null;
                        search.clear();
                        preview = null;
                        validationMessage = null;
                      }),
                child: const BilingualCaption(L10n.clearRecordFilters),
              ),
            ],
          ),
        ),
      ],
    );
    final setPeriod = KarvaanSection(
      title: L10n.reportPeriod,
      padding: const EdgeInsets.all(16),
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        children: [
          SizedBox(
            width: 190,
            child: KarvaanDateField(
              controller: from,
              label: L10n.dateFrom,
              onChanged: changed,
              enabled: !busy,
            ),
          ),
          SizedBox(
            width: 190,
            child: KarvaanDateField(
              controller: to,
              label: L10n.dateTo,
              onChanged: changed,
              enabled: !busy,
            ),
          ),
          recordFilters,
        ],
      ),
    );
    Widget customize(OutputSelection s) => Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        key: const ValueKey('outputs-customize'),
        expansionAnimationStyle: AnimationStyle.noAnimation,
        initiallyExpanded: false,
        title: const BilingualText(L10n.customizeSection),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: busy ? null : load,
                    child: const BilingualCaption(
                      L10n.reloadCatalogueAndPresets,
                    ),
                  ),
                  SizedBox(
                    width: 280,
                    child: KarvaanChoiceField<String>(
                      key: ValueKey('preset-$presetId-${presets.length}'),
                      initialValue: presetId,
                      decoration: bilingualDecoration(
                        context,
                        InputDecoration(
                          label: BilingualCaption(L10n.savedPreset),
                        ),
                      ),
                      items: [
                        const DropdownMenuItem<String>(
                          value: null,
                          child: BilingualText(L10n.systemDefaults),
                        ),
                        for (final p in presets)
                          DropdownMenuItem(
                            value: p['id'] as String,
                            child: BilingualText(
                              L10n.labelValuesfb62fe.withValues([
                                p['shared'] == true ? 'Company' : 'Personal',
                                p['name'],
                              ]),
                            ),
                          ),
                      ],
                      onChanged: busy ? null : usePreset,
                    ),
                  ),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            s.all();
                            preview = null;
                          }),
                    child: const BilingualCaption(L10n.selectAllPermitted),
                  ),
                  OutlinedButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            s.reset();
                            presetId = null;
                            preview = null;
                          }),
                    child: const BilingualCaption(L10n.resetDefaults),
                  ),
                  OutlinedButton(
                    onPressed: busy ? null : () => manage(),
                    child: const BilingualCaption(L10n.saveNamedPreset),
                  ),
                  if (current?['can_manage'] == true) ...[
                    OutlinedButton(
                      onPressed: busy ? null : () => manage(existing: current),
                      child: const BilingualCaption(L10n.updateRenamePreset),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => manage(existing: current, deleting: true),
                      child: const BilingualCaption(L10n.deletePreset),
                    ),
                  ],
                  SizedBox(
                    width: 190,
                    child: KarvaanChoiceField<String>(
                      key: ValueKey(orientation),
                      initialValue: orientation,
                      decoration: bilingualDecoration(
                        context,
                        InputDecoration(
                          label: BilingualCaption(L10n.pdfOrientation),
                        ),
                      ),
                      items: [
                        for (final v in ['AUTO', 'PORTRAIT', 'LANDSCAPE'])
                          DropdownMenuItem(
                            value: v,
                            child: BilingualOwnedText(v),
                          ),
                      ],
                      onChanged: busy
                          ? null
                          : (v) => setState(() {
                              orientation = v!;
                              preview = null;
                            }),
                    ),
                  ),
                  SizedBox(
                    width: 200,
                    child: TextField(
                      controller: sheet,
                      enabled: !busy,
                      decoration: bilingualDecoration(
                        context,
                        InputDecoration(
                          label: BilingualCaption(L10n.excelSheetLabel),
                        ),
                      ),
                      onChanged: (_) => changed(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              for (final group
                  in s.fields.map((f) => f['field_group'] as String).toSet())
                ExpansionTile(
                  expansionAnimationStyle: AnimationStyle.noAnimation,
                  initiallyExpanded: false,
                  title: BilingualOwnedText(group),
                  children: [
                    for (final f in s.fields.where(
                      (f) => f['field_group'] == group,
                    ))
                      CheckboxListTile(
                        key: ValueKey('field-${f['field_key']}'),
                        dense: true,
                        title: BilingualOwnedText(f['label'] as String),
                        subtitle: f['required'] == true
                            ? const BilingualText(L10n.documentHeaderFields)
                            : null,
                        secondary: f['required'] == true
                            ? const Icon(Icons.lock)
                            : null,
                        value: s.order.contains(f['field_key']),
                        onChanged: busy || f['required'] == true
                            ? null
                            : (v) => setState(() {
                                s.toggle(f['field_key'] as String, v!);
                                preview = null;
                              }),
                      ),
                  ],
                ),
              const BilingualText(L10n.selectedFieldOrder),
              for (var i = 0; i < s.order.length; i++)
                BilingualListTile(
                  dense: true,
                  title: BilingualOwnedText(
                    s.fields.firstWhere(
                          (f) => f['field_key'] == s.order[i],
                        )['label']
                        as String,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: L10n.moveUp81ba09.withValues([
                          s.order[i],
                        ]).inline,
                        onPressed: busy || i == 0
                            ? null
                            : () => setState(() {
                                s.move(i, -1);
                                preview = null;
                              }),
                        icon: const Icon(Icons.arrow_upward),
                      ),
                      IconButton(
                        tooltip: L10n.moveDowndcbe95.withValues([
                          s.order[i],
                        ]).inline,
                        onPressed: busy || i == s.order.length - 1
                            ? null
                            : () => setState(() {
                                s.move(i, 1);
                                preview = null;
                              }),
                        icon: const Icon(Icons.arrow_downward),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
    final configuration = Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (busy) const LinearProgressIndicator(),
                if (error != null)
                  BilingualOwnedText(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (setupRequired) ...[
                  BilingualText(
                    widget.administrator
                        ? const Bilingual(
                            'output.setup.admin',
                            'Save Company details and confirm your staff display name, then preview again.',
                            'کمپنی کی تفصیل محفوظ کریں اور اپنا ظاہری نام چیک کریں، پھر دوبارہ پیش منظر دیکھیں۔',
                          )
                        : const Bilingual(
                            'output.setup.staff',
                            'Ask an administrator to save Company details and confirm your staff display name, then preview again.',
                            'منتظم سے کمپنی کی تفصیل محفوظ کرنے اور اپنا ظاہری نام چیک کرنے کو کہیں، پھر دوبارہ پیش منظر دیکھیں۔',
                          ),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                  if (widget.administrator && widget.onCompanySetup != null)
                    TextButton(
                      onPressed: widget.onCompanySetup,
                      child: const BilingualCaption(L10n.company),
                    ),
                ],
                chooseReport,
                const SizedBox(height: 12),
                if (needsTrip) Card(child: recordFilters) else setPeriod,
                if (s != null) ...[const SizedBox(height: 12), customize(s)],
              ],
            ),
          ),
        ),
        // Slim sticky bar: the Preview action only. Every setting lives
        // under Customize now, so nothing competes for space down here.
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(
            color: KarvaanDesign.surface,
            border: Border(top: BorderSide(color: KarvaanDesign.borderColor)),
          ),
          child: Row(
            children: [
              Expanded(
                child: validationMessage == null
                    ? const SizedBox.shrink()
                    : BilingualText(validationMessage!),
              ),
              FilledButton(
                onPressed: busy || s == null ? null : () => prepare(),
                child: const BilingualCaption(L10n.preview),
              ),
            ],
          ),
        ),
      ],
    );
    final pageTitle = widget.supersedesId == null
        ? (widget.documentFirst ? TaskCopy.createDocument : L10n.createReport)
        : L10n.supersedingDocument;
    final flowBar = Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Spacer(),
          if (widget.documents != null)
            TextButton.icon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => widget.guard(
                    DocumentWorkspace(
                      commands: widget.documents!,
                      onSupersede: supersede,
                      guard: widget.guard,
                      fileActions: widget.exporter == null
                          ? null
                          : (doc) => OutputFileActions(
                              service: widget.exporter!,
                              load: () =>
                                  widget.exporter!.issued(doc['id'] as String),
                            ),
                    ),
                  ),
                ),
              ),
              icon: const Icon(Icons.description_outlined, size: 18),
              label: const BilingualCaption(L10n.issuedDocuments),
            ),
        ],
      ),
    );
    final content = wide
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 400, child: configuration),
              const VerticalDivider(),
              Expanded(
                child: preview == null
                    ? const Center(
                        child: BilingualText(
                          L10n.chooseFieldsAndPreviewTheAuthorizedReport,
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: previewPanel(),
                      ),
              ),
            ],
          )
        : preview == null
        ? configuration
        : Column(
            children: [
              TextButton(
                onPressed: busy ? null : () => setState(() => preview = null),
                child: const BilingualCaption(L10n.editConfiguration),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: previewPanel(),
                ),
              ),
            ],
          );
    return ShellHeader(
      title: pageTitle,
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.documents != null) flowBar,
            Expanded(child: content),
          ],
        ),
      ),
    );
  }
}

/// Totals sections for the document preview (reports pass): the payload's
/// per-key totals are presented in themed sections — the same separation
/// the owner asked for in Reports — never as one long run of text. A key
/// belongs to exactly one section; anything unlisted lands in Other totals.
const _previewTotalSections = <(Bilingual, List<String>)>[
  (L10n.earningsGroup, ['customer_fare', 'owner_earnings', 'brokerage']),
  (
    L10n.expensesProfitGroup,
    ['vehicle_cost', 'owner_cost', 'operating_profit', 'owner_profit'],
  ),
  (
    L10n.payments,
    [
      'receipts',
      'refunds',
      'owner_settled',
      'commission_settled',
      'credit_created',
      'credit_applied',
    ],
  ),
  (L10n.customerOutstanding, ['customer_outstanding']),
  (L10n.moneyHeldGroup, ['customer_credit', 'custody']),
  (
    L10n.ownerSettlementGroup,
    [
      'owner_due',
      'owner_recovery',
      'brokerage_due',
      'brokerage_recovery',
      'funding_due',
      'reimbursement_due',
      'cost_recovery',
    ],
  ),
  (L10n.activityGroup, ['dispatched', 'arrived']),
];

class _ScrollableOutputTable extends StatefulWidget {
  const _ScrollableOutputTable({required this.child});
  final Widget child;

  @override
  State<_ScrollableOutputTable> createState() => _ScrollableOutputTableState();
}

class _ScrollableOutputTableState extends State<_ScrollableOutputTable> {
  final controller = ScrollController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scrollbar(
    controller: controller,
    thumbVisibility: true,
    child: SingleChildScrollView(
      controller: controller,
      scrollDirection: Axis.horizontal,
      child: widget.child,
    ),
  );
}

/// The preview shows the company, report title, metadata, records, totals and
/// pagination with a readable timestamp.
class OutputPreview extends StatelessWidget {
  const OutputPreview({
    super.key,
    required this.data,
    required this.onPage,
    required this.busy,
    this.reportKind,
    this.onRecordPayment,
  });
  final Map<String, dynamic> data;
  final void Function(int) onPage;
  final bool busy;

  /// The workspace's selected report kind, used for the document title
  /// when the payload does not carry its own (issued snapshots always do).
  final String? reportKind;
  final ValueChanged<String>? onRecordPayment;

  String _headerValue(Map f, Map meta) {
    final raw = meta[f['field_key']];
    // Generated-at renders human ("20 Oct 2026, 13:16"), never raw ISO.
    if (f['field_key'] == 'generated_at') return displayDateTime(raw);
    return displayField((f['value_type'] ?? 'TEXT') as String, raw);
  }

  @override
  Widget build(BuildContext c) {
    final rtlInvoice =
        c.dependOnInheritedWidgetOfExactType<PreviewLanguageScope>()?.mode ==
        KarvaanLanguageMode.urdu;
    final fields = (data['fields'] as List).cast<Map>();
    final summaries =
        (data['summary_fields'] as List? ?? data['fields'] as List).cast<Map>();
    final columns = fields.where((f) => f['header'] != true).toList();
    final headerFields = fields.where((f) => f['header'] == true).toList();
    final meta = data['metadata'] as Map;
    final offset = data['page_offset'] as int;
    final totals = data['totals'] as Map;
    final kind = (data['report_kind'] as String?) ?? reportKind;
    final invoice = kind == 'CUSTOMER_INVOICE';
    final title = kind != null && outputTitles.containsKey(kind)
        ? ownedMessage(outputTitles[kind])
        : L10n.authorizedPreview;
    final company = (meta['company_name'] as String?)?.trim();
    Bilingual invoiceLabel(String key, Bilingual fallback) => switch (key) {
      'period' => L10n.reportPeriod,
      'issuer_name' => const Bilingual(
        'invoice.issuedBy',
        'Issued by',
        'جاری کرنے والا',
      ),
      'invoice_total' => const Bilingual(
        'invoice.total',
        'Invoice total',
        'بل کی کل رقم',
      ),
      'record_name' => L10n.trip,
      'vehicle_registration' => L10n.vehicle,
      _ => Bilingual(
        fallback.key,
        fallback.en.split(' — ').first,
        fallback.ur.split(' — ').first,
      ),
    };
    Bilingual summaryLabel(String key) => ownedMessage(
      summaries.where((f) => f['field_key'] == key).firstOrNull?['label'] ??
          key,
    );
    Widget totalLine(String key, {bool headline = false}) {
      final label = invoice
          ? invoiceLabel(key, summaryLabel(key))
          : summaryLabel(key);
      final value = displayField(
        integerKeys.contains(key) ? 'INTEGER' : 'MONEY',
        totals[key],
      );
      if (headline) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: KarvaanDesign.primarySurface,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: KarvaanMetric(label: label, formattedValue: value),
          ),
        );
      }
      // The canonical "Label: value" pair — the same construction the
      // preview has always used (findable as plain text in both
      // languages; handoff group 7's repetition complaint targeted the
      // metadata block, which uses the inline form above).
      final text = L10n.labelValuesfb62fe.withValues([label, value]);
      if (isBalanceDueKey(key)) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: KarvaanDesign.moneySurface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: BilingualText(text),
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: BilingualText(text),
      );
    }

    bool isZeroTotal(String key) {
      final v = totals[key];
      if (v is num) return v == 0;
      if (v is String) {
        return RegExp(r'^-?0+(\.0+)?$').hasMatch(v.trim());
      }
      return v == null;
    }

    // Essential figures first (handoff group 4): the first five non-zero
    // totals in section order; the complete grouped breakdown — zeros
    // included — sits below the records table behind Show details.
    final primaryKey = switch (kind) {
      'CUSTOMER_INVOICE' => 'invoice_total',
      'PAYMENT_RECEIPT' => 'receipt_amount',
      'CUSTOMER_STATEMENT' => 'customer_outstanding',
      'OWNER_STATEMENT' => 'owner_due',
      'BROKER_MONTHLY' => 'brokerage_due',
      'TRIP_PROFIT' || 'MONTHLY_VEHICLE' => 'operating_profit',
      _ => null,
    };
    double columnWidth(Map field) => switch (field['value_type']) {
      'INTEGER' || 'BOOLEAN' => invoice ? 64 : 94,
      'DATE' => invoice ? 94 : 128,
      'MONEY' => invoice ? 106 : 156,
      _ =>
        field['field_key'] == 'notes' || field['field_key'] == 'pickup_drop'
            ? 240
            : invoice
            ? 106
            : 165,
    };
    final essentialKeys = <String>[
      if (primaryKey != null && totals.containsKey(primaryKey)) primaryKey,
      for (final (_, keys) in _previewTotalSections)
        for (final key in keys)
          if (key != primaryKey &&
              !(invoice && key == 'customer_fare') &&
              totals.containsKey(key) &&
              !isZeroTotal(key))
            key,
      for (final key in totals.keys.map((k) => k as String))
        if (key != primaryKey &&
            !{for (final s in _previewTotalSections) ...s.$2}.contains(key) &&
            !isZeroTotal(key))
          key,
    ].take(5).toList();

    final sectionKeys = {for (final s in _previewTotalSections) ...s.$2};
    final ungrouped = totals.keys
        .map((k) => k as String)
        .where((k) => !sectionKeys.contains(k))
        .toList();
    final type = Theme.of(c).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Document header: company (or the Karvaan brand) over the
            // paired bilingual report title — one EN line + one UR line,
            // never repeated paragraphs.
            if (company != null && company.isNotEmpty)
              Text(
                company,
                style: KarvaanTypography.sectionTitle,
                textDirection: TextDirection.ltr,
              )
            else
              const BilingualText(
                L10n.brand,
                style: KarvaanTypography.sectionTitle,
              ),
            BilingualText(title, style: KarvaanTypography.sectionTitle),
            if (meta['document_number'] != null)
              Text(
                rtlInvoice
                    ? invoiceMetadataInUrdu(
                        'document_number',
                        meta['document_number'] as String,
                      )
                    : meta['document_number'] as String,
                style: type.bodySmall,
                textDirection: TextDirection.ltr,
              ),
            const Divider(),
            // Meta block: one inline label/value line per header field —
            // the value prints once (handoff group 7).
            Wrap(
              spacing: 24,
              runSpacing: 8,
              children: [
                for (final f in headerFields)
                  if (![
                    'company_name',
                    'document_number',
                    primaryKey,
                  ].contains(f['field_key']))
                    BilingualInlineLine(
                      invoice
                          ? invoiceLabel(
                              f['field_key'] as String,
                              ownedMessage(f['label']),
                            )
                          : ownedMessage(f['label']),
                      value: Bilingual.data(
                        rtlInvoice
                            ? invoiceMetadataInUrdu(
                                f['field_key'] as String,
                                _headerValue(f, meta),
                              )
                            : _headerValue(f, meta),
                      ),
                    ),
              ],
            ),
            const Divider(),
            // Essential figures (up to five non-zero totals), then the
            // records table; the full breakdown follows below it.
            if (essentialKeys.isNotEmpty) ...[
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  for (final key in essentialKeys)
                    totalLine(key, headline: invoice && key == primaryKey),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if ((data['rows'] as List).isEmpty)
              const BilingualText(L10n.noRecordsInThisPeriodScope),
            if (columns.isNotEmpty && (data['rows'] as List).isNotEmpty)
              _ScrollableOutputTable(
                child: Directionality(
                  textDirection: rtlInvoice
                      ? TextDirection.rtl
                      : TextDirection.ltr,
                  child: DataTable(
                    columnSpacing: invoice ? 8 : 16,
                    horizontalMargin: invoice ? 10 : 24,
                    headingRowColor: invoice
                        ? const WidgetStatePropertyAll(
                            KarvaanDesign.primarySurface,
                          )
                        : null,
                    headingRowHeight:
                        (invoice ? (rtlInvoice ? 100 : 148) : 72) *
                        MediaQuery.textScalerOf(c).scale(1),
                    dataRowMinHeight: 48,
                    dataRowMaxHeight: double.infinity,
                    columns: [
                      if (onRecordPayment != null)
                        const DataColumn(label: SizedBox.shrink()),
                      for (final f in columns)
                        DataColumn(
                          numeric:
                              f['value_type'] == 'MONEY' ||
                              f['value_type'] == 'INTEGER',
                          label: SizedBox(
                            width: columnWidth(f),
                            child: invoice
                                ? BilingualText(
                                    invoiceLabel(
                                      f['field_key'] as String,
                                      ownedMessage(f['label']),
                                    ),
                                  )
                                : BilingualOwnedCaption(f['label'] as String),
                          ),
                        ),
                    ],
                    rows: [
                      for (final row in data['rows'] as List)
                        DataRow(
                          cells: [
                            if (onRecordPayment != null)
                              DataCell(
                                TextButton(
                                  onPressed:
                                      (row['trip_number'] ?? row['record_name'])
                                              is String &&
                                          row['record_name'] != 'Standalone'
                                      ? () => onRecordPayment!(
                                          (row['trip_number'] ??
                                                  row['record_name'])
                                              as String,
                                        )
                                      : null,
                                  child: const BilingualCaption(
                                    Bilingual(
                                      'money.recordPayment',
                                      'Record payment',
                                      'ادائیگی درج کریں',
                                    ),
                                  ),
                                ),
                              ),

                            for (final f in columns)
                              DataCell(
                                SizedBox(
                                  width: columnWidth(f),
                                  child: Text(
                                    displayField(
                                      (f['value_type'] ?? 'TEXT') as String,
                                      row[f['field_key']],
                                    ),
                                    textDirection: f['value_type'] == 'TEXT'
                                        ? null
                                        : TextDirection.ltr,
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            // Full totals breakdown below the records table, collapsed
            // behind Show details: every total in its financial section,
            // zeros included — nothing is dropped, it is just not all
            // stacked above the table (handoff group 4).
            if (totals.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const BilingualText(L10n.showDetails),
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (heading, keys) in _previewTotalSections)
                        if (keys.any(totals.containsKey)) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 10, bottom: 4),
                            child: BilingualText(
                              heading,
                              style: type.titleSmall,
                            ),
                          ),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: [
                              for (final key in keys)
                                if (totals.containsKey(key)) totalLine(key),
                            ],
                          ),
                        ],
                      if (ungrouped.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 10, bottom: 4),
                          child: BilingualText(
                            L10n.otherTotalsGroup,
                            style: type.titleSmall,
                          ),
                        ),
                        Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          children: [
                            for (final key in ungrouped) totalLine(key),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                    ],
                  ),
                ],
              ),
            if (!invoice && kind != 'PAYMENT_RECEIPT') ...[
              const Divider(),
              BilingualText(
                L10n.currentEffectiveRecordsEarlierPeriodsCanChangeAfterAudited,
                style: type.bodySmall?.copyWith(color: KarvaanDesign.secondary),
              ),
            ],
            if (offset > 0 || data['has_more'] == true)
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton(
                    onPressed: busy || offset == 0
                        ? null
                        : () => onPage(offset - 50),
                    child: const BilingualCaption(L10n.previousPreviewPage),
                  ),
                  BilingualText(
                    L10n.recordsPage.withValues([
                      data['row_count'],
                      offset ~/ 50 + 1,
                    ]),
                  ),
                  TextButton(
                    onPressed: busy || data['has_more'] != true
                        ? null
                        : () => onPage(offset + 50),
                    child: const BilingualCaption(L10n.nextPreviewPage),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _OutputChoice extends StatefulWidget {
  const _OutputChoice({
    required this.commands,
    required this.masters,
    required this.trips,
    required this.kind,
    required this.recipient,
    required this.party,
    required this.filters,
  });
  final OutputCommands commands;
  final MasterRepository masters;
  final TripRepository trips;
  final String kind, recipient;
  final String? party;
  final Map<String, dynamic> filters;
  @override
  State<_OutputChoice> createState() => _OutputChoiceState();
}

class _OutputChoiceState extends State<_OutputChoice> {
  final search = TextEditingController();
  int offset = 0;
  late Future<List<Map<String, dynamic>>> rows;
  @override
  void initState() {
    super.initState();
    rows = fetch();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> fetch() async {
    if (widget.kind == 'RECEIPT') {
      return widget.commands.receipts(
        widget.recipient,
        widget.party,
        widget.filters,
        offset,
      );
    }
    if (widget.kind == 'TRIP') {
      final p = await widget.trips.list(search: search.text, offset: offset);
      return p.rows
          .map((r) => {'id': r['id'], 'label': r['trip_number']})
          .toList();
    }
    final p = await widget.masters.list(
      widget.kind == 'VEHICLE' ? MasterKind.vehicle : MasterKind.party,
      search: search.text,
      offset: offset,
    );
    return p
        .where(
          (r) =>
              widget.kind == 'VEHICLE' ||
              r.roles.contains(
                widget.kind == 'OWNER' ? 'OWNER' : widget.recipient,
              ),
        )
        .map((r) => {'id': r.id, 'label': r.label})
        .toList();
  }

  @override
  Widget build(BuildContext c) => AlertDialog(
    scrollable: true,
    title: BilingualText(L10n.select.withValues([widget.kind.toLowerCase()])),
    content: SizedBox(
      width: 450,
      height: 450,
      child: Column(
        children: [
          if (widget.kind != 'RECEIPT')
            TextField(
              controller: search,
              decoration: bilingualDecoration(
                context,
                InputDecoration(label: BilingualCaption(L10n.search)),
              ),
              onSubmitted: (_) => setState(() {
                offset = 0;
                rows = fetch();
              }),
            ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: rows,
              builder: (_, s) {
                if (s.hasError) {
                  return const BilingualText(
                    L10n.chooseTheRecipientDatesAndCurrentScopeFirst,
                  );
                }
                if (!s.hasData) return const LinearProgressIndicator();
                return ListView(
                  children: [
                    if (s.data!.isEmpty)
                      const BilingualText(
                        L10n.noPermittedRecordsInThisPageScope,
                      ),
                    for (final r in s.data!)
                      BilingualListTile(
                        title: Text(r['label'] as String),
                        onTap: () => Navigator.pop(c, r),
                      ),
                  ],
                );
              },
            ),
          ),
          Row(
            children: [
              TextButton(
                onPressed: offset > 0
                    ? () => setState(() {
                        offset -= 50;
                        rows = fetch();
                      })
                    : null,
                child: const BilingualCaption(L10n.previous),
              ),
              TextButton(
                onPressed: () => setState(() {
                  offset += 50;
                  rows = fetch();
                }),
                child: const BilingualCaption(L10n.next),
              ),
            ],
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(c),
        child: const BilingualCaption(L10n.close),
      ),
    ],
  );
}

class _PresetDialog extends StatefulWidget {
  const _PresetDialog({
    required this.commands,
    required this.report,
    required this.recipient,
    required this.fields,
    required this.options,
    required this.administrator,
    required this.existing,
    required this.deleting,
  });
  final OutputCommands commands;
  final String report, recipient;
  final List<String> fields;
  final Map<String, dynamic> options;
  final bool administrator, deleting;
  final Map<String, dynamic>? existing;
  @override
  State<_PresetDialog> createState() => _PresetDialogState();
}

class _PresetDialogState extends State<_PresetDialog> {
  late final name = TextEditingController(
    text: widget.existing?['name'] as String? ?? '',
  );
  late bool shared = widget.existing?['shared'] == true;
  late final id = widget.existing?['id'] as String? ?? newRecordId();
  final request = newRecordId();
  Map<String, dynamic>? frozen;
  bool busy = false, review = false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    setState(() {
      busy = true;
      error = null;
      frozen ??= {
        'name': name.text.trim(),
        'shared': shared,
        'report_kind': widget.report,
        'recipient_kind': widget.recipient,
        'field_order': widget.fields,
        'format_options': widget.options,
      };
    });
    try {
      if (widget.deleting) {
        await widget.commands.delete(
          id,
          request,
          widget.existing!['version'] as int,
        );
      } else {
        await widget.commands.save(
          id,
          request,
          widget.existing?['version'] as int? ?? 0,
          frozen!,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = outputError(e);
          if (e is PostgrestException) {
            if (e.code == 'PT409') {
              review = true;
            } else {
              frozen = null;
            }
          }
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => AlertDialog(
    scrollable: true,
    title: BilingualText(
      (widget.deleting ? L10n.deleteNamedPreset : L10n.saveNamedPreset),
    ),
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (busy) const LinearProgressIndicator(),
          if (error != null) BilingualOwnedText(error!),
          if (!widget.deleting) ...[
            TextField(
              controller: name,
              enabled: !busy && frozen == null,
              decoration: bilingualDecoration(
                context,
                InputDecoration(label: BilingualCaption(L10n.presetName)),
              ),
            ),
            CheckboxListTile(
              title: const BilingualText(L10n.sharedCompanyPresetAdministrator),
              value: shared,
              onChanged:
                  widget.administrator &&
                      widget.existing == null &&
                      !busy &&
                      frozen == null
                  ? (v) => setState(() => shared = v!)
                  : null,
            ),
          ],
          const BilingualText(
            L10n.storesFieldsAndFormattingOnlyCurrentFiltersAndAccess,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(c, false),
        child: const BilingualCaption(L10n.close),
      ),
      FilledButton(
        onPressed: busy || review ? null : submit,
        child: BilingualCaption(
          (widget.deleting ? L10n.confirmDelete : L10n.savePreset),
        ),
      ),
    ],
  );
}
