import 'package:carrier_records/app/karvaan_choice_field.dart';
import 'package:carrier_records/app/bilingual.dart';
import 'package:carrier_records/app/karvaan_components.dart';
import 'package:carrier_records/app/karvaan_patterns.dart';
import 'package:carrier_records/core/domain/record_context.dart';

import 'dart:convert';

import '../../app/karvaan_design.dart';
import '../../app/shell_header.dart';
import '../../app/task_design.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../masters/master_repository.dart';
import 'trip_draft.dart';
import 'trip_repository.dart';
import 'trip_lifecycle.dart';
import 'trip_operation_dialog.dart';
import '../finance/financial_repository.dart';
import '../finance/payment_workspace.dart';
import '../finance/correction_repository.dart';
import '../finance/correction_workspace.dart';

Widget unguardedTrip(Widget child) => child;

String tripError(Object e) => e is FormatException
    ? e.message
    : e is PostgrestException
    ? (e.code == 'PREVIEW'
          ? e.message
          : e.code == '40001' || e.code == 'PT409'
          ? TripStrings.conflict
          : TripStrings.serverErrors[e.message] ?? TripStrings.failed)
    : TripStrings.failed;

String _decimalString(BigInt paisa) {
  final negative = paisa.isNegative;
  final abs = paisa.abs();
  return '${negative ? '-' : ''}${abs ~/ BigInt.from(100)}.${(abs % BigInt.from(100)).toString().padLeft(2, '0')}';
}

/// Presentation-only read of get_trip_financials: the trip's customer
/// outstanding is the sum of open CUSTOMER_RECEIVABLE claim remainders — the
/// same figure the Money workspace labels "Customer outstanding". Returns a
/// canonical decimal string, or null when the payload carries no claims.
String? tripCustomerOutstanding(Map<String, dynamic> financials) {
  final claims = financials['claims'];
  if (claims is! List) return null;
  var total = BigInt.zero;
  for (final c in claims) {
    if (c is Map && c['account_purpose'] == 'CUSTOMER_RECEIVABLE') {
      final remaining = c['remaining'];
      if (remaining is String) {
        total += LedgerAmount.fromJson(remaining).paisa;
      }
    }
  }
  return _decimalString(total);
}

bool _looksLikeUuid(String value) => RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
).hasMatch(value);

/// Long user-entered notes truncate behind a Read more control instead of
/// stretching the card. One-way expansion; the full note stays on screen.
class ExpandableNote extends StatefulWidget {
  const ExpandableNote(this.note, {super.key});
  final String note;
  @override
  State<ExpandableNote> createState() => _ExpandableNoteState();
}

class _ExpandableNoteState extends State<ExpandableNote> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final text = widget.note.trim();
    if (text.isEmpty) return const SizedBox.shrink();
    if (expanded) {
      return Text(text, textDirection: TextDirection.ltr);
    }
    // Only offer "Read more" when the note actually overflows two lines;
    // otherwise the control is dead weight.
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: DefaultTextStyle.of(context).style),
          textDirection: TextDirection.ltr,
          maxLines: 2,
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textDirection: TextDirection.ltr,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (overflows)
              TextButton(
                onPressed: () => setState(() => expanded = true),
                child: const BilingualCaption(L10n.readMore),
              ),
          ],
        );
      },
    );
  }
}

class TripWorkspace extends StatefulWidget {
  const TripWorkspace({
    super.key,
    required this.repository,
    required this.masters,
    required this.offices,
    this.guard = unguardedTrip,
    this.finance,
    this.balanceChanges,
    this.corrections,
    this.moneyMode = false,
    this.onExpenses,
    this.initialTripId,
    this.initialStatus,
    this.onTripExpense,
    this.onInvoice,
    this.onReceipt,
  });
  final Future<void> Function()? onExpenses;
  final bool moneyMode;
  final String? initialTripId, initialStatus;
  final Future<void> Function(Map<String, dynamic>)? onTripExpense;
  final void Function(
    String trip,
    String tripNumber,
    String customer,
    String customerName,
  )?
  onInvoice;
  final void Function(String, String, String, String)? onReceipt;
  final TripRepository repository;
  final MasterRepository masters;
  final List<Map<String, dynamic>> offices;
  final Widget Function(Widget) guard;
  final FinancialCommands? finance;
  final Listenable? balanceChanges;
  final CorrectionCommands? corrections;
  @override
  State<TripWorkspace> createState() => _TripWorkspaceState();
}

class _TripWorkspaceState extends State<TripWorkspace> {
  final search = TextEditingController(),
      from = TextEditingController(),
      to = TextEditingController();

  /// Scrolls the status-chip row; drives the overflow affordance
  /// (GUI handoff group 8).
  final chipScroll = ScrollController();
  final taskScroll = ScrollController();
  TripPage? firstTaskPage;
  final moreTaskRows = <Map<String, dynamic>>[];
  bool loadingMore = false, lastTaskPage = false, moreFailed = false;
  late Future<TripPage> page;
  String? office, vehicle, vehicleName, status;
  int offset = 0;

  /// Cards/table choice for wide layouts; remembered for the session.
  /// Null means "use the default": table on desktop, cards on phone
  /// (density pass — dispatchers scan long lists in the table).
  bool? tableViewOverride;

  /// Secondary filters (office, vehicle, dates) live behind the toolbar's
  /// Filters toggle so results start immediately (density pass).
  bool filtersOpen = false;

  /// Register sort (reports pass): column index into the trips table, or
  /// null to keep the service's own order. Sorting is page-local — the
  /// list payload carries no server-side sort control.
  int? _registerSortColumn;
  bool _registerSortAscending = true;

  /// Per-trip get_trip_financials futures, memoized so list rebuilds do not
  /// refetch. Cleared on every reload; entries are presentation-only reads.
  final _moneyFutures = <String, Future<Map<String, dynamic>>>{};

  Future<Map<String, dynamic>> _tripFinancials(String id) {
    final finance = widget.finance;
    if (finance == null || !_looksLikeUuid(id)) {
      return Future.value(const <String, dynamic>{});
    }
    return _moneyFutures.putIfAbsent(id, () => finance.trip(RecordId(id)));
  }

