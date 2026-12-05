import 'package:flutter/material.dart';

import '../../app/bilingual.dart';
import '../../app/karvaan_components.dart';
import '../../app/karvaan_design.dart';
import '../../app/karvaan_patterns.dart';
import '../../app/shell_header.dart';
import '../../app/task_design.dart';
import '../reports/report_repository.dart';
import '../reports/report_tasks.dart' show moneyQuestions;
import 'financial_repository.dart' show LedgerAmount;

/// Balances-first Money workspace (plan §5.5): three balance summaries over
/// a party balances table. The money questions are about parties, not trips;
/// trip-level work stays one tap away via "View trips", which opens the
/// existing money-mode trip list. Presentation only — all figures come from
/// the existing report reads; nothing is computed here beyond zero checks.
class MoneyWorkspace extends StatefulWidget {
  const MoneyWorkspace({
    super.key,
    required this.reports,
    required this.onViewTrips,
    this.onPartyStatement,
    this.onHeldMoney,
    this.initialMetric,
    this.balanceChanges,
    this.onPayment,
    this.onTransactions,
    this.guard = _unguarded,
  });
  static Widget _unguarded(Widget page) => page;
  final ReportCommands reports;
  final VoidCallback onViewTrips;
  final String? initialMetric;
  final Listenable? balanceChanges;
  final void Function(bool receive, {String? party, String? name})? onPayment;
  final VoidCallback? onTransactions;
  final Widget Function(Widget) guard;
  final void Function(
    String kind,
    String party,
    String name,
    Map<String, dynamic> filters,
  )?
  onPartyStatement;
  final void Function(String party, String name, Map<String, dynamic> filters)?
  onHeldMoney;
  @override
  State<MoneyWorkspace> createState() => _MoneyWorkspaceState();
}

class _MoneyWorkspaceState extends State<MoneyWorkspace> {
  late Future<Map<String, dynamic>> monthly;
  late Future<Map<String, dynamic>> claims;

  /// Party-table sort (reports pass): page-local over the loaded rows.
  int? _partySortColumn;
  bool _partySortAscending = true;