  @override
  void initState() {
    super.initState();
    taskScroll.addListener(_loadMoreNearEnd);
    status = widget.initialStatus;
    page = fetch();
    final requested = widget.initialTripId;
    if (requested != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) detail(requested);
      });
    }
  }

  Future<TripPage> fetch({int? start}) {
    final text = search.text.trim();
    final typedDate = RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)
        ? text
        : null;
    final typedOffice = text.isEmpty
        ? null
        : widget.offices
                  .where(
                    (row) =>
                        row['name'].toString().toLowerCase() ==
                        text.toLowerCase(),
                  )
                  .firstOrNull?['id']
              as String?;
    return widget.repository.list(
      search: typedDate != null || typedOffice != null ? '' : text,
      offset: start ?? offset,
      office: office ?? typedOffice,
      vehicle: vehicle,
      state: status,
      from: from.text.trim().isEmpty ? typedDate : from.text.trim(),
      to: to.text.trim().isEmpty ? typedDate : to.text.trim(),
    );
  }

  void reload({int? start}) {
    setState(() {
      offset = start ?? offset;
      _moneyFutures.clear();
      firstTaskPage = null;
      moreTaskRows.clear();
      loadingMore = lastTaskPage = moreFailed = false;
      page = fetch();
    });
  }

  @override
  void dispose() {
    search.dispose();
    from.dispose();
    to.dispose();
    chipScroll.dispose();
    taskScroll.dispose();
    super.dispose();
  }

  /// Clears every list filter (search, status, office, vehicle, dates)
  /// and reloads from the first page — the empty-state recovery action.
  void clearAllFilters() {
    setState(() {
      search.clear();
      status = null;
      office = null;
      vehicle = null;
      vehicleName = null;
      from.clear();
      to.clear();
    });
    reload(start: 0);
  }

  Future<void> edit(TripDraft draft) async {
    final saved = await Navigator.push<Map<String, dynamic>>(
      context,
      MaterialPageRoute(
        builder: (_) => widget.guard(
          TripEditor(
            repository: widget.repository,
            masters: widget.masters,
            offices: widget.offices,
            draft: draft,
          ),
        ),
      ),
    );
    if (!mounted) return;
    reload(start: 0);
    if (saved != null) await detail(saved['id'] as String, saved: true);
  }

  /// The trip detail widget, shared by the full-page route and the
  /// register's side panel (reports pass) so both presentations carry the
  /// exact same content and callbacks.
  Widget _tripDetailWidget(
    String id, {
    bool saved = false,
    int initialTab = 0,
    bool embedded = false,
    VoidCallback? onClose,
  }) => TripDetail(
    key: ValueKey(id),
    repository: widget.repository,
    id: id,
    saved: saved,
    initialTab: initialTab,
    finance: widget.finance,
    balanceChanges: widget.balanceChanges,
    canReturn: (o) => widget.offices.any((a) => a['id'] == o),
    onEdit: edit,
    onExpenses: widget.onExpenses,
    onTripExpense: widget.onTripExpense,
    onInvoice: widget.onInvoice,
    guard: widget.guard,
    embedded: embedded,
    onClose: onClose,
    onCorrections: widget.corrections == null
        ? null
        : () => Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => widget.guard(
                CorrectionWorkspace(
                  commands: widget.corrections!,
                  trips: widget.repository,
                  guard: widget.guard,
                  initialTrip: id,
                ),
              ),
            ),
          ),
    onPayments: widget.finance == null
        ? null
        : () => Navigator.push<void>(
            context,
            MaterialPageRoute(
              builder: (_) => widget.guard(
                PaymentWorkspace(
                  guard: widget.guard,
                  finance: widget.finance!,
                  trips: widget.repository,
                  masters: widget.masters,
                  offices: widget.offices,
                  initialTrip: id,
                  onReceipt: widget.onReceipt,
                ),
              ),
            ),
          ),
  );

  /// Record detail as a side panel (reports pass): the register stays on
  /// screen behind a right-anchored sheet on desktop; on phones the sheet
  /// takes the full width. Money mode keeps its payment-workspace route,
  /// and the editor's just-saved flow keeps the full-page route.
  Future<void> openRecord(String id, {int initialTab = 0}) async {
    if (widget.moneyMode) {
      await detail(id, initialTab: initialTab);
      return;
    }
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      transitionDuration: Duration.zero,
      pageBuilder: (dialogContext, _, _) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        return Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            // Wider desktop workspace (handoff group 2): 640px on wide
            // screens, 460px in the tablet band, full width on phones.
            width: width < 760
                ? width
                : width >= 1100
                ? 640
                : 460,
            height: double.infinity,
            child: Material(
              elevation: 8,
              child: widget.guard(
                _tripDetailWidget(
                  id,
                  initialTab: initialTab,
                  embedded: true,
                  onClose: () => Navigator.of(dialogContext).pop(),
                ),
              ),
            ),
          ),
        );
      },
    );
    if (mounted) reload();
  }

  Future<void> detail(
    String id, {
    bool saved = false,
    int initialTab = 0,
  }) async {
    if (widget.moneyMode && widget.finance != null) {
      await Navigator.push<void>(
        context,
        MaterialPageRoute(
          builder: (_) => widget.guard(
            PaymentWorkspace(
              finance: widget.finance!,
              trips: widget.repository,
              masters: widget.masters,
              offices: widget.offices,
              initialTrip: id,
              onReceipt: widget.onReceipt,
              guard: widget.guard,
            ),
          ),
        ),
      );
      if (mounted) reload();
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => widget.guard(
          _tripDetailWidget(id, saved: saved, initialTab: initialTab),
        ),
      ),
    );
    if (mounted) reload();
  }

  /// Compact trip card (density pass): trip number + status, the full route
  /// (never truncated — it wraps), vehicle + dates, and the one money
  /// figure. Everything else lives on the detail screen the tap opens.
  /// Cards stay solid; glass never touches content.
  Widget _tripCard(Map<String, dynamic> r) {
    final id = (r['id'] ?? '').toString();
    final dispatchDate = (r['dispatch_date'] ?? '').toString();
    final plannedDate = (r['planned_dispatch_date'] ?? '').toString();
    final arrivalDate = (r['arrival_date'] ?? '').toString();
    final legDate = dispatchDate.isNotEmpty ? dispatchDate : plannedDate;
    final destDate = arrivalDate.isNotEmpty ? arrivalDate : legDate;
    final registration = (r['registration'] ?? '').toString();
    final owner = (r['owner_name'] ?? '').toString();
    final origin = (r['origin_name'] ?? '').toString();
    final destination = (r['destination_name'] ?? '').toString();
    final captionStyle = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: KarvaanDesign.secondary);
    final route = [origin, destination].where((s) => s.isNotEmpty).join(' → ');
    final vehicleLine = [
      registration,
      owner,
    ].where((s) => s.isNotEmpty).join(' · ');
    final dateLine = destDate.isNotEmpty && destDate != legDate
        ? '$legDate → $destDate'
        : legDate;
    return Card(
      key: ValueKey('trip:$id'),
      child: InkWell(
        onTap: () => openRecord(id),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      (r['trip_number'] ?? '').toString(),
                      style: Theme.of(context).textTheme.titleSmall,
                      textDirection: TextDirection.ltr,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TripStatusBadge((r['state'] ?? '').toString()),
                ],
              ),
              if (widget.moneyMode) ...[
                const SizedBox(height: 6),
                _outstandingFigure(id),
              ],
              const SizedBox(height: 6),
              // The whole route, always: wrapping beats truncation.
              Text(
                route,
                style: Theme.of(context).textTheme.titleSmall,
                textDirection: TextDirection.ltr,
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      vehicleLine,
                      style: captionStyle,
                      textDirection: TextDirection.ltr,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (dateLine.isNotEmpty)
                    Text(
                      dateLine,
                      style: captionStyle,
                      textDirection: TextDirection.ltr,
                    ),
                ],
              ),
              if (!widget.moneyMode) ...[
                const SizedBox(height: 6),
                _outstandingFigure(id),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// The card's one headline figure: customer outstanding from the existing
  /// get_trip_financials read, rendered as a paper-trail amount deep-linking
  /// to the trip's Money tab. Zero outstanding renders the settled
  /// zero-state wording; loading and error states render nothing rather than
  /// a guessed figure.
  /// Dense table rendering of the same page of trips for wide layouts
  /// (plan §5.3): same rows and tap targets as the route cards.
  /// Records register (reports pass): the trips table gains a date column
  /// and client-side sorting over the loaded page — number, date, route,
  /// vehicle, owner, status. The outstanding column stays unsortable: its
  /// figures come from per-trip financial calls, not the list rows, so
  /// there is nothing honest to sort by here. A row tap opens the record
  /// in the side panel.
  Widget _tripsTable(List<Map<String, dynamic>> rows) {
    String field(Map<String, dynamic> r, String key) =>
        (r[key] ?? '').toString();
    String legDate(Map<String, dynamic> r) {
      final dispatch = field(r, 'dispatch_date');
      return dispatch.isNotEmpty ? dispatch : field(r, 'planned_dispatch_date');
    }

    int compare(Map<String, dynamic> a, Map<String, dynamic> b, int column) =>
        switch (column) {
          0 => field(a, 'trip_number').compareTo(field(b, 'trip_number')),
          1 => legDate(a).compareTo(legDate(b)),
          2 =>
            '${field(a, 'origin_name')} ${field(a, 'destination_name')}'
                .compareTo(
                  '${field(b, 'origin_name')} ${field(b, 'destination_name')}',
                ),
          3 => field(a, 'registration').compareTo(field(b, 'registration')),
          4 => field(a, 'owner_name').compareTo(field(b, 'owner_name')),
          _ => field(a, 'state').compareTo(field(b, 'state')),
        };
    final sorted = List.of(rows);
    final sortColumn = _registerSortColumn;
    if (sortColumn != null) {
      sorted.sort((a, b) {
        final order = compare(a, b, sortColumn);
        return _registerSortAscending ? order : -order;
      });
    }
    void onSort(int column, bool ascending) => setState(() {
      _registerSortColumn = column;
      _registerSortAscending = ascending;
    });
    return KarvaanDataTable(
      sortColumnIndex: sortColumn,
      sortAscending: _registerSortAscending,
      columns: [
        DataColumn(label: const BilingualText(L10n.trips), onSort: onSort),
        DataColumn(label: const BilingualText(L10n.dateLabel), onSort: onSort),
        DataColumn(label: const BilingualText(L10n.routeLabel), onSort: onSort),
        DataColumn(label: const BilingualText(L10n.vehicle), onSort: onSort),
        DataColumn(label: const BilingualText(L10n.ownerName), onSort: onSort),
        DataColumn(
          label: const BilingualText(L10n.historyFieldStatus),
          onSort: onSort,
        ),
        if (widget.moneyMode)
          const DataColumn(label: BilingualText(L10n.customerOutstanding)),
      ],
      rows: [
        for (final r in sorted)
          DataRow(
            onSelectChanged: (_) => openRecord(field(r, 'id')),
            cells: [
              DataCell(
                Text(field(r, 'trip_number'), textDirection: TextDirection.ltr),
              ),
              DataCell(Text(legDate(r), textDirection: TextDirection.ltr)),
              DataCell(
                Text(
                  '${r['origin_name'] ?? ''} → ${r['destination_name'] ?? ''}',
                  textDirection: TextDirection.ltr,
                ),
              ),
              DataCell(
                Text(
                  field(r, 'registration'),
                  textDirection: TextDirection.ltr,
                ),
              ),
              DataCell(Text(field(r, 'owner_name'))),
              DataCell(TripStatusBadge(field(r, 'state'))),
              if (widget.moneyMode)
                DataCell(_outstandingFigure(field(r, 'id'))),
            ],
          ),
      ],
    );
  }

  Widget _outstandingFigure(String id) {
    if (widget.finance == null) return const SizedBox.shrink();
    return FutureBuilder<Map<String, dynamic>>(
      future: _tripFinancials(id),
      builder: (context, snapshot) {
        if (snapshot.hasError || !snapshot.hasData) {
          return const SizedBox.shrink();
        }
        String outstanding;
        try {
          outstanding = tripCustomerOutstanding(snapshot.data!) ?? '0.00';
        } on FormatException {
          return const SizedBox.shrink();
        }
        final settled = LedgerAmount.fromJson(outstanding).paisa == BigInt.zero;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (settled)
              BilingualText(
                const Bilingual(
                  'trip.customerCleared',
                  'Customer balance cleared',
                  'گاہک کا بقایا ادا ہو گیا',
                ),
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(color: KarvaanDesign.accent),
              )
            else
              PaperTrailAmount(
                formatted: displayMoney(outstanding),
                onTap: () => openRecord(id, initialTab: 1),
                semanticLabel:
                    '${L10n.customerOutstandingAccessibility} ${displayMoney(outstanding)}',
              ),
            const SizedBox(height: 2),
            BilingualText(
              L10n.customerOutstanding,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: KarvaanDesign.secondary),
            ),
          ],
        );
      },
    );
  }

  void _loadMoreNearEnd() {
    if (taskScroll.position.extentAfter < 360 && !moreFailed) _loadMore();
  }

  Future<void> _loadMore() async {
    final first = firstTaskPage;
    if (first == null ||
        first.rows.length < 50 ||
        loadingMore ||
        lastTaskPage) {
      return;
    }
    final request = page;
    setState(() {
      loadingMore = true;
      moreFailed = false;
    });
    try {
      final next = await fetch(start: first.rows.length + moreTaskRows.length);
      if (!mounted || request != page) return;
      setState(() {
        moreTaskRows.addAll(next.rows);
        lastTaskPage = next.rows.length < 50;
      });
    } catch (_) {
      if (mounted && request == page) setState(() => moreFailed = true);
    } finally {
      if (mounted && request == page) setState(() => loadingMore = false);
    }
  }

  Future<void> _findTrip() async {
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const TaskLabel(TaskCopy.findTrip, size: 20),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  const TaskLabel(TaskCopy.tripSearch),
                  TextField(
                    controller: search,
                    maxLength: 100,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => Navigator.pop(dialog),
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                  KarvaanChoiceField<String>(
                    key: ValueKey(office),
                    initialValue: office,
                    decoration: InputDecoration(
                      label: const BilingualCaption(L10n.officeFilter),
                    ),
                    items: [
                      const DropdownMenuItem(
                        child: BilingualText(L10n.allOffices),
                      ),
                      for (final item in widget.offices)
                        DropdownMenuItem(
                          value: item['id'] as String,
                          child: Text(item['name'] as String),
                        ),
                    ],
                    onChanged: (value) => office = value,
                  ),
                  ChoiceCard(
                    label: vehicleName == null
                        ? L10n.vehicleFilterAll
                        : Bilingual.data(vehicleName),
                    icon: Icons.local_shipping_outlined,
                    onTap: () async {
                      final record = await chooseMaster(
                        context,
                        widget.masters,
                        MasterKind.vehicle,
                      );
                      if (record != null && context.mounted) {
                        update(() {
                          vehicleName = record.label;
                          vehicle = record.id;
                        });
                      }
                    },
                  ),
                  KarvaanDateField(controller: from, label: L10n.dateFrom),
                  KarvaanDateField(controller: to, label: L10n.dateTo),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                update(clearAllFilters);
              },
              child: const TaskLabel(L10n.clear, inline: true),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog),
              child: const TaskLabel(TaskCopy.find, inline: true),
            ),
          ],
        ),
      ),
    );
    if (mounted) reload(start: 0);
  }

  Widget _taskList() => TaskPage(
    title: widget.moneyMode ? L10n.moneyNavigation : L10n.trips,
    controller: taskScroll,
    children: [
      if (!widget.moneyMode)
        BigActionButton(
          label: L10n.newTrip,
          icon: Icons.add,
          onPressed: () => edit(TripDraft()),
        ),
      BigActionButton(
        label: TaskCopy.findTrip,
        icon: Icons.search,
        outline: !widget.moneyMode,
        onPressed: _findTrip,
      ),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (value, label) in [
            (null, L10n.all),
            ('DRAFT', TaskCopy.draft),
            ('DISPATCHED', TaskCopy.dispatched),
            ('ARRIVED', TaskCopy.arrived),
            ('CANCELLED', TaskCopy.cancelled),
          ])
            OutlinedButton(
              onPressed: () {
                status = value;
                reload(start: 0);
              },
              style: status == value
                  ? OutlinedButton.styleFrom(backgroundColor: TaskColors.info)
                  : null,
              child: TaskLabel(label, inline: true),
            ),
        ],
      ),
      FutureBuilder(
        future: page,
        builder: (_, snapshot) {
          if (snapshot.hasError) {
            return TaskRetry(onRetry: () => reload(start: 0));
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final first = firstTaskPage = snapshot.data!;
          final rows = [...first.rows, ...moreTaskRows];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (rows.isEmpty) const TaskLabel(L10n.noTripsInThisScope),
              for (final row in rows)
                RouteCard.record(row, onTap: () => detail(row['id'] as String)),
              if (loadingMore) const LinearProgressIndicator(),
              if (moreFailed) TaskRetry(onRetry: _loadMore),
            ],
          );
        },
      ),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      TaskPresentation.of(context) ? _taskList() : _previousList(context);

  Widget _previousList(BuildContext context) => ShellHeader(
    // Title lives in the shell's single header row (header compaction);
    // this screen has no separate AppBar title block any more.
    title: widget.moneyMode ? L10n.moneyNavigation : L10n.trips,
    child: Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth > 768;
          // Desktop defaults to the table, phone to compact cards; the
          // toolbar toggle overrides the default for the session.
          final showTable = wide && (tableViewOverride ?? true);
          // On phones the search field's Urdu companion line moves out of
          // the helper slot so the first record starts higher (handoff
          // group 8); the floating label still carries the active
          // language. Wide layouts keep the full bilingual decoration.
          final fullSearchDecoration = bilingualDecoration(
            context,
            InputDecoration(
              label: BilingualCaption(L10n.searchTripVehicleOrParty),
            ),
          );
          final searchDecoration = wide
              ? fullSearchDecoration
              : fullSearchDecoration.copyWith(helper: const SizedBox.shrink());
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // One heading (the shell header) and one toolbar: search stays
                // visible, the remaining filters collapse behind Filters,
                // and results start immediately below (density pass). A Wrap,
                // not a Row: a decorated field inside a flex row mis-measures
                // its bilingual helper at phone widths.
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: wide ? 360 : constraints.maxWidth - 32,
                      child: TextField(
                        controller: search,
                        decoration: searchDecoration,
                        onSubmitted: (_) => reload(start: 0),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('trips-filters-toggle'),
                      onPressed: () =>
                          setState(() => filtersOpen = !filtersOpen),
                      icon: Icon(
                        filtersOpen
                            ? Icons.filter_list_off_outlined
                            : Icons.filter_list_outlined,
                      ),
                      label: const BilingualCaption(L10n.filters),
                    ),
                    if (wide) ...[
                      IconButton(
                        key: const ValueKey('trips-view-cards'),
                        tooltip: L10n.cardsView.inMode(
                          LanguageModeStore.instance.mode.value,
                        ),
                        isSelected: !showTable,
                        style: IconButton.styleFrom(
                          backgroundColor: !showTable
                              ? KarvaanDesign.primarySurface
                              : null,
                        ),
                        icon: const Icon(Icons.view_agenda_outlined),
                        onPressed: () =>
                            setState(() => tableViewOverride = false),
                      ),
                      IconButton(
                        key: const ValueKey('trips-view-table'),
                        tooltip: L10n.tableView.inMode(
                          LanguageModeStore.instance.mode.value,
                        ),
                        isSelected: showTable,
                        style: IconButton.styleFrom(
                          backgroundColor: showTable
                              ? KarvaanDesign.primarySurface
                              : null,
                        ),
                        icon: const Icon(Icons.table_rows_outlined),
                        onPressed: () =>
                            setState(() => tableViewOverride = true),
                      ),
                    ],
                    if (!widget.moneyMode)
                      FilledButton.icon(
                        onPressed: () => edit(TripDraft()),
                        icon: const Icon(Icons.add),
                        label: const BilingualText(L10n.newTrip),
                      ),
                  ],
                ),
                if (widget.moneyMode) ...[
                  const SizedBox(height: 8),
                  const BilingualCaption(L10n.moneyWorkspacePurpose),
                  const BilingualCaption(
                    L10n.permittedTripsOnlyNotACompletePartyOrBusiness,
                  ),
                ],
                const SizedBox(height: 8),
                // Status filter chips in one compact row (it scrolls
                // sideways on phones / at 200% scale instead of stacking).
                // "All" clears the filter; the remaining chips map 1:1 to
                // the backend trip states, including Cancelled. Chip labels
                // use the single-line floating-label form (the full pair
                // stays in semantics/tooltip) so the row stays ~40px, and
                // a chevron at the right edge makes the sideways scroll
                // discoverable (GUI handoff group 8).
                Stack(
                  children: [
                    SingleChildScrollView(
                      controller: chipScroll,
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final s in const [
                            null,
                            'DRAFT',
                            'DISPATCHED',
                            'ARRIVED',
                            'CANCELLED',
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                key: ValueKey('trip-filter-${s ?? 'ALL'}'),
                                label: BilingualFloatingLabel(
                                  s == null ? L10n.all : tripStateLabel(s),
                                ),
                                selected: status == s,
                                showCheckmark: false,
                                selectedColor: KarvaanDesign.primarySurface,
                                onSelected: (_) {
                                  status = s;
                                  reload(start: 0);
                                },
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!wide)
                      Positioned(
                        right: 0,
                        top: 0,
                        bottom: 0,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                KarvaanDesign.background.withValues(alpha: 0),
                                KarvaanDesign.background,
                              ],
                            ),
                          ),
                          child: IconButton(
                            iconSize: 18,
                            tooltip: L10n.next.inMode(
                              LanguageModeStore.instance.mode.value,
                            ),
                            icon: const Icon(Icons.chevron_right),
                            onPressed: () => chipScroll.animateTo(
                              (chipScroll.offset + 220).clamp(
                                0,
                                chipScroll.position.maxScrollExtent,
                              ),
                              duration: const Duration(milliseconds: 200),
                              curve: Curves.easeOut,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                if (filtersOpen) ...[
                  const SizedBox(height: 10),
                  Card(
                    key: const ValueKey('trips-filters-panel'),
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          SizedBox(
                            width: 220,
                            child: KarvaanChoiceField<String>(
                              initialValue: office,
                              decoration: bilingualDecoration(
                                context,
                                InputDecoration(
                                  label: BilingualCaption(L10n.officeFilter),
                                ),
                              ),
                              items: [
                                const DropdownMenuItem(
                                  value: null,
                                  child: BilingualText(L10n.allOffices),
                                ),
                                for (final o in widget.offices)
                                  DropdownMenuItem(
                                    value: o['id'] as String,
                                    child: Text(o['name'] as String),
                                  ),
                              ],
                              onChanged: (v) {
                                office = v;
                                reload(start: 0);
                              },
                            ),
                          ),
                          SizedBox(
                            width: 320,
                            child: BilingualListTile(
                              title: BilingualText(
                                (vehicleName != null
                                    ? Bilingual.data(vehicleName)
                                    : L10n.vehicleFilterAll),
                              ),
                              trailing: Wrap(
                                children: [
                                  TextButton(
                                    onPressed: () async {
                                      final v = await chooseMaster(
                                        context,
                                        widget.masters,
                                        MasterKind.vehicle,
                                      );
                                      if (v != null && mounted) {
                                        vehicle = v.id;
                                        vehicleName = v.label;
                                        reload(start: 0);
                                      }
                                    },
                                    child: const BilingualCaption(L10n.choose),
                                  ),
                                  TextButton(
                                    onPressed: () {
                                      vehicle = null;
                                      vehicleName = null;
                                      reload(start: 0);
                                    },
                                    child: const BilingualCaption(L10n.clear),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          SizedBox(
                            width: 170,
                            child: KarvaanDateField(
                              controller: from,
                              label: L10n.dateFrom,
                              onChanged: () => reload(start: 0),
                            ),
                          ),
                          SizedBox(
                            width: 170,
                            child: KarvaanDateField(
                              controller: to,
                              label: L10n.dateTo,
                              onChanged: () => reload(start: 0),
                            ),
                          ),
                          TextButton(
                            onPressed: () => reload(start: 0),
                            child: const BilingualCaption(L10n.searchRefresh),
                          ),
                          TextButton(
                            onPressed: () {
                              setState(() {
                                office = null;
                                vehicle = null;
                                vehicleName = null;
                                from.clear();
                                to.clear();
                              });
                              reload(start: 0);
                            },
                            child: const BilingualCaption(
                              L10n.clearRecordFilters,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                // Results own the remaining height and scroll internally;
                // the page itself never scrolls on desktop (plan §4).
                Expanded(
                  child: FutureBuilder<TripPage>(
                    future: page,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return BilingualOwnedText(tripError(snapshot.error!));
                      }
                      if (!snapshot.hasData) {
                        return const LinearProgressIndicator();
                      }
                      final result = snapshot.data!;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // One-line scope caption (header compaction):
                          // the floating-label form the status chips use —
                          // one line at body size, the full pair stays in
                          // semantics — instead of a stacked two-line block
                          // above the register.
                          BilingualFloatingLabel(
                            result.scope == 'ALL_OFFICES'
                                ? L10n.allOffices
                                : widget.moneyMode
                                ? L10n.tripsWithMoneyScope
                                : L10n.assignedOfficeTrips,
                          ),
                          const SizedBox(height: 8),
                          Expanded(
                            child: result.rows.isEmpty
                                ? ListView(
                                    children: [
                                      Card(
                                        margin: EdgeInsets.zero,
                                        child: Padding(
                                          padding: const EdgeInsets.all(24),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              // Empty states say WHICH kind
                                              // of empty this is (handoff
                                              // group 9): filtered-no-match
                                              // offers filter recovery; a
                                              // genuinely empty scope offers
                                              // record creation.
                                              if (search.text
                                                      .trim()
                                                      .isNotEmpty ||
                                                  status != null ||
                                                  office != null ||
                                                  vehicle != null ||
                                                  from.text.isNotEmpty ||
                                                  to.text.isNotEmpty) ...[
                                                const BilingualText(
                                                  L10n.noMatchesForFilters,
                                                ),
                                                const SizedBox(height: 12),
                                                TextButton(
                                                  onPressed: clearAllFilters,
                                                  child: const BilingualCaption(
                                                    L10n.clearRecordFilters,
                                                  ),
                                                ),
                                              ] else ...[
                                                const BilingualText(
                                                  L10n.noTripsInThisScope,
                                                ),
                                                if (!widget.moneyMode) ...[
                                                  const SizedBox(height: 12),
                                                  FilledButton.icon(
                                                    onPressed: () =>
                                                        edit(TripDraft()),
                                                    icon: const Icon(Icons.add),
                                                    label: const BilingualText(
                                                      L10n.newTrip,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                : showTable
                                ? SingleChildScrollView(
                                    child: _tripsTable(result.rows),
                                  )
                                : ListView(
                                    children: [
                                      for (final r in result.rows) _tripCard(r),
                                    ],
                                  ),
                          ),
                          // Pagination hides when there is nothing to
                          // page through (handoff group 9).
                          if (result.rows.isNotEmpty || offset > 0)
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                TextButton(
                                  onPressed: offset == 0
                                      ? null
                                      : () => reload(start: offset - 50),
                                  child: const BilingualCaption(L10n.previous),
                                ),
                                TextButton(
                                  onPressed: result.rows.length < 50
                                      ? null
                                      : () => reload(start: offset + 50),
                                  child: const BilingualCaption(L10n.next),
                                ),
                              ],
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

Future<MasterRecord?> chooseMaster(
  BuildContext context,
  MasterRepository repository,
  MasterKind kind, {
  String? role,
  ValueChanged<MasterRecord>? onPicked,
}) => showDialog<MasterRecord>(
  animationStyle: AnimationStyle.noAnimation,
  context: context,
  builder: (_) => _MasterChoice(
    repository: repository,
    kind: kind,
    role: role,
    onPicked: onPicked,
  ),
);

class _MasterChoice extends StatefulWidget {
  const _MasterChoice({
    required this.repository,
    required this.kind,
    this.role,
    this.onPicked,
  });
  final MasterRepository repository;
  final MasterKind kind;
  final String? role;
  final ValueChanged<MasterRecord>? onPicked;
  @override
  State<_MasterChoice> createState() => _MasterChoiceState();
}

class _MasterChoiceState extends State<_MasterChoice> {
  final search = TextEditingController();
  late Future<List<MasterRecord>> rows;
  int offset = 0;

  /// Session-scoped selection frequency per picker (kind + role). The most
  /// used records sort first; nothing is persisted. Presentation only.
  static final _usage = <String, Map<String, int>>{};
  @override
  void initState() {
    super.initState();
    rows = fetch();
  }

  Future<List<MasterRecord>> fetch() => widget.repository.list(
    widget.kind,
    search: search.text.trim(),
    offset: offset,
  );
  void reload(int start) {
    setState(() {
      offset = start;
      rows = fetch();
    });
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: BilingualText(
      L10n.labelValues10866a.withValues([
        ownedMessage(TripStrings.choose),
        widget.role ?? widget.kind.label,
      ]),
    ),
    content: SizedBox(
      width: 480,
      height: 420,
      child: Column(
        children: [
          TextField(
            controller: search,
            decoration: bilingualDecoration(
              context,
              InputDecoration(label: BilingualCaption(L10n.searchNameCode)),
            ),
            onSubmitted: (_) => reload(0),
          ),
          TextButton(
            onPressed: () => reload(0),
            child: const BilingualCaption(L10n.searchRefresh),
          ),
          Expanded(
            child: FutureBuilder<List<MasterRecord>>(
              future: rows,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return BilingualOwnedText(tripError(snapshot.error!));
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final all = snapshot.data!;
                final usageKey = '${widget.kind}:${widget.role ?? ''}';
                final counts = _usage[usageKey] ?? const <String, int>{};
                final choices =
                    all
                        .where(
                          (r) =>
                              !r.archived &&
                              (widget.role == null ||
                                  r.roles.contains(widget.role)),
                        )
                        .toList()
                      // Most-used first, then alphabetical. The five most-used
                      // records therefore always lead the searchable list.
                      ..sort((a, b) {
                        final byUse = (counts[b.id] ?? 0).compareTo(
                          counts[a.id] ?? 0,
                        );
                        return byUse != 0 ? byUse : a.label.compareTo(b.label);
                      });
                return ListView(
                  children: [
                    if (choices.isEmpty)
                      const BilingualText(L10n.noChoicesOnThisPage),
                    for (final r in choices)
                      BilingualListTile(
                        title: Text(r.label),
                        subtitle: Text(r.value('code')),
                        onTap: () {
                          final seen = _usage.putIfAbsent(
                            usageKey,
                            () => <String, int>{},
                          );
                          seen[r.id] = (seen[r.id] ?? 0) + 1;
                          widget.onPicked?.call(r);
                          Navigator.pop(context, r);
                        },
                      ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: offset == 0
                              ? null
                              : () => reload(offset - 50),
                          child: const BilingualCaption(L10n.previous),
                        ),
                        TextButton(
                          onPressed: all.length < 50
                              ? null
                              : () => reload(offset + 50),
                          child: const BilingualCaption(L10n.next),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const BilingualCaption(L10n.close),
      ),
    ],
  );
}

/// One recorded date fact for the hero grid: short format, or "None".
Bilingual _dateFact(Object? value) => value == null
    ? ownedMessage(TripStrings.none)
    : Bilingual.data(displayTimestamp(value.toString()));

/// Definition grid for the trip hero (plan §5.4): a bilingual label column
/// and a single value per fact. No paragraphs, no repeated labels.
class _FactGrid extends StatelessWidget {
  const _FactGrid({required this.facts});
  final List<(Bilingual, Bilingual)> facts;

  Widget _column(BuildContext context, List<(Bilingual, Bilingual)> rows) {
    final type = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // One-line label/value pairs ("Owner / مالک: name") — the same
        // inline form as the report meta lines. The stacked two-column
        // definition rows made the detail header ~300px tall on their
        // own (GUI handoff group 2).
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: BilingualInlineLine(
              label,
              value: value,
              style: type.bodyMedium,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // Density pass: on desktop the facts pair up into two columns so
      // the hero stays compact enough for the tabs to stay on-screen.
      // The side panel pairs them from 560px (handoff group 2).
      if (constraints.maxWidth < 560) return _column(context, facts);
      final half = (facts.length + 1) ~/ 2;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _column(context, facts.sublist(0, half))),
          const SizedBox(width: 24),
          Expanded(child: _column(context, facts.sublist(half))),
        ],
      );
    },
  );
}

/// Existing quote totals, with one optional primary customer figure.
class TripTotalsStrip extends StatelessWidget {
  const TripTotalsStrip({
    super.key,
    required this.values,
    this.hero = false,
    this.outstanding,
  });
  final Map values;
  final bool hero;

  /// Canonical decimal-string customer outstanding. Null hides the cell;
  /// zero renders the settled zero-state wording, highlighted.
  final String? outstanding;

  @override
  Widget build(BuildContext context) {
    final pending = outstanding;
    // Fixed 250px cells in a Wrap: two-up wherever the host fits them
    // (the 640px desktop panel does — handoff group 2), stacked in
    // narrower hosts. Deliberately NOT a LayoutBuilder: the strip is
    // also used inside intrinsic-sized form rows, where a LayoutBuilder
    // cannot resolve its constraints.
    const cellWidth = 250.0;
    return Wrap(
      spacing: 24,
      runSpacing: 12,
      children: [
        for (final key in [
          'customer_charge',
          'commission',
          'owner_entitlement',
        ])
          SizedBox(
            width: cellWidth,
            child: KarvaanMetric(
              key: ValueKey('trip-total-$key'),
              label: ownedMessage(TripStrings.labels[key]),
              formattedValue: displayMoney(values[key]),
              hero: hero && key == 'customer_charge',
            ),
          ),
        if (pending != null)
          SizedBox(
            width: cellWidth,
            child: _OutstandingCell(value: pending, hero: hero),
          ),
      ],
    );
  }
}

/// Highlighted outstanding cell: the money-green #EAF4ED treatment marks the
/// amount owed. A settled trip shows the settled wording instead of a
/// zero figure — arrival never implies payment, and neither does a zero here
/// without the claims behind it.
class _OutstandingCell extends StatelessWidget {
  const _OutstandingCell({required this.value, required this.hero});
  final String value;
  final bool hero;
  @override
  Widget build(BuildContext context) {
    final settled = LedgerAmount.fromJson(value).paisa == BigInt.zero;
    final type = Theme.of(context).textTheme;
    final figureStyle = type.headlineSmall?.copyWith(
      color: KarvaanDesign.accent,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: KarvaanDesign.moneySurface,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (settled)
            BilingualText(
              const Bilingual(
                'trip.customerCleared',
                'Customer balance cleared',
                'گاہک کا بقایا ادا ہو گیا',
              ),
              style: figureStyle,
            )
          else
            KarvaanFigure(displayMoney(value), style: figureStyle),
          const SizedBox(height: 4),
          BilingualText(L10n.customerOutstanding, style: type.bodySmall),
        ],
      ),
    );
  }
}

class TripEditor extends StatefulWidget {
  const TripEditor({
    super.key,
    required this.repository,
    required this.masters,
    required this.offices,
    required this.draft,
  });
  final TripRepository repository;
  final MasterRepository masters;
  final List<Map<String, dynamic>> offices;
  final TripDraft draft;
  @override
  State<TripEditor> createState() => _TripEditorState();
}

class _TripEditorState extends State<TripEditor> {
  TripDraft get d => widget.draft;

  @override
  void initState() {
    super.initState();
    if (d.origin == null && widget.offices.length == 1) {
      d.origin = widget.offices.single['id'] as String;
    }
  }

  int step = 0;
  void moveStep(int value) {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => step = value);
  }

  /// Scrolls the step row when it switches to its sideways form on
  /// narrow screens (GPT QA F07).
  final stepScroll = ScrollController();

  /// Whether the step row is wider than its viewport. The fade and chevron
  /// only appear then, so a row that already fits never shows a control
  /// that does nothing.
  bool stepsOverflow = false;
  @override
  void dispose() {
    stepScroll.dispose();
    super.dispose();
  }

  Widget reviewSummary() {
    Widget totals;
    try {
      final values = d.previewTotals();
      totals = TripTotalsStrip(values: values, hero: true);
    } catch (e) {
      totals = BilingualOwnedText(tripError(e));
    }
    return KarvaanSection(
      title: L10n.reviewStep,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(d.registration ?? TripStrings.none),
          RouteLabel(
            origin:
                (widget.offices
                            .where((o) => o['id'] == d.origin)
                            .firstOrNull?['name'] ??
                        TripStrings.none)
                    .toString(),
            destination:
                (widget.offices
                            .where((o) => o['id'] == d.destination)
                            .firstOrNull?['name'] ??
                        d.destinationName ??
                        TripStrings.none)
                    .toString(),
          ),
          Text(d.driverName ?? TripStrings.none),
          Text(d.planned),
          BilingualOwnedText(d.kind),
          Text(d.notes),
          for (final c in d.consignments) ...[
            const Divider(),
            Text(c.customerName ?? TripStrings.none),
            BilingualText(L10n.carCount04a594.withValues([c.count])),
            Text(c.notes),
            for (final car in c.cars) Text(car.identifier),
          ],
          const Divider(),
          totals,
          const BilingualText(
            L10n.draftQuotesArePotentialFareNoEarningsOrPayment,
          ),
        ],
      ),
    );
  }

  bool busy = false, conflicted = false;
  String? error, pendingBase, pendingRequest;
  Map<String, dynamic>? pendingPayload;

  /// Keyboard: Enter advances a step, Esc goes back. Single-line text fields
  /// consume Enter themselves, and focused buttons handle their own
  /// activation, so the shortcut only fires from non-editing focus — never
  /// mid-typing. Step 2 keeps save as an explicit tap.
  void advanceKeyboard() {
    if (busy) return;
    if (TaskPresentation.of(context)) {
      if (step < 4) _advanceTask();
    } else if (step < 2) {
      moveStep(step + 1);
    }
  }

  void backKeyboard() {
    if (busy) return;
    if (step > 0) moveStep(step - 1);
  }

  Future<void> defaults({bool replaceOwner = false}) async {
    if (d.vehicle == null ||
        d.origin == null ||
        d.destination == null ||
        d.origin == d.destination) {
      return;
    }
    try {
      final v = await widget.repository.defaults(d);
      if (!mounted) return;
      setState(() {
        if (replaceOwner || d.version == 0) {
          d.ownerName =
              (v['owner_snapshot'] as Map?)?['display_name'] as String?;
        }
        d.suggestedFare = v['suggested_fare'] as String?;
      });
    } catch (e) {
      if (mounted) setState(() => error = tripError(e));
    }
  }

  Future<void> pick(String field, MasterKind kind, {String? role}) async {
    final r = await chooseMaster(
      context,
      widget.masters,
      kind,
      role: role,
      onPicked: field == 'destination'
          ? (office) {
              if (!mounted) return;
              setState(() {
                d.destination = office.id;
                d.destinationName = office.label;
                error = null;
              });
            }
          : null,
    );
    if (r == null || !mounted) return;
    if (field == 'destination') {
      if (d.version == 0) await defaults();
      return;
    }
    if (field == 'vehicle' && d.vehicle == r.id) return;
    setState(() {
      switch (field) {
        case 'vehicle':
          d.vehicle = r.id;
          d.registration = r.label;
          d.driver = r.data['default_driver_id'] as String?;
          d.driverName = r.data['default_driver_name'] as String?;
        case 'driver':
          d.driver = r.id;
          d.driverName = r.label;
        case 'route':
          d.route = r.id;
          d.routeName = r.label;
          d.suggestedFare = r.data['suggested_fare'] as String?;
      }
    });
    // Only explicit vehicle/route selection refreshes master defaults; editing a
    // saved draft must retain its recorded owner and fare until that selection.
    if (field == 'vehicle') {
      await defaults(replaceOwner: true);
    } else if (d.version == 0 && field == 'route') {
      await defaults();
    }
  }

  Widget field(
    String key,
    String value,
    ValueChanged<String> change, {
    String? label,
    Object? revision,
  }) {
    final description = ownedMessage(label ?? TripStrings.labels[key]);
    final taskView = TaskPresentation.of(context);
    final input = TextFormField(
      key: ValueKey('$key:${revision ?? ''}'),
      initialValue: value,
      enabled: !busy,
      decoration: taskView
          ? const InputDecoration()
          : bilingualDecoration(
              context,
              InputDecoration(label: BilingualCaption(description)),
            ),
      onChanged: (v) => setState(() => change(v)),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: taskView
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [TaskLabel(description), input],
            )
          : input,
    );
  }

  Widget choice(
    String key,
    String? value,
    List<String> choices,
    ValueChanged<String?> change, {
    String? label,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: KarvaanChoiceField<String>(
      key: ValueKey('$key:$value:${choices.join(',')}'),
      initialValue: choices.contains(value) ? value : null,
      decoration: bilingualDecoration(
        context,
        InputDecoration(
          label: BilingualCaption(
            (label != null
                ? ownedMessage(label)
                : ownedMessage(TripStrings.labels[key])),
          ),
        ),
      ),
      items: [
        for (final v in choices)
          DropdownMenuItem(value: v, child: BilingualOwnedText(v)),
      ],
      onChanged: busy ? null : (v) => setState(() => change(v)),
    ),
  );

  /// Label beside its selector (density pass): the label takes a fixed
  /// column, the chosen value sits immediately next to it, and Choose /
  /// Clear follow at once — never stranded at a full-width row's far edge.
  Widget picker(
    String key,
    String? label,
    VoidCallback select, {
    VoidCallback? clear,
  }) => TaskPresentation.of(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ChoiceCard(
              label: ownedMessage(TripStrings.labels[key]),
              detail: label == null ? null : Text(label),
              onTap: busy ? null : select,
            ),
            if (clear != null && label != null)
              TextButton(
                onPressed: busy ? null : () => setState(clear),
                child: const TaskLabel(L10n.clear, inline: true),
              ),
          ],
        )
      : Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final labelWidget = BilingualText(
                key: ValueKey('trip-picker-$key-label'),
                ownedMessage(TripStrings.labels[key]),
                style: Theme.of(context).textTheme.labelLarge,
              );
              final actions = [
                TextButton(
                  key: ValueKey('trip-picker-$key-choose'),
                  onPressed: busy ? null : select,
                  child: const BilingualCaption(L10n.choose),
                ),
                if (clear != null)
                  TextButton(
                    key: ValueKey('trip-picker-$key-clear'),
                    onPressed: busy ? null : () => setState(clear),
                    child: const BilingualCaption(L10n.clear),
                  ),
              ];
              final valueWidget = Text(
                label ?? TripStrings.none,
                key: ValueKey('trip-picker-$key-value'),
                textDirection: TextDirection.ltr,
                overflow: TextOverflow.ellipsis,
              );
              // Beside/stack threshold (GPT QA F04): the old fixed 560 was
              // measured against the picker's own width, but inside the
              // two-column desktop form each picker only gets about half the
              // form (~476 of the 968 usable pixels), so the beside layout
              // never engaged on desktop. 400 at 100% text scale covers the
              // content (128 label + value + Choose/Clear) with slack, and
              // the threshold grows with the text scaler so enlarged text
              // stacks instead of overflowing; a phone column (~358) stays
              // below it at every scale and keeps stacking.
              final textScale = MediaQuery.textScalerOf(context)
                  .scale(1)
                  .clamp(1.0, 2.0);
              if (constraints.maxWidth < 400 * textScale) {
                // Narrow: the label takes its own line and the actions wrap
                // below the value, so nothing squeezes off the right edge even
                // at 200% text scale.
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    labelWidget,
                    valueWidget,
                    Wrap(children: actions),
                  ],
                );
              }
              return Row(
                children: [
                  SizedBox(width: 128, child: labelWidget),
                  const SizedBox(width: 8),
                  Expanded(child: valueWidget),
                  ...actions,
                ],
              );
            },
          ),
        );

  /// Two-column form layout on desktop (density pass): field pairs sit
  /// side by side so labels stay beside their selectors instead of fields
  /// spanning the full width; one column on phone widths.
  Widget _formRows(List<Widget> children) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 720) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        );
      }
      return Column(
        children: [
          for (var i = 0; i < children.length; i += 2)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: children[i]),
                const SizedBox(width: 16),
                Expanded(
                  child: i + 1 < children.length
                      ? children[i + 1]
                      : const SizedBox(),
                ),
              ],
            ),
        ],
      );
    },
  );
  Widget stopChoice(
    String key,
    String? id,
    String kind,
    ValueChanged<String?> update,
  ) {
    final rows = d.stops.where((s) => s.kind == kind).toList();
    return KarvaanChoiceField<String>(
      key: ValueKey('$key:$id:${rows.map((s) => s.id).join(',')}'),
      initialValue: rows.any((s) => s.id == id) ? id : null,
      decoration: bilingualDecoration(
        context,
        InputDecoration(
          label: BilingualCaption(
            (kind == 'PICKUP'
                ? ownedMessage(TripStrings.labels['pickup'])
                : ownedMessage(TripStrings.labels['drop'])),
          ),
        ),
      ),
      items: [
        const DropdownMenuItem(value: null, child: BilingualText(L10n.none)),
        for (final s in rows)
          DropdownMenuItem(
            value: s.id,
            child: Text(
              '${d.stops.indexOf(s) + 1}. ${s.address}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: busy ? null : (v) => setState(() => update(v)),
    );
  }

  Widget amounts(Map values) => TripTotalsStrip(values: values);
  Widget preview(DraftConsignment c) {
    try {
      final q = c.preview();
      return amounts({
        'customer_charge': q.customerCharge,
        'commission': q.commission,
        'owner_entitlement': q.ownerEntitlement,
      });
    } catch (_) {
      return const BilingualText(L10n.checkTheQuoteAndBrokerageValues);
    }
  }

  Widget consignment(
    DraftConsignment c, {
    bool details = true,
    bool pricing = true,
  }) => Card(
    key: ValueKey(c.id),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          BilingualText(
            L10n.consignment.withValues([d.consignments.indexOf(c) + 1]),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (!details && c.customerName != null) Text(c.customerName!),
          if (details)
            picker('customer', c.customerName, () async {
              final r = await chooseMaster(
                context,
                widget.masters,
                MasterKind.party,
                role: 'CUSTOMER',
              );
              if (r != null && mounted) {
                setState(() {
                  c.customer = r.id;
                  c.customerName = r.label;
                });
              }
            }),
          if (details)
            picker(
              'broker',
              c.brokerName,
              () async {
                final r = await chooseMaster(
                  context,
                  widget.masters,
                  MasterKind.party,
                  role: 'BROKER',
                );
                if (r != null && mounted) {
                  setState(() {
                    c.broker = r.id;
                    c.brokerName = r.label;
                  });
                }
              },
              clear: () {
                c.broker = null;
                c.brokerName = null;
                c.commissionValue = '0.00';
                c.fareRevision++;
              },
            ),
          _formRows([
            if (details)
              field(
                '${c.id}:count',
                c.count,
                (v) => c.count = v,
                label: TripStrings.labels['count'],
              ),
            if (pricing)
              field(
                '${c.id}:amount',
                c.amount,
                (v) => c.amount = v,
                label: TripStrings.labels['amount'],
                revision: c.fareRevision,
              ),
          ]),
          if (pricing && d.suggestedFare != null)
            TextButton(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      c.amount = d.suggestedFare!;
                      c.fareRevision++;
                    }),
              child: BilingualCaption(
                moneyLabel([
                  ownedMessage(TripStrings.applySuggestion),
                  d.suggestedFare,
                ]),
              ),
            ),
          if (pricing)
            _formRows([
              choice(
                '${c.id}:mode',
                c.mode,
                ['DEDUCTED', 'ADDED'],
                (v) {
                  if (v != null) c.mode = v;
                },
                label: 'Quote basis: DEDUCTED = customer quote; ADDED = owner fare',
              ),
              choice('${c.id}:method', c.method, ['FIXED', 'PERCENTAGE'], (v) {
                if (v != null) c.method = v;
              }, label: TripStrings.labels['method']),
              field(
                '${c.id}:value',
                c.commissionValue,
                (v) => c.commissionValue = v,
                label: TripStrings.labels['value'],
                revision: c.fareRevision,
              ),
              field(
                '${c.id}:notes',
                c.notes,
                (v) => c.notes = v,
                label: TripStrings.labels['notes'],
              ),
            ]),
          if (pricing) preview(c),
          if (details)
            _formRows([
              stopChoice(
                '${c.id}:pickup',
                c.pickup,
                'PICKUP',
                (v) => c.pickup = v,
              ),
              stopChoice('${c.id}:drop', c.drop, 'DROP', (v) => c.drop = v),
            ]),
          if (details)
            const BilingualText(
              L10n.countIncludesAllCarsIdentifiersAreOptionalCarStops,
            ),
          if (details)
            for (final a in c.cars)
              Card(
                key: ValueKey(a.id),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      field(
                        '${a.id}:identifier',
                        a.identifier,
                        (v) => a.identifier = v,
                        label: TripStrings.labels['identifier'],
                      ),
                      _formRows([
                        stopChoice(
                          '${a.id}:pickup',
                          a.pickup,
                          'PICKUP',
                          (v) => a.pickup = v,
                        ),
                        stopChoice(
                          '${a.id}:drop',
                          a.drop,
                          'DROP',
                          (v) => a.drop = v,
                        ),
                      ]),
                      TextButton(
                        onPressed: busy
                            ? null
                            : () => setState(() => c.cars.remove(a)),
                        child: const BilingualCaption(L10n.remove),
                      ),
                    ],
                  ),
                ),
              ),
          if (details)
            Wrap(
              children: [
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => c.cars.add(DraftCar())),
                  child: const BilingualCaption(L10n.addOptionalIdentifier),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() => d.consignments.remove(c)),
                  child: const BilingualCaption(L10n.removeConsignment),
                ),
              ],
            ),
        ],
      ),
    ),
  );
  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final base = d.toJson();
      final signature = jsonEncode(base);
      if (pendingBase != signature || pendingPayload == null) {
        final warning = await widget.repository.overlap(d);
        if (!mounted) return;
        final confirmation = await showDialog<Map<String, dynamic>>(
          animationStyle: AnimationStyle.noAnimation,
          context: context,
          builder: (_) =>
              _DraftReview(warning: warning, totals: d.previewTotals()),
        );
        if (confirmation == null) return;
        pendingBase = signature;
        pendingRequest = newRecordId();
        pendingPayload = {
          ...base,
          ...confirmation,
          'review_token': warning['review_token'],
        };
      }
      // Keep the entire request across ambiguous network failures, including
      // the overlap ticket: the server may already have committed this draft.
      final saved = await widget.repository.save(
        d.id,
        pendingRequest!,
        d.version,
        pendingPayload!,
      );
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (e is PostgrestException && ['40001', 'PT409'].contains(e.code)) {
        pendingPayload = null;
        pendingBase = null;
        conflicted = true;
      }
      if (mounted) setState(() => error = tripError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<Widget> _stopFields() => [
    const BilingualText(L10n.pickupDropStops),
    for (final s in d.stops)
      Card(
        key: ValueKey(s.id),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: [
              BilingualText(L10n.stop.withValues([d.stops.indexOf(s) + 1])),
              choice('${s.id}:kind', s.kind, ['PICKUP', 'DROP', 'OTHER'], (v) {
                if (v != null) s.kind = v;
              }, label: 'Stop kind'),
              field(
                '${s.id}:address',
                s.address,
                (v) => s.address = v,
                label: TripStrings.address,
              ),
              Wrap(
                children: [
                  TextButton(
                    onPressed: busy || d.stops.indexOf(s) == 0
                        ? null
                        : () => setState(() {
                            final i = d.stops.indexOf(s);
                            d.stops.removeAt(i);
                            d.stops.insert(i - 1, s);
                          }),
                    child: const BilingualCaption(L10n.moveUp),
                  ),
                  TextButton(
                    onPressed: busy || d.stops.indexOf(s) == d.stops.length - 1
                        ? null
                        : () => setState(() {
                            final i = d.stops.indexOf(s);
                            d.stops.removeAt(i);
                            d.stops.insert(i + 1, s);
                          }),
                    child: const BilingualCaption(L10n.moveDown),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => setState(() {
                            if (d.stopUsed(s.id)) {
                              error = TripStrings.stopInUse;
                            } else {
                              d.stops.remove(s);
                            }
                          }),
                    child: const BilingualCaption(L10n.remove),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    TextButton(
      onPressed: busy ? null : () => setState(() => d.stops.add(DraftStop())),
      child: const BilingualCaption(L10n.addStop),
    ),
  ];

  late final _originalDraft = _draftSignature();
  bool _discardPromptOpen = false;

  String _draftSignature() => jsonEncode([
    d.origin,
    d.destination,
    d.route,
    d.vehicle,
    d.driver,
    d.planned,
    d.kind,
    d.notes,
    d.reason,
    for (final stop in d.stops) stop.toJson(),
    for (final item in d.consignments)
      [
        item.id,
        item.customer,
        item.broker,
        item.count,
        item.amount,
        item.mode,
        item.method,
        item.commissionValue,
        item.pickup,
        item.drop,
        item.notes,
        for (final car in item.cars) car.toJson(),
      ],
  ]);

  void _advanceTask() {
    String? problem;
    if (step == 0) {
      if (d.origin == null ||
          d.destination == null ||
          d.origin == d.destination) {
        problem = 'Choose two different offices for the trip.';
      } else if (d.planned.trim().isNotEmpty) {
        try {
          d.plannedDate;
        } on FormatException {
          problem = 'Enter a valid dispatch date (YYYY-MM-DD).';
        }
      }
    } else if (step == 1 && d.vehicle == null) {
      problem = 'Choose a vehicle.';
    }
    setState(() => error = problem);
    if (problem == null) moveStep(step + 1);
  }

  Future<void> _confirmDiscard(bool didPop, Object? result) async {
    if (didPop || busy || _discardPromptOpen) return;
    _discardPromptOpen = true;
    try {
      final discard = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const TaskLabel(TaskCopy.discardDraft),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const TaskLabel(TaskCopy.discardChanges, inline: true),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const TaskLabel(TaskCopy.keepEditing, inline: true),
            ),
          ],
        ),
      );
      if (discard == true && mounted) Navigator.of(context).pop();
    } finally {
      _discardPromptOpen = false;
    }
  }

  Widget _taskEditor() => PopScope(
    canPop: !busy && _originalDraft == _draftSignature(),
    onPopInvokedWithResult: _confirmDiscard,
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): advanceKeyboard,
        const SingleActivator(LogicalKeyboardKey.escape): backKeyboard,
      },
      child: TaskPage(
        key: ValueKey(step),
        title: d.number == null ? L10n.newTrip : Bilingual.data(d.number),
        children: [
          StepHeader(
            step: step + 1,
            count: 5,
            title: [
              TaskCopy.route,
              L10n.selectVehicle,
              L10n.consignmentsStep,
              TaskCopy.amount,
              TaskCopy.check,
            ][step],
          ),
          if (step > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: busy ? null : () => moveStep(step - 1),
                child: const TaskLabel(TaskCopy.back, inline: true),
              ),
            ),
          if (step == 0) ...[
            const TaskLabel(TaskCopy.departFrom),
            for (final origin in widget.offices)
              ChoiceCard(
                label: Bilingual.data(origin['name']),
                icon: Icons.trip_origin,
                selected: d.origin == origin['id'],
                onTap: busy
                    ? null
                    : () async {
                        setState(() => d.origin = origin['id'] as String);
                        if (d.version == 0) await defaults();
                      },
              ),
            picker(
              'destination',
              widget.offices
                      .where((o) => o['id'] == d.destination)
                      .firstOrNull?['name']
                      ?.toString() ??
                  d.destinationName,
              () => pick('destination', MasterKind.office),
            ),
            picker(
              'route',
              d.routeName,
              () => pick('route', MasterKind.route),
              clear: () {
                d.route = null;
                d.routeName = null;
                d.suggestedFare = null;
              },
            ),
            field('planned', d.planned, (v) => d.planned = v),
            if (d.parent != null)
              TaskLabel(
                L10n.linkedReturnOf.withValues([d.parentNumber ?? d.parent]),
              ),
          ],
          if (step == 1) ...[
            picker(
              'vehicle',
              d.registration,
              () => pick('vehicle', MasterKind.vehicle),
            ),
            if (d.ownerName != null)
              TaskLabel(
                L10n.labelValuesfb62fe.withValues([
                  ownedMessage(TripStrings.labels['owner']),
                  d.ownerName,
                ]),
              ),
            picker(
              'driver',
              d.driverName ??
                  (d.driver == null ? null : TripStrings.defaultDriver),
              () => pick('driver', MasterKind.party, role: 'DRIVER'),
              clear: () {
                d.driver = null;
                d.driverName = null;
              },
            ),
            choice('load', d.kind, ['LOADED', 'EMPTY'], (v) {
              if (v == 'EMPTY' && d.consignments.isNotEmpty) {
                error = TripStrings.emptySwitch;
              } else if (v != null) {
                d.kind = v;
              }
            }),
            field('notes', d.notes, (v) => d.notes = v),
            if (d.version > 0) field('reason', d.reason, (v) => d.reason = v),
          ],
          if (step == 2) ...[
            ..._stopFields(),
            for (final c in d.consignments) consignment(c, pricing: false),
            if (d.kind == 'LOADED')
              BigActionButton(
                label: L10n.addConsignment,
                outline: true,
                onPressed: busy
                    ? null
                    : () => setState(
                        () => d.consignments.add(DraftConsignment()),
                      ),
              ),
          ],
          if (step == 3) ...[
            for (final c in d.consignments) consignment(c, details: false),
            if (d.consignments.isEmpty)
              const TaskLabel(
                L10n.draftQuotesArePotentialFareNoEarningsOrPayment,
                weight: FontWeight.w400,
              ),
          ],
          if (step == 4) reviewSummary(),
          if (error != null)
            BilingualOwnedText(error!, key: const Key('trip-error')),
          if (busy) const LinearProgressIndicator(),
          BigActionButton(
            label: step < 4 ? L10n.next : L10n.reviewAndSaveDraft,
            onPressed: busy || (step == 4 && conflicted)
                ? null
                : step < 4
                ? _advanceTask
                : save,
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) =>
      TaskPresentation.of(context) ? _taskEditor() : _previousEditor(context);

  Widget _previousEditor(BuildContext context) => PopScope(
    canPop: !busy,
    child: CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): advanceKeyboard,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): advanceKeyboard,
        const SingleActivator(LogicalKeyboardKey.escape): backKeyboard,
      },
      child: Scaffold(
        appBar: AppBar(
          toolbarHeight: 88 * MediaQuery.textScalerOf(context).scale(1),
          title: BilingualText(
            d.number != null ? Bilingual.data(d.number) : L10n.newDraft,
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  // Step row (GPT QA F07): three equal buttons while
                  // each step keeps a readable minimum width; below
                  // that the row scrolls sideways at natural step
                  // widths — with the same fade + chevron affordance
                  // as the Trips status chips — so a long bilingual
                  // label like "Consignments" is never squeezed into
                  // a mid-word break.
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final scale = MediaQuery.textScalerOf(context)
                          .scale(1)
                          .clamp(1.0, 2.0);
                      final minStepWidth = 148 * scale;
                      // The step-row chevron overlay's footprint. The
                      // scrollable row carries this same width as end
                      // padding, so the final step can scroll completely
                      // clear of the overlay and its centre stays
                      // tappable (Q4: the overlay previously sat on top
                      // of the Review step and intercepted its taps).
                      const stepChevronFootprint = 48.0;
                      Widget stepButton(int i) => OutlinedButton(
                        key: ValueKey('trip-step-$i'),
                        onPressed: busy ? null : () => moveStep(i),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.all(8),
                          backgroundColor: step == i
                              ? KarvaanDesign.primarySurface
                              : Colors.white,
                        ),
                        child: BilingualText(
                          [
                            L10n.journeyStep,
                            L10n.consignmentsStep,
                            L10n.reviewStep,
                          ][i],
                        ),
                      );
                      if (constraints.maxWidth >= minStepWidth * 3 + 16) {
                        return Row(
                          spacing: 8,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < 3; i++)
                              Expanded(child: stepButton(i)),
                          ],
                        );
                      }
                      return Stack(
                        children: [
                          NotificationListener<ScrollMetricsNotification>(
                            onNotification: (notification) {
                              final overflow =
                                  notification.metrics.maxScrollExtent > 0;
                              if (overflow != stepsOverflow && mounted) {
                                setState(() => stepsOverflow = overflow);
                              }
                              return false;
                            },
                            child: SingleChildScrollView(
                              key: const ValueKey('trip-steps-scroll'),
                              controller: stepScroll,
                              scrollDirection: Axis.horizontal,
                              // Buttons take their natural width here, so
                              // a label always gets the room its longest
                              // line needs — it can never wrap mid-word.
                              // The end padding matches the chevron
                              // overlay's footprint, so at full scroll the
                              // last step sits entirely left of the overlay
                              // instead of underneath it (Q4).
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  right: stepChevronFootprint,
                                ),
                                child: Row(
                                  spacing: 8,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (var i = 0; i < 3; i++) stepButton(i),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (stepsOverflow)
                            Positioned(
                              right: 0,
                              top: 0,
                              bottom: 0,
                              child: SizedBox(
                                width: stepChevronFootprint,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.centerLeft,
                                      end: Alignment.centerRight,
                                      colors: [
                                        KarvaanDesign.background.withValues(
                                          alpha: 0,
                                        ),
                                        KarvaanDesign.background,
                                      ],
                                    ),
                                  ),
                                  child: IconButton(
                                    key: const ValueKey('trip-steps-next'),
                                    iconSize: 18,
                                    tooltip: L10n.next.inMode(
                                      LanguageModeStore.instance.mode.value,
                                    ),
                                    icon: const Icon(Icons.chevron_right),
                                    onPressed: () => stepScroll.animateTo(
                                      (stepScroll.offset + 220).clamp(
                                        0,
                                        stepScroll.position.maxScrollExtent,
                                      ),
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      curve: Curves.easeOut,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration:
                        MediaQuery.disableAnimationsOf(context) ||
                            MediaQuery.accessibleNavigationOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 250),
                    child: ListView(
                      key: ValueKey('trip-step-content-$step'),
                      padding: const EdgeInsets.all(16),
                      children: [
                        if (step == 0) ...[
                          const BilingualText(
                            L10n.draftQuotesArePotentialFareNoEarningsOrPayment,
                          ),
                          if (d.parent != null)
                            BilingualText(
                              L10n.linkedReturnOf.withValues([
                                d.parentNumber ?? d.parent,
                              ]),
                            ),
                          _formRows([
                            picker(
                              'vehicle',
                              d.registration,
                              () => pick('vehicle', MasterKind.vehicle),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: BilingualText(
                                L10n.labelValuesfb62fe.withValues([
                                  ownedMessage(TripStrings.labels['owner']),
                                  d.ownerName ?? L10n.reconciledOnSave,
                                ]),
                              ),
                            ),
                            picker(
                              'driver',
                              d.driverName ??
                                  (d.driver == null
                                      ? null
                                      : TripStrings.defaultDriver),
                              () => pick(
                                'driver',
                                MasterKind.party,
                                role: 'DRIVER',
                              ),
                              clear: () {
                                d.driver = null;
                                d.driverName = null;
                              },
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: KarvaanChoiceField<String>(
                                key: ValueKey('origin:${d.origin}'),
                                initialValue:
                                    widget.offices.any(
                                      (o) => o['id'] == d.origin,
                                    )
                                    ? d.origin
                                    : null,
                                decoration: bilingualDecoration(
                                  context,
                                  InputDecoration(
                                    label: BilingualOwnedCaption(
                                      TripStrings.labels['origin'],
                                    ),
                                  ),
                                ),
                                items: [
                                  for (final o in widget.offices)
                                    DropdownMenuItem(
                                      value: o['id'] as String,
                                      child: Text(o['name'] as String),
                                    ),
                                ],
                                onChanged: busy
                                    ? null
                                    : (v) async {
                                        setState(() => d.origin = v);
                                        if (d.version == 0) await defaults();
                                      },
                              ),
                            ),
                            picker(
                              'destination',
                              widget.offices
                                      .where((o) => o['id'] == d.destination)
                                      .map((o) => o['name'])
                                      .firstOrNull
                                      ?.toString() ??
                                  d.destinationName ??
                                  (d.destination == null
                                      ? null
                                      : 'Selected office'),
                              () => pick('destination', MasterKind.office),
                            ),
                            picker(
                              'route',
                              d.routeName,
                              () => pick('route', MasterKind.route),
                              clear: () {
                                d.route = null;
                                d.routeName = null;
                                d.suggestedFare = null;
                              },
                            ),
                            field('planned', d.planned, (v) => d.planned = v),
                            choice('load', d.kind, ['LOADED', 'EMPTY'], (v) {
                              if (v == 'EMPTY' && d.consignments.isNotEmpty) {
                                error = TripStrings.emptySwitch;
                              } else if (v != null) {
                                d.kind = v;
                              }
                            }),
                          ]),
                          field('notes', d.notes, (v) => d.notes = v),

                          if (d.version > 0)
                            field('reason', d.reason, (v) => d.reason = v),
                        ],
                        if (step == 1) ...[
                          ..._stopFields(),
                          for (final c in d.consignments) consignment(c),
                          if (d.kind == 'LOADED')
                            TextButton(
                              onPressed: busy
                                  ? null
                                  : () => setState(
                                      () => d.consignments.add(
                                        DraftConsignment(),
                                      ),
                                    ),
                              child: const BilingualCaption(
                                L10n.addConsignment,
                              ),
                            ),
                        ],
                        if (step == 2) reviewSummary(),
                        if (busy) const LinearProgressIndicator(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        bottomNavigationBar: LayoutBuilder(
          builder: (context, constraints) => ConstrainedBox(
            constraints: BoxConstraints(maxHeight: constraints.maxHeight * .4),
            child: SingleChildScrollView(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: KarvaanGlass(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (error != null)
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 160),
                              child: SingleChildScrollView(
                                child: BilingualOwnedText(
                                  error!,
                                  key: const Key('trip-error'),
                                ),
                              ),
                            ),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            spacing: 16,
                            runSpacing: 8,
                            children: [
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  if (step > 0)
                                    OutlinedButton(
                                      key: const Key('trip-previous'),
                                      onPressed: busy
                                          ? null
                                          : () => moveStep(step - 1),
                                      child: const BilingualCaption(
                                        L10n.previous,
                                      ),
                                    ),
                                  OutlinedButton(
                                    key: const Key('trip-cancel'),
                                    onPressed: busy
                                        ? null
                                        : () => Navigator.pop(context),
                                    child: const BilingualCaption(L10n.cancel),
                                  ),
                                ],
                              ),
                              if (step < 2)
                                FilledButton(
                                  key: const Key('trip-next'),
                                  onPressed: busy
                                      ? null
                                      : () => moveStep(step + 1),
                                  child: const BilingualCaption(L10n.next),
                                )
                              else
                                FilledButton(
                                  onPressed: busy || conflicted ? null : save,
                                  child: const BilingualCaption(
                                    L10n.reviewAndSaveDraft,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _DraftReview extends StatefulWidget {
  const _DraftReview({required this.warning, required this.totals});
  final Map<String, dynamic> warning;
  final Map<String, String> totals;
  @override
  State<_DraftReview> createState() => _DraftReviewState();
}

class _DraftReviewState extends State<_DraftReview> {
  bool confirmed = false;
  final reason = TextEditingController();
  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final needed = widget.warning['requires_confirmation'] == true;
    return AlertDialog(
      scrollable: true,
      title: const BilingualText(L10n.reviewDraft),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const BilingualText(
              L10n.draftQuotesArePotentialFareNoEarningsOrPayment,
            ),
            TripTotalsStrip(values: widget.totals, hero: true),
            if (needed) ...[
              const BilingualText(
                L10n.anotherDispatchedJourneyUsesThisVehicleReviewAndConfirm,
              ),
              for (final t in widget.warning['visible_trips'] as List)
                BilingualText(
                  L10n.labelValuescd55a9.withValues([
                    t['trip_number'],
                    t['dispatch_date'],
                  ]),
                ),
              if (widget.warning['restricted_conflict'] == true)
                const BilingualText(
                  L10n.anActiveJourneyOutsideYourOfficeScopeAlsoUses,
                ),
              CheckboxListTile(
                value: confirmed,
                onChanged: (v) => setState(() => confirmed = v!),
                title: const BilingualText(L10n.iReviewedThisVehicleOverlap),
              ),
              TextField(
                controller: reason,
                maxLength: 500,
                decoration: bilingualDecoration(
                  context,
                  InputDecoration(
                    label: BilingualCaption(L10n.reasonForAllowingTheOverlap),
                  ),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const BilingualCaption(L10n.cancel),
        ),
        FilledButton(
          onPressed: needed && (!confirmed || reason.text.trim().isEmpty)
              ? null
              : () => Navigator.pop(context, <String, dynamic>{
                  'overlap_confirmed': needed,
                  'overlap_reason': needed ? reason.text.trim() : null,
                }),
          child: const BilingualCaption(L10n.confirmSave),
        ),
      ],
    );
  }
}

class TripDetail extends StatefulWidget {
  const TripDetail({
    super.key,
    required this.repository,
    required this.id,
    required this.canReturn,
    required this.onEdit,
    this.saved = false,
    this.initialTab = 0,
    this.finance,
    this.balanceChanges,
    this.guard = unguardedTrip,
    this.onPayments,
    this.onCorrections,
    this.onExpenses,
    this.onTripExpense,
    this.onInvoice,
    this.embedded = false,
    this.onClose,
  });
  final TripRepository repository;
  final Future<void> Function()? onPayments, onCorrections, onExpenses;
  final Future<void> Function(Map<String, dynamic>)? onTripExpense;
  final void Function(
    String trip,
    String tripNumber,
    String customer,
    String customerName,
  )?
  onInvoice;
  final Widget Function(Widget) guard;
  final String id;
  final bool saved;
  final int initialTab;
  final FinancialCommands? finance;
  final Listenable? balanceChanges;
  final bool Function(String) canReturn;
  final Future<void> Function(TripDraft) onEdit;

  /// Side-panel presentation (reports pass): no Scaffold/AppBar of its
  /// own. Both presentations scroll their header and tabs together.
  final bool embedded;
  final VoidCallback? onClose;
  @override
  State<TripDetail> createState() => _TripDetailState();
}

class _TripDetailState extends State<TripDetail> {
  late int tab;

  /// Memoized get_trip_financials read for the outstanding figure and the
  /// Money tab. Presentation-only; null when no finance commands are wired.
  Future<Map<String, dynamic>>? _financials;

  Future<Map<String, dynamic>>? _loadFinancials() {
    final finance = widget.finance;
    if (finance == null || !_looksLikeUuid(widget.id)) return null;
    return finance.trip(RecordId(widget.id));
  }

  final _tabStrip = GlobalKey();
  late bool _showInitialTab = widget.initialTab != 0;

  void revealTabs() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final anchor = _tabStrip.currentContext;
    if (anchor != null) Scrollable.ensureVisible(anchor);
  });

  void selectTab(int value) {
    setState(() => tab = value);
    revealTabs();
  }

  late Future<Map<String, dynamic>> data;
  @override
  void initState() {
    super.initState();
    widget.balanceChanges?.addListener(_refreshFinancials);
    tab = widget.initialTab;
    data = widget.repository.detail(widget.id);
    _financials = _loadFinancials();
  }

  @override
  void dispose() {
    widget.balanceChanges?.removeListener(_refreshFinancials);
    super.dispose();
  }

  void _refreshFinancials() => setState(() => _financials = _loadFinancials());

  void reload() {
    setState(() {
      data = widget.repository.detail(widget.id);
      _financials = _loadFinancials();
    });
  }

  /// Hero totals strip. The outstanding cell renders once get_trip_financials
  /// resolves; until then the three quote cells stand alone. Nothing is
  /// guessed while loading or on error.
  Widget _heroTotals(Map totals) {
    final financials = _financials;
    if (financials == null) {
      // Compact figures in the side panel; hero size only full-page.
      return TripTotalsStrip(values: totals, hero: !widget.embedded);
    }
    return FutureBuilder<Map<String, dynamic>>(
      future: financials,
      builder: (context, snapshot) {
        String? outstanding;
        if (snapshot.connectionState == ConnectionState.done &&
            snapshot.hasData) {
          try {
            outstanding = tripCustomerOutstanding(snapshot.data!);
          } on FormatException {
            outstanding = null;
          }
        }
        return TripTotalsStrip(
          values: totals,
          hero: !widget.embedded,
          outstanding: outstanding,
        );
      },
    );
  }

  /// Per-trip paid-vs-outstanding in the Money tab. The billed total is the
  /// totals strip above; this section shows the open customer outstanding
  /// (highlighted, with the settled zero-state) plus the open claims behind
  /// it, each deep-linking to Payments & allocations. No "paid" figure is
  /// computed here — the backend owns that arithmetic.
  Widget _moneyOutstanding(List consignments) {
    final financials = _financials;
    if (financials == null) return const SizedBox.shrink();
    return FutureBuilder<Map<String, dynamic>>(
      future: financials,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.only(top: 16),
            child: BilingualOwnedText(tripError(snapshot.error!)),
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.only(top: 16),
            child: LinearProgressIndicator(),
          );
        }
        try {
          return _moneyOutstandingBody(snapshot.data!, consignments);
        } on FormatException {
          return const SizedBox.shrink();
        }
      },
    );
  }

  Widget _moneyOutstandingBody(Map<String, dynamic> data, List consignments) {
    final outstanding = tripCustomerOutstanding(data) ?? '0.00';
    final settled = LedgerAmount.fromJson(outstanding).paisa == BigInt.zero;
    final claims = <Map>[];
    for (final c in (data['claims'] as List? ?? [])) {
      if (c is Map && c['account_purpose'] == 'CUSTOMER_RECEIVABLE') {
        claims.add(c);
      }
    }
    final balances = (data['balances'] as List? ?? const []).whereType<Map>();
    final otherBalances = <(Bilingual, String)>[];
    for (final (purpose, label) in [
      (
        'OWNER_PAYABLE',
        TaskPresentation.of(context) ? TaskCopy.wePay : L10n.settlementsDue,
      ),
      ('CUSTODY_RECEIVABLE', L10n.moneyHeld),
    ]) {
      final matching = balances.where(
        (balance) => balance['account_purpose'] == purpose,
      );
      if (matching.isEmpty) continue;
      final amount = matching.fold(
        BigInt.zero,
        (sum, balance) => sum + LedgerAmount.fromJson(balance['balance']).paisa,
      );
      otherBalances.add((
        label,
        displayMoney(displayBalance(purpose, _decimalString(amount))),
      ));
    }
    final type = Theme.of(context).textTheme;
    Bilingual claimLabel(Map c) {
      final consignment = consignments
          .where((s) => s is Map && s['id'] == c['consignment_id'])
          .firstOrNull;
      final customer = consignment is Map
          ? (consignment['customer_name'] ?? '').toString()
          : '';
      // The branch catalogue owns the bilingual purpose wording; only
      // CUSTOMER_RECEIVABLE claims reach this section.
      const purpose = L10n.customerOutstanding;
      if (customer.isEmpty) return purpose;
      return L10n.labelValuescd55a9.withValues([
        Bilingual.data(customer),
        purpose,
      ]);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: KarvaanDesign.moneySurface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (settled)
                BilingualText(
                  const Bilingual(
                    'trip.customerCleared',
                    'Customer balance cleared',
                    'گاہک کا بقایا ادا ہو گیا',
                  ),
                  style: type.headlineSmall?.copyWith(
                    color: KarvaanDesign.accent,
                  ),
                )
              else
                KarvaanFigure(
                  displayMoney(outstanding),
                  style: type.headlineSmall?.copyWith(
                    color: KarvaanDesign.accent,
                  ),
                ),
              const SizedBox(height: 4),
              BilingualText(L10n.customerOutstanding, style: type.bodySmall),
            ],
          ),
        ),
        for (final (label, amount) in otherBalances)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: BilingualInlineLine(label, value: Bilingual.data(amount)),
          ),
        if (claims.isNotEmpty && widget.onPayments != null) ...[
          const SizedBox(height: 8),
          for (final c in claims)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: BilingualText(
                      claimLabel(c),
                      style: type.bodySmall?.copyWith(
                        color: KarvaanDesign.secondary,
                      ),
                    ),
                  ),
                  PaperTrailAmount(
                    formatted: displayMoney(c['remaining']),
                    onTap: widget.onPayments!,
                    semanticLabel:
                        '${L10n.customerOutstandingAccessibility} ${displayMoney(c['remaining'])}',
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Future<void> operate(
    TripAction action,
    Map<String, dynamic> trip, {
    String? consignment,
  }) async {
    final committed = await showDialog<Map<String, dynamic>>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      barrierDismissible: false,
      builder: (_) => widget.guard(
        TripOperationDialog(
          repository: widget.repository,
          trip: trip,
          action: action,
          consignment: consignment,
        ),
      ),
    );
    if (committed != null && mounted) {
      reload();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: BilingualText(
            L10n.operationCommittedCurrentServerRecordShown,
          ),
        ),
      );
    }
  }

  Future<void> history() => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => widget.guard(
        TripHistory(repository: widget.repository, id: widget.id),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final taskView = TaskPresentation.of(context);
    final refresh = IconButton(
      onPressed: reload,
      icon: const Icon(Icons.refresh),
      tooltip: L10n.searchRefreshAccessibility,
    );
    final pageHeader = AppBar(
      primary: false,
      toolbarHeight: 88 * MediaQuery.textScalerOf(context).scale(1),
      title: const BilingualText(L10n.tripDetails),
      actions: [refresh],
    );
    final detailBody = FutureBuilder<Map<String, dynamic>>(
      future: data,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: BilingualOwnedText(tripError(snapshot.error!)),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final r = snapshot.data!;
        final stops = r['stops'] as List;
        Bilingual stopLabel(dynamic id) {
          final stop = stops.where((s) => s['id'] == id).firstOrNull;
          if (id == null || stop == null) return ownedMessage(TripStrings.none);
          return Bilingual.data('${stop['position']}. ${stop['address']}');
        }

        final heroCard = Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.saved)
                  const BilingualText(
                    L10n.draftSavedServerCalculatedAmountsShownBelow,
                  ),
                // Pure identifiers print once, LTR, with no Urdu mirror.
                if (taskView)
                  RouteCard.record(r)
                else
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${r['trip_number']} · ${r['registration']}',
                        style: Theme.of(context).textTheme.titleMedium,
                        textDirection: TextDirection.ltr,
                      ),
                      TripStatusBadge(r['state'] as String),
                    ],
                  ),
                const SizedBox(height: 12),
                _heroTotals(r['totals'] as Map),
                const SizedBox(height: 12),
                if (!taskView)
                  TripRouteLine(
                    origin: (r['origin_name'] ?? '').toString(),
                    originMeta: displayTimestamp(
                      (r['dispatch_date'] ?? r['planned_dispatch_date'] ?? '')
                          .toString(),
                    ),
                    destination: (r['destination_name'] ?? '').toString(),
                    destinationMeta: r['arrival_date'] == null
                        ? r['state'] == 'DISPATCHED'
                              ? const Bilingual(
                                  'trip.awaitingArrival',
                                  'Awaiting arrival',
                                  'آمد کا انتظار',
                                ).inMode(LanguageModeStore.instance.mode.value)
                              : ''
                        : displayTimestamp(r['arrival_date']),
                    stopDots: stops.length,
                  ),
                const SizedBox(height: 12),
                _FactGrid(
                  facts: [
                    (
                      L10n.ownerName,
                      Bilingual.data(
                        (r['owner_snapshot'] as Map)['display_name'].toString(),
                      ),
                    ),
                    (
                      L10n.driverName,
                      r['driver_name'] == null
                          ? ownedMessage(TripStrings.none)
                          : Bilingual.data(r['driver_name'].toString()),
                    ),
                    (
                      L10n.routeLabel,
                      (r['route_snapshot'] as Map)['code'] == null
                          ? ownedMessage(TripStrings.none)
                          : Bilingual.data(
                              (r['route_snapshot'] as Map)['code'].toString(),
                            ),
                    ),
                    (L10n.historyFieldLoad, loadKindLabel(r['load_kind'])),
                    (
                      L10n.plannedDateLabel,
                      _dateFact(r['planned_dispatch_date']),
                    ),
                    (L10n.dispatchDate, _dateFact(r['dispatch_date'])),
                    (L10n.arrivalDate, _dateFact(r['arrival_date'])),
                    (
                      L10n.historyFieldCars,
                      Bilingual.data('${(r['totals'] as Map)['car_count']}'),
                    ),
                  ],
                ),
                ExpandableNote((r['notes'] ?? '').toString()),
                if (r['overlap_confirmed'] == true)
                  BilingualText(
                    L10n.overlapReviewed.withValues([r['overlap_reason']]),
                  ),
                Wrap(
                  children: [
                    for (final action in [
                      TripAction.dispatch,
                      TripAction.arrive,
                    ])
                      if (r[action.permission] == true)
                        FilledButton(
                          onPressed: () => operate(action, r),
                          child: BilingualOwnedCaption(action.label),
                        ),
                    if (widget.onCorrections != null ||
                        TripAction.values.any(
                          (a) =>
                              a != TripAction.dispatch &&
                              a != TripAction.arrive &&
                              a != TripAction.cancelConsignment &&
                              r[a.permission] == true,
                        ))
                      PopupMenuButton<String>(
                        popUpAnimationStyle: AnimationStyle.noAnimation,
                        tooltip: L10n.correctionsAndCancellationAccessibility,
                        onSelected: (key) {
                          if (key == 'financial') {
                            widget.onCorrections?.call();
                          } else {
                            operate(
                              TripAction.values.firstWhere((a) => a.key == key),
                              r,
                            );
                          }
                        },
                        itemBuilder: (_) => [
                          if (widget.onCorrections != null)
                            const PopupMenuItem(
                              value: 'financial',
                              child: BilingualText(
                                L10n.correctionsAndCancellation,
                              ),
                            ),
                          for (final action in TripAction.values.where(
                            (a) =>
                                a != TripAction.dispatch &&
                                a != TripAction.arrive &&
                                a != TripAction.cancelConsignment,
                          ))
                            if (r[action.permission] == true)
                              PopupMenuItem(
                                value: action.key,
                                child: BilingualOwnedText(action.label),
                              ),
                        ],
                      ),
                    TextButton(
                      onPressed: history,
                      child: const BilingualCaption(L10n.history),
                    ),
                    if (widget.onPayments != null)
                      TextButton(
                        onPressed: widget.onPayments,
                        child: const BilingualCaption(
                          L10n.paymentsAndAllocations,
                        ),
                      ),
                    if (r['can_edit'] == true)
                      TextButton(
                        onPressed: () async {
                          await widget.onEdit(TripDraft.fromDetail(r));
                          if (mounted) reload();
                        },
                        child: const BilingualCaption(L10n.editDraft),
                      ),
                    if (r['state'] != 'CANCELLED' &&
                        widget.canReturn(r['destination_office_id'] as String))
                      TextButton(
                        onPressed: () => widget.onEdit(TripDraft.returnFrom(r)),
                        child: const BilingualCaption(L10n.createLinkedReturn),
                      ),
                  ],
                ),
                if (r['state'] != 'CANCELLED' &&
                    !widget.canReturn(r['destination_office_id'] as String))
                  const BilingualText(TaskCopy.returnOfficeAccess),
                if (r['return_of_trip_id'] != null)
                  TextButton(
                    onPressed: () =>
                        openLinked(r['return_of_trip_id'] as String),
                    child: const BilingualCaption(L10n.originalTrip),
                  ),
                for (final t in r['linked_returns'] as List)
                  TextButton(
                    onPressed: () => openLinked(t['id'] as String),
                    child: BilingualCaption(
                      L10n.returnMessage.withValues([
                        t['trip_number'],
                        t['load_kind'],
                      ]),
                    ),
                  ),
              ],
            ),
          ),
        );
        final tabBar = KarvaanTabBar(
          key: _tabStrip,
          labels: const [
            L10n.consignmentsStep,
            L10n.moneyNavigation,
            L10n.expensesTab,
            L10n.history,
          ],
          selected: tab,
          onSelected: selectTab,
        );
        final tabContent = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (tab == 0) ...[
              if (stops.isNotEmpty) const BilingualText(L10n.pickupDropStops),
              for (final s in stops)
                BilingualText(
                  L10n.stopRecordIdentity.withValues([
                    s['position'],
                    ownedMessage(s['kind']),
                    s['address'],
                  ]),
                ),
              for (final c in r['consignments'] as List)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              // Single bilingual line: values stay in
                              // place, only the label is translated.
                              child: BilingualInlineLine(
                                L10n.customerLine,
                                value: Bilingual.data(
                                  '${c['customer_name']} · ${consignmentStateLabel(c['state']).en} · ${c['car_count']}',
                                ),
                              ),
                            ),
                            // Destructive actions never sit next to
                            // ordinary buttons: cancellation lives in
                            // an overflow menu whose confirmation
                            // sheet narrates what will be reversed.
                            if (r['can_cancel_consignment'] == true &&
                                c['state'] == 'ACTIVE')
                              PopupMenuButton<String>(
                                key: ValueKey('consignment-menu-${c['id']}'),
                                popUpAnimationStyle: AnimationStyle.noAnimation,
                                tooltip: L10n
                                    .correctionsAndCancellationAccessibility,
                                onSelected: (_) => operate(
                                  TripAction.cancelConsignment,
                                  r,
                                  consignment: c['id'] as String,
                                ),
                                itemBuilder: (_) => [
                                  PopupMenuItem(
                                    value: 'cancel',
                                    child: BilingualOwnedCaption(
                                      TripAction.cancelConsignment.label,
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        ),
                        if (widget.onInvoice != null &&
                            c['state'] != 'CANCELLED' &&
                            r['earnings_recognized'] == true &&
                            c['customer_id'] is String)
                          TextButton.icon(
                            onPressed: () => widget.onInvoice!(
                              widget.id,
                              r['trip_number'] as String,
                              c['customer_id'] as String,
                              c['customer_name'] as String,
                            ),
                            icon: const Icon(Icons.description_outlined),
                            label: const BilingualCaption(
                              Bilingual(
                                'trip.createInvoice',
                                'Create invoice',
                                'بل بنائیں',
                              ),
                            ),
                          ),
                        BilingualInlineLine(
                          L10n.brokerLine,
                          value: c['broker_name'] == null
                              ? ownedMessage(TripStrings.none)
                              : Bilingual.data(c['broker_name'].toString()),
                        ),
                        // The ledger strip (plan §5.4): fare →
                        // −commission → =net, each amount once.
                        LedgerStrip(
                          segments: [
                            LedgerSegment(
                              label: L10n.agreedFare,
                              formattedValue: displayMoney(c['quoted_amount']),
                            ),
                            LedgerSegment(
                              label: c['commission_method'] == 'FIXED'
                                  ? L10n.brokerCommissionFixed
                                  : L10n.brokerCommissionPercent,
                              formattedValue:
                                  '− ${displayMoney(c['commission'])}',
                            ),
                            LedgerSegment(
                              label: L10n.netOwnerShare,
                              formattedValue:
                                  '= ${displayMoney(c['owner_entitlement'])}',
                            ),
                          ],
                        ),
                        BilingualText(
                          L10n.pickupDrop.withValues([
                            stopLabel(c['pickup_stop_id']),
                            stopLabel(c['drop_stop_id']),
                          ]),
                        ),
                        if ((c['notes'] ?? '').toString().trim().isNotEmpty)
                          Text(c['notes'].toString()),
                        for (final a in c['cars'] as List)
                          BilingualText(
                            L10n.pickupDrop68b36c.withValues([
                              a['identifier'],
                              stopLabel(a['pickup_stop_id']),
                              stopLabel(a['drop_stop_id']),
                            ]),
                          ),
                      ],
                    ),
                  ),
                ),
            ],
            if (tab == 1)
              KarvaanSection(
                title: L10n.moneyNavigation,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Ledger strip on top (plan §5.4); the open
                    // outstanding stays a separate green callout.
                    LedgerStrip(
                      segments: [
                        LedgerSegment(
                          label: ownedMessage(
                            TripStrings.labels['customer_charge'],
                          ),
                          formattedValue: displayMoney(
                            (r['totals'] as Map)['customer_charge'],
                          ),
                        ),
                        LedgerSegment(
                          label: ownedMessage(TripStrings.labels['commission']),
                          formattedValue:
                              '− ${displayMoney((r['totals'] as Map)['commission'])}',
                        ),
                        LedgerSegment(
                          label: ownedMessage(
                            TripStrings.labels['owner_entitlement'],
                          ),
                          formattedValue:
                              '= ${displayMoney((r['totals'] as Map)['owner_entitlement'])}',
                        ),
                      ],
                    ),
                    _moneyOutstanding(r['consignments'] as List? ?? const []),
                    if (widget.onPayments != null)
                      OutlinedButton(
                        onPressed: widget.onPayments,
                        child: const BilingualCaption(
                          L10n.paymentsAndAllocations,
                        ),
                      ),
                  ],
                ),
              ),
            if (tab == 2)
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: widget.onTripExpense == null
                      ? widget.onExpenses
                      : () => widget.onTripExpense!(r),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: BilingualCaption(
                    widget.onTripExpense == null
                        ? L10n.expensesAndReimbursements
                        : const Bilingual(
                            'trip.recordExpense',
                            'Record trip expense',
                            'ٹرپ کا خرچ درج کریں',
                          ),
                  ),
                ),
              ),
            if (tab == 3)
              TripHistory(
                repository: widget.repository,
                id: widget.id,
                embedded: true,
              ),
          ],
        );
        if (_showInitialTab) {
          _showInitialTab = false;
          revealTabs();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: heroCard,
            ),
            tabBar,
            Padding(padding: const EdgeInsets.all(16), child: tabContent),
          ],
        );
      },
    );
    final scrollView = SingleChildScrollView(
      key: const ValueKey('trip-detail-scroll'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.embedded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
              child: Row(
                children: [
                  const Expanded(child: BilingualText(L10n.tripDetails)),
                  refresh,
                  if (widget.onClose != null)
                    IconButton(
                      onPressed: widget.onClose,
                      icon: const Icon(Icons.close),
                      tooltip: L10n.close.inline,
                    ),
                ],
              ),
            )
          else
            SizedBox(
              height: pageHeader.preferredSize.height,
              child: pageHeader,
            ),
          detailBody,
        ],
      ),
    );
    if (widget.embedded) {
      return ColoredBox(color: KarvaanDesign.background, child: scrollView);
    }
    return Scaffold(body: SafeArea(bottom: false, child: scrollView));
  }

  Future<void> openLinked(String id) => Navigator.push<void>(
    context,
    MaterialPageRoute(
      builder: (_) => widget.guard(
        TripDetail(
          repository: widget.repository,
          id: id,
          canReturn: widget.canReturn,
          onEdit: widget.onEdit,
          onExpenses: widget.onExpenses,
          onTripExpense: widget.onTripExpense,
          onInvoice: widget.onInvoice,
          finance: widget.finance,
          balanceChanges: widget.balanceChanges,
          guard: widget.guard,
        ),
      ),
    ),
  );
}