  late Map<String, dynamic> _filters;
  Map<String, dynamic> _currentFilters() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final from = '${now.year}-${two(now.month)}-01';
    final to = DateTime(
      now.year,
      now.month + 1,
      0,
    ).toIso8601String().substring(0, 10);
    return {
      'from': from,
      'to': to,
      'office_id': null,
      'vehicle_id': null,
      'owner_id': null,
      'trip_id': null,
      'search': '',
    };
  }

  @override
  void initState() {
    super.initState();
    _load();
    widget.balanceChanges?.addListener(reload);
  }

  @override
  void dispose() {
    widget.balanceChanges?.removeListener(reload);
    super.dispose();
  }

  void _load() {
    _filters = _currentFilters();
    monthly = widget.reports.report('MONTHLY_VEHICLE', _filters);
    claims = widget.reports.report('CLAIMS', _filters);
  }

  void reload() => setState(_load);

  bool _nonZero(Object? amount) {
    if (amount == null) return false;
    try {
      return LedgerAmount.fromJson(amount).paisa != BigInt.zero;
    } on FormatException {
      return false;
    }
  }

  Widget _band(Map<String, dynamic> totals, double cardWidth) => Wrap(
    spacing: 12,
    runSpacing: 8,
    children: [
      for (final (label, key) in [
        (L10n.customerOutstanding, 'customer_outstanding'),
        (L10n.settlementsDue, 'owner_due'),
        (L10n.moneyHeld, 'custody'),
      ])
        SizedBox(
          width: cardWidth,
          child: KpiCard(
            label: label,
            figure: displayField('MONEY', totals[key]),
          ),
        ),
    ],
  );

  Future<void> openParty(Map row) async {
    final callback = widget.onPartyStatement;
    final heldMoney = widget.onHeldMoney;
    final id = row['id'];
    if (id is! String) return;
    final values = row['values'] as Map;
    final name = row['name'] as String;
    final options = [
      if (callback != null && _nonZero(values['customer_outstanding']))
        (
          'CUSTOMER_STATEMENT',
          L10n.customerOutstanding,
          values['customer_outstanding'],
        ),
      if (callback != null && _nonZero(values['owner_due']))
        ('OWNER_STATEMENT', L10n.settlementsDue, values['owner_due']),
      if (heldMoney != null && _nonZero(values['custody']))
        ('HELD_MONEY', L10n.moneyHeld, values['custody']),
    ];
    final filters = _filters;
    if (options.isEmpty) return;
    if (options.length == 1 && options.single.$1 == 'HELD_MONEY') {
      heldMoney!(id, name, filters);
      return;
    }
    final kind = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(name),
        children: [
          for (final (kind, label, amount) in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, kind),
              child: BilingualInlineLine(
                label,
                value: Bilingual.data(displayField('MONEY', amount)),
              ),
            ),
        ],
      ),
    );
    if (!mounted || kind == null) return;
    if (kind == 'HELD_MONEY') {
      heldMoney!(id, name, filters);
    } else {
      callback!(kind, id, name, filters);
    }
  }

  Widget _partyTable() => FutureBuilder<Map<String, dynamic>>(
    future: claims,
    builder: (context, s) {
      if (s.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      if (s.hasError || !s.hasData) {
        return const BilingualText(
          L10n.reportUnavailableCheckDatesTripSelectionAndCurrentOffice,
        );
      }
      final rows = [
        for (final r in (s.data!['rows'] as List? ?? []))
          if (r is Map &&
              (_nonZero((r['values'] as Map?)?['customer_outstanding']) ||
                  _nonZero((r['values'] as Map?)?['owner_due']) ||
                  _nonZero((r['values'] as Map?)?['custody'])))
            r,
      ];
      if (rows.isEmpty) {
        return const EmptyState(message: L10n.noRecordsInThisPeriodScope);
      }
      // Register pattern (reports pass): sort by party or by any of the
      // three balances, compared as exact paisa.
      const moneyKeys = ['customer_outstanding', 'owner_due', 'custody'];
      BigInt paisaOf(Map r, String key) {
        try {
          return LedgerAmount.fromJson((r['values'] as Map?)?[key] ?? '0.00')
              .paisa;
        } on FormatException {
          return BigInt.zero;
        }
      }

      final sorted = List.of(rows);
      final sortColumn = _partySortColumn;
      if (sortColumn != null) {
        sorted.sort((a, b) {
          final order = sortColumn == 0
              ? (a['name'] ?? '').toString().compareTo(
                  (b['name'] ?? '').toString(),
                )
              : paisaOf(
                  a,
                  moneyKeys[sortColumn - 1],
                ).compareTo(paisaOf(b, moneyKeys[sortColumn - 1]));
          return _partySortAscending ? order : -order;
        });
      }
      void onSort(int column, bool ascending) => setState(() {
        _partySortColumn = column;
        _partySortAscending = ascending;
      });
      return SingleChildScrollView(
        child: KarvaanDataTable(
          sortColumnIndex: sortColumn,
          sortAscending: _partySortAscending,
          columns: [
            DataColumn(
              label: const BilingualText(L10n.parties),
              onSort: onSort,
            ),
            DataColumn(
              label: const BilingualText(L10n.customerOutstanding),
              numeric: true,
              onSort: onSort,
            ),
            DataColumn(
              label: const BilingualText(L10n.settlementsDue),
              numeric: true,
              onSort: onSort,
            ),
            DataColumn(
              label: const BilingualText(L10n.moneyHeld),
              numeric: true,
              onSort: onSort,
            ),
          ],
          rows: [
            for (final r in sorted)
              DataRow(
                cells: [
                  DataCell(
                    Text((r['name'] ?? '').toString()),
                    onTap:
                        widget.onPartyStatement == null &&
                            widget.onHeldMoney == null
                        ? widget.onViewTrips
                        : () => openParty(r),
                  ),
                  for (final key in [
                    'customer_outstanding',
                    'owner_due',
                    'custody',
                  ])
                    DataCell(
                      KarvaanFigure(
                        displayField('MONEY', (r['values'] as Map?)?[key]),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                ],
              ),
          ],
        ),
      );
    },
  );

  void _pushTask(Widget child) {
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => widget.guard(child)))
        .then((_) {
          if (mounted) reload();
        });
  }

  Bilingual _question(String metric) =>
      moneyQuestions.firstWhere((item) => item.$2 == metric).$1;

  Widget _people(String metric) => _MoneyPeople(
    title: _question(metric),
    metric: metric,
    firstPage: claims,
    load: (offset) => widget.reports.report('CLAIMS', _filters, offset: offset),
    open: (row) {
      final id = row['id'];
      if (id is! String) return;
      final name = row['name'].toString();
      if (metric == 'custody') {
        widget.onHeldMoney?.call(id, name, _filters);
        return;
      }
      final receipt = metric == 'customer_outstanding';
      _pushTask(
        TaskPage(
          title: Bilingual.data(name),
          children: [
            MoneyAnswerCard(
              question: _question(metric),
              amount: (row['values'] as Map)[metric],
            ),
            if (widget.onPayment != null)
              BigActionButton(
                label: receipt ? TaskCopy.takeMoney : TaskCopy.giveMoney,
                onPressed: () =>
                    widget.onPayment!(receipt, party: id, name: name),
                icon: receipt ? Icons.south_west : Icons.north_east,
              ),
            if (widget.onPartyStatement != null)
              BigActionButton(
                label: TaskCopy.partyTrips,
                outline: true,
                onPressed: () => widget.onPartyStatement!(
                  receipt ? 'CUSTOMER_STATEMENT' : 'OWNER_STATEMENT',
                  id,
                  name,
                  _filters,
                ),
              ),
          ],
        ),
      );
    },
  );

  Widget _tasks() {
    final initial = widget.initialMetric;
    if (initial != null) return _people(initial);
    return TaskPage(
      title: L10n.moneyNavigation,
      children: [
        FutureBuilder(
          future: monthly,
          builder: (_, snapshot) {
            if (snapshot.hasError) return TaskRetry(onRetry: reload);
            if (snapshot.connectionState != ConnectionState.done) {
              return const LinearProgressIndicator();
            }
            final totals = snapshot.data!['totals'] as Map;
            return Column(
              spacing: 8,
              children: [
                for (final (label, key) in moneyQuestions)
                  MoneyAnswerCard(
                    question: label,
                    amount: totals[key] ?? '0.00',
                    onTap: () => _pushTask(_people(key)),
                  ),
              ],
            );
          },
        ),
        if (widget.onPayment != null)
          LayoutBuilder(
            builder: (_, limits) {
              final take = BigActionButton(
                label: TaskCopy.takeMoney,
                icon: Icons.south_west,
                onPressed: () => widget.onPayment!(true),
              );
              final give = BigActionButton(
                label: TaskCopy.giveMoney,
                icon: Icons.north_east,
                outline: true,
                onPressed: () => widget.onPayment!(false),
              );
              return limits.maxWidth < 480
                  ? Column(spacing: 8, children: [take, give])
                  : Row(
                      spacing: 12,
                      children: [
                        Expanded(child: take),
                        Expanded(child: give),
                      ],
                    );
            },
          ),
        Wrap(
          spacing: 12,
          children: [
            TextButton(
              onPressed: widget.onViewTrips,
              child: const TaskLabel(TaskCopy.tripPayments, inline: true),
            ),
            if (widget.onTransactions != null)
              TextButton(
                onPressed: widget.onTransactions,
                child: const TaskLabel(
                  TaskCopy.recentTransactions,
                  inline: true,
                ),
              ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) =>
      TaskPresentation.of(context) ? _tasks() : _previousMoney(context);

  Widget _previousMoney(BuildContext context) => ShellHeader(
    // Title + refresh live in the shell's single header row (header
    // compaction); no stacked AppBar title block any more.
    title: L10n.moneyNavigation,
    actions: [
      ShellHeaderAction(
        child: IconButton(
          onPressed: reload,
          icon: const Icon(Icons.refresh),
          tooltip: L10n.searchRefreshAccessibility,
        ),
      ),
    ],
    child: Scaffold(
      body: LayoutBuilder(
        builder: (context, constraints) {
          // Desktop (plan §4): the page never scrolls — the party table owns
          // the remaining height and scrolls internally. Phone widths scroll
          // the page inside the fixed shell instead.
          final wide = constraints.maxWidth >= 760;
          final header = <Widget>[
            FutureBuilder<Map<String, dynamic>>(
              future: monthly,
              builder: (context, s) {
                if (s.connectionState != ConnectionState.done) {
                  return const LinearProgressIndicator();
                }
                if (s.hasError || !s.hasData) {
                  return const BilingualText(
                    L10n.reportUnavailableCheckDatesTripSelectionAndCurrentOffice,
                  );
                }
                final totals = Map<String, dynamic>.from(
                  s.data!['totals'] as Map,
                );
                final cardWidth = wide
                    ? (constraints.maxWidth - 32 - 24) / 3
                    : constraints.maxWidth - 32;
                return _band(totals, cardWidth);
              },
            ),
            const SizedBox(height: 8),
            const BilingualText(L10n.moneyWorkspacePurpose),
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: FilledButton(
                onPressed: widget.onViewTrips,
                child: const BilingualCaption(L10n.viewTrips),
              ),
            ),
            const SizedBox(height: 12),
            BilingualText(
              L10n.parties,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
          ];
          if (!wide) {
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              children: [
                ...header,
                SizedBox(height: 420, child: _partyTable()),
              ],
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...header,
                Expanded(child: _partyTable()),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _MoneyPeople extends StatefulWidget {
  const _MoneyPeople({
    required this.title,
    required this.metric,
    required this.firstPage,
    required this.load,
    required this.open,
  });
  final Bilingual title;
  final String metric;
  final Future<Map<String, dynamic>> firstPage;
  final Future<Map<String, dynamic>> Function(int offset) load;
  final ValueChanged<Map> open;

  @override
  State<_MoneyPeople> createState() => _MoneyPeopleState();
}

class _MoneyPeopleState extends State<_MoneyPeople> {
  int offset = 0;
  late Future<Map<String, dynamic>> data = widget.firstPage;

  @override
  void didUpdateWidget(_MoneyPeople oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.firstPage != widget.firstPage) {
      offset = 0;
      data = widget.firstPage;
    }
  }

  void page(int next) => setState(() {
    offset = next;
    data = widget.load(next);
  });

  @override
  Widget build(BuildContext context) => TaskPage(
    title: widget.title,
    children: [
      FutureBuilder(
        future: data,
        builder: (_, snapshot) {
          if (snapshot.hasError) return TaskRetry(onRetry: () => page(offset));
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final result = snapshot.data!;
          final rows = (result['rows'] as List).cast<Map>().where((row) {
            final amount = (row['values'] as Map)[widget.metric];
            return amount != null &&
                LedgerAmount.fromJson(amount).paisa != BigInt.zero;
          }).toList();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (rows.isEmpty)
                const TaskLabel(L10n.noRecordsInThisPeriodScope),
              for (final row in rows)
                MoneyAnswerCard(
                  question: Bilingual.data(row['name']),
                  amount: (row['values'] as Map)[widget.metric],
                  onTap: () => widget.open(row),
                ),
              Wrap(
                spacing: 8,
                children: [
                  if (offset > 0)
                    OutlinedButton(
                      onPressed: () => page(offset - 50),
                      child: const TaskLabel(L10n.previous, inline: true),
                    ),
                  if (result['has_more'] == true)
                    OutlinedButton(
                      onPressed: () => page(offset + 50),
                      child: const TaskLabel(L10n.next, inline: true),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    ],
  );
}
