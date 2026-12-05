import '../features/finance/payment_workspace.dart';
import '../features/finance/held_money_workspace.dart';
import '../features/finance/payment_model.dart';
import 'karvaan_typography.dart';

import 'package:flutter/material.dart';

import '../features/auth/staff_session.dart';
import '../features/backup/backup_workspace.dart';
import '../features/expenses/expense_repository.dart';
import '../features/expenses/expense_workspace.dart';
import '../features/finance/correction_repository.dart';
import '../features/finance/correction_workspace.dart';
import '../features/finance/financial_repository.dart';
import '../features/finance/money_workspace.dart';
import '../features/imports/import_workspace.dart';
import '../features/masters/master_repository.dart';
import '../features/masters/master_workspace.dart';
import '../features/reports/document_repository.dart';
import '../features/reports/document_workspace.dart';
import '../features/reports/output_file_actions.dart';
import '../features/reports/output_export_service.dart';
import '../features/reports/output_repository.dart';
import '../features/reports/output_workspace.dart';
import '../features/reports/report_repository.dart';
import '../features/reports/report_workspace.dart';
import '../features/reports/report_tasks.dart';
import '../features/trips/trip_draft.dart';
import '../features/trips/trip_repository.dart';
import '../features/trips/trip_workspace.dart';
import 'bilingual.dart';
import 'karvaan_design.dart';
import 'shell_header.dart';
import 'task_design.dart';

/// Account/root navigation must not circumvent any pending child PopScope.
class WorkspaceRouteObserver extends NavigatorObserver {
  final _routes = <Route<dynamic>>[];
  bool get canReturnHome => !_routes.any(
    (route) => route.popDisposition == RoutePopDisposition.doNotPop,
  );

  /// Reports the workspace navigator's current route so the shell
  /// header can show the spec registered for it (header compaction).
  void Function(Route<dynamic>? current)? onCurrentRouteChanged;
  void _reportCurrent() =>
      onCurrentRouteChanged?.call(_routes.isEmpty ? null : _routes.last);
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.add(route);
    _reportCurrent();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _reportCurrent();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _reportCurrent();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    }
    _reportCurrent();
  }
}

/// Rail groups follow the plan (§4): Operations / Records / Manage.
/// Outputs is a tool, not a destination — it lives in the top bar of the
/// Dashboard and Reports screens.
enum WorkspaceDestination {
  dashboard(Icons.dashboard_outlined, L10n.dashboard, L10n.operationsGroup),
  trips(Icons.local_shipping_outlined, L10n.trips, L10n.operationsGroup),
  money(
    Icons.account_balance_wallet_outlined,
    L10n.moneyNavigation,
    L10n.operationsGroup,
  ),
  expenses(
    Icons.receipt_long_outlined,
    L10n.expensesAndReimbursements,
    L10n.recordsGroup,
  ),
  documents(
    Icons.description_outlined,
    L10n.issuedDocuments,
    L10n.recordsGroup,
  ),
  reports(Icons.assessment_outlined, L10n.reports, L10n.recordsGroup),
  masters(
    Icons.settings_outlined,
    L10n.companyAndMasterRecords,
    L10n.manageGroup,
  ),
  imports(Icons.upload_file_outlined, L10n.excelImports, L10n.manageGroup),
  backups(Icons.backup_outlined, L10n.administratorBackups, L10n.manageGroup);

  const WorkspaceDestination(this.icon, this.label, this.group);
  final IconData icon;
  final Bilingual label, group;

  /// One-line form for the rail, where the English and its Urdu companion
  /// share a single row. The full [label] stays the tooltip and the
  /// accessible name, and each screen keeps its own full title.
  Bilingual get railLabel => switch (this) {
    expenses => L10n.expenses,
    documents => const Bilingual('nav.documents', 'Documents', 'دستاویزات'),
    masters => L10n.company,
    imports => const Bilingual('nav.imports', 'Imports', 'درآمد'),
    backups => const Bilingual('nav.backups', 'Backups', 'بیک اپ'),
    _ => label,
  };
  bool allowed(bool admin) => admin || (this != masters && this != backups);
}

/// Outside the route navigator: child editors, dialogs and back behavior retain
/// their existing routes while desktop navigation stays available.
class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({
    super.key,
    required this.session,
    required this.navigatorKey,
    required this.child,
    this.canReturnHome,
    this.headerRegistry,
    this.startOnDashboard = false,
    this.redesigned = false,
  });
  final StaffSession? session;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final bool Function()? canReturnHome;

  /// Shared with the route observer so the header tracks the current
  /// workspace route. When omitted the shell owns a private registry
  /// (unit hosts); the most recent registration then wins.
  final ShellHeaderRegistry? headerRegistry;
  final bool startOnDashboard;
  final bool redesigned;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell> {
  final _balanceChanges = ValueNotifier(0);

  @override
  void dispose() {
    _balanceChanges.dispose();
    super.dispose();
  }

  String? _openedDashboardFor;

  bool collapsed = false;
  WorkspaceDestination? selected;
  late final ShellHeaderRegistry _headers =
      widget.headerRegistry ?? ShellHeaderRegistry();
  String scope(Map<String, dynamic>? p) {
    final offices =
        (p?['offices'] as List? ?? []).map((o) => o['id'].toString()).toList()
          ..sort();
    return '${p?['id']}:${p?['role']}:$offices';
  }

  void showLanguages() {
    widget.navigatorKey.currentState!.push<void>(
      MaterialPageRoute(builder: (_) => const LanguageTasks()),
    );
  }

  Future<void> open(
    WorkspaceDestination destination, {
    String? initialTripId,
    String? initialStatus,
    String? initialMoney,
  }) async {
    final session = widget.session!, p = session.profile!;
    if (!destination.allowed(p['role'] == 'ADMIN')) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.clearSnackBars();
    messenger?.removeCurrentSnackBar();
    final granted = scope(p);
    Widget guard(Widget child) => ListenableBuilder(
      listenable: session,
      builder: (_, _) =>
          scope(session.profile) == granted &&
              session.profile?['must_change_password'] == false
          ? child
          : const Scaffold(
              body: Center(
                child: BilingualText(L10n.currentOfficeAccessRequired),
              ),
            ),
    );
    final client = session.client;
    final reports = ReportRepository(client);
    final finance = FinancialRepository(
      client,
      onPosted: () {
        if (mounted) _balanceChanges.value++;
      },
    );
    final expenses = ExpenseRepository(client, finance: finance);
    final offices = (p['offices'] as List)
        .map((o) => Map<String, dynamic>.from(o as Map))
        .toList();
    final masters = SupabaseMasterRepository(client),
        trips = SupabaseTripRepository(client);
    final documents = DocumentRepository(client);
    final exporter = OutputExportService(ExportRepository(client), documents);
    late final void Function(String, String, String, String) createReceipt;
    Widget outputPage({
      Map<String, dynamic>? initialCommand,
      String? supersedesId,
      bool previewOnOpen = false,
      bool documentFirst = false,
    }) => OutputWorkspace(
      commands: OutputRepository(client),
      masters: masters,
      trips: trips,
      offices: offices,
      administrator: p['role'] == 'ADMIN',
      guard: guard,
      documents: documents,
      exporter: exporter,
      initialCommand: initialCommand,
      supersedesId: supersedesId,
      previewOnOpen: previewOnOpen,
      documentFirst: documentFirst,
      onCompanySetup: () => open(WorkspaceDestination.masters),
      openPartyPayment: (number, party, name, role) async {
        final navigator = widget.navigatorKey.currentState!;
        final page = await trips.list(search: number);
        final match = page.rows
            .where((r) => r['trip_number'] == number)
            .firstOrNull;
        if (!navigator.mounted) return;
        if (match == null) {
          ScaffoldMessenger.of(navigator.context).showSnackBar(
            const SnackBar(content: BilingualText(L10n.noTripsInThisScope)),
          );
          return;
        }
        await navigator.push<void>(
          MaterialPageRoute(
            builder: (_) => guard(
              PaymentWorkspace(
                finance: finance,
                trips: trips,
                masters: masters,
                offices: offices,
                initialTrip: match['id'] as String,
                initialPayer: role == 'OWNER' ? null : party,
                initialPayerName: role == 'OWNER' ? null : name,
                initialPayee: role == 'OWNER' ? party : null,
                initialPayeeName: role == 'OWNER' ? name : null,
                initialAction: switch (role) {
                  'OWNER' => PaymentAction.owner,
                  'BROKER' => PaymentAction.transfer,
                  _ => PaymentAction.receipt,
                },
                onReceipt: createReceipt,
              ),
            ),
          ),
        );
      },
    );
    Future<void> configure({
      Map<String, dynamic>? command,
      String? supersedesId,
      bool previewOnOpen = false,
      bool documentFirst = false,
    }) async {
      await widget.navigatorKey.currentState!.push<void>(
        MaterialPageRoute(
          builder: (_) => guard(
            outputPage(
              initialCommand: command,
              supersedesId: supersedesId,
              previewOnOpen: previewOnOpen,
              documentFirst: documentFirst,
            ),
          ),
        ),
      );
    }

    createReceipt = (event, payer, name, date) => configure(
      previewOnOpen: true,
      command: {
        'report_kind': 'PAYMENT_RECEIPT',
        'recipient_kind': 'CUSTOMER',
        'recipient_id': payer,
        'recipient_name': name,
        'event_id': event,
        'event_name': date,
        'filters': {'from': date, 'to': date},
      },
    );
    Future<void> recordTripExpense(Map<String, dynamic>? trip) =>
        widget.navigatorKey.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => guard(
              ExpenseEntry(
                expenses: expenses,
                finance: finance,
                trips: trips,
                masters: masters,
                offices: offices,
                guard: guard,
                initialTrip: trip,
              ),
            ),
          ),
        );
    Widget expensesPage() => ExpenseWorkspace(
      expenses: expenses,
      finance: finance,
      corrections: CorrectionRepository(client),
      reports: reports,
      administrator: p['role'] == 'ADMIN',
      trips: trips,
      masters: masters,
      offices: offices,
      guard: guard,
    );
    Widget tripsPage({bool moneyMode = false}) => TripWorkspace(
      balanceChanges: _balanceChanges,
      repository: trips,
      masters: masters,
      offices: offices,
      guard: guard,
      corrections: CorrectionRepository(client),
      finance: finance,
      moneyMode: moneyMode,
      initialTripId: initialTripId,
      initialStatus: initialStatus,
      onTripExpense: recordTripExpense,
      onInvoice: (id, number, customer, name) => configure(
        previewOnOpen: true,
        command: {
          'report_kind': 'CUSTOMER_INVOICE',
          'recipient_kind': 'CUSTOMER',
          'recipient_id': customer,
          'recipient_name': name,
          'trip_name': number,
          'filters': {'trip_id': id},
        },
      ),
      onReceipt: createReceipt,
      onExpenses: () => widget.navigatorKey.currentState!.push<void>(
        MaterialPageRoute(builder: (_) => guard(expensesPage())),
      ),
    );
    Future<void> addTrip() async {
      final navigator = widget.navigatorKey.currentState!;
      final saved = await navigator.push<Map<String, dynamic>>(
        MaterialPageRoute(
          builder: (_) => guard(
            TripEditor(
              repository: trips,
              masters: masters,
              offices: offices,
              draft: TripDraft(),
            ),
          ),
        ),
      );
      if (mounted && saved != null && scope(session.profile) == granted) {
        await open(
          WorkspaceDestination.trips,
          initialTripId: saved['id'] as String,
        );
      }
    }

    final advancedReports = ReportWorkspace(
      reports: reports,
      trips: trips,
      masters: masters,
      offices: offices,
      dashboard: destination == WorkspaceDestination.dashboard,
      onViewTrips: (id) => open(WorkspaceDestination.trips, initialTripId: id),
      guard: guard,
      buildOutput: (command) => outputPage(initialCommand: command),
      onTripRegister: (state) =>
          open(WorkspaceDestination.trips, initialStatus: state),
      showOfficeWorklist: true,
    );
    final page = switch (destination) {
      WorkspaceDestination.trips => tripsPage(),
      // Money is balances-first (plan §5.5): party balances up front, the
      // money-mode trip list one tap away inside it.
      WorkspaceDestination.money => MoneyWorkspace(
        balanceChanges: _balanceChanges,
        reports: reports,
        initialMetric: initialMoney,
        guard: guard,
        onPayment: (receive, {party, name}) {
          widget.navigatorKey.currentState!.push<void>(
            MaterialPageRoute(
              builder: (_) => guard(
                PaymentWorkspace(
                  finance: finance,
                  trips: trips,
                  masters: masters,
                  offices: offices,
                  guard: guard,
                  initialTrip: null,
                  initialAction: receive
                      ? PaymentAction.receipt
                      : PaymentAction.owner,
                  initialPayer: receive ? party : null,
                  initialPayerName: receive ? name : null,
                  initialPayee: receive ? null : party,
                  initialPayeeName: receive ? null : name,
                  onReceipt: createReceipt,
                ),
              ),
            ),
          );
        },
        onTransactions: () => widget.navigatorKey.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => guard(
              CorrectionWorkspace(
                commands: CorrectionRepository(client),
                trips: trips,
                guard: guard,
                title: TaskCopy.recentTransactions,
              ),
            ),
          ),
        ),
        onHeldMoney: (party, name, filters) {
          widget.navigatorKey.currentState!.push<void>(
            MaterialPageRoute(
              builder: (_) => guard(
                HeldMoneyWorkspace(
                  holderName: name,
                  load: (offset) =>
                      reports.heldMoney(party, filters, offset: offset),
                  openTrip: (id) =>
                      open(WorkspaceDestination.trips, initialTripId: id),
                ),
              ),
            ),
          );
        },
        onPartyStatement: (kind, party, name, filters) {
          widget.navigatorKey.currentState!.push<void>(
            MaterialPageRoute(
              builder: (_) => guard(
                outputPage(
                  previewOnOpen: true,
                  initialCommand: {
                    'report_kind': kind,
                    'recipient_kind': switch (kind) {
                      'OWNER_STATEMENT' => 'OWNER',
                      _ => 'CUSTOMER',
                    },
                    'recipient_id': party,
                    'recipient_name': name,
                    'filters': filters,
                  },
                ),
              ),
            ),
          );
        },
        onViewTrips: () => widget.navigatorKey.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => guard(tripsPage(moneyMode: true))),
        ),
      ),
      WorkspaceDestination.expenses => expensesPage(),
      WorkspaceDestination.dashboard when widget.redesigned => HomeTasks(
        balanceChanges: _balanceChanges,
        name: p['display_name']?.toString() ?? '',
        reports: reports,
        trips: trips,
        newTrip: addTrip,
        addExpense: () => recordTripExpense(null),
        openTrips: (state) =>
            open(WorkspaceDestination.trips, initialStatus: state),
        openTrip: (id) => open(WorkspaceDestination.trips, initialTripId: id),
        openMoney: (metric) =>
            open(WorkspaceDestination.money, initialMoney: metric),
      ),
      WorkspaceDestination.reports when widget.redesigned => ReportsTasks(
        reports: reports,
        guard: guard,
        configure: (command) => configure(
          command: command.isEmpty ? null : command,
          previewOnOpen: command.isNotEmpty,
        ),
        advanced: () => widget.navigatorKey.currentState!.push<void>(
          MaterialPageRoute(builder: (_) => guard(advancedReports)),
        ),
      ),
      WorkspaceDestination.dashboard ||
      WorkspaceDestination.reports => advancedReports,
      WorkspaceDestination.documents => DocumentWorkspace(
        commands: documents,
        guard: guard,
        onConfigure: () => configure(documentFirst: true),
        onSupersede: (command, id) =>
            configure(command: command, supersedesId: id),
        fileActions: (doc) => OutputFileActions(
          service: exporter,
          load: () => exporter.issued(doc['id'] as String),
        ),
      ),
      WorkspaceDestination.masters => MasterWorkspace(
        repository: masters,
        onLanguage: showLanguages,
        guard: guard,
      ),
      WorkspaceDestination.imports => ImportWorkspace(
        client: client,
        offices: offices,
        guard: guard,
      ),
      WorkspaceDestination.backups => BackupWorkspace(
        commands: BackupRepository(client),
      ),
    };
    final previous = selected;
    setState(() => selected = destination);
    // Preserve unsaved forms and their in-flight PopScopes in the route stack.
    await widget.navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: 'workspace:${destination.name}'),
        builder: (_) => guard(page),
      ),
    );
    if (mounted) {
      setState(
        () => selected = widget.navigatorKey.currentState?.canPop() == true
            ? previous
            : null,
      );
      await session.refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    if (session == null) return widget.child;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final p = session.profile;
        if (p == null || p['must_change_password'] != false) {
          _openedDashboardFor = null;
          return widget.child;
        }
        final activeUser = p['id']?.toString();
        if (widget.startOnDashboard &&
            activeUser != null &&
            _openedDashboardFor != activeUser) {
          _openedDashboardFor = activeUser;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted &&
                session.profile?['id']?.toString() == activeUser &&
                session.profile?['must_change_password'] == false) {
              open(WorkspaceDestination.dashboard);
            }
          });
        }
        final admin = p['role'] == 'ADMIN';
        final tasks = widget.redesigned;
        final destinations = WorkspaceDestination.values
            .where((d) => d.allowed(admin))
            .toList();
        Widget navigation(
          bool compact, {
          VoidCallback? dismiss,
          VoidCallback? expandDrawer,
        }) {
          final mode = LanguageModeStore.instance.mode.value;
          Widget item(WorkspaceDestination destination) {
            final active = selected == destination;
            final label = tasks && destination == WorkspaceDestination.dashboard
                ? TaskCopy.home
                : destination.railLabel;
            void go() {
              dismiss?.call();
              open(destination);
            }

            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
              child: Material(
                color: active
                    ? (tasks
                          ? TaskColors.primary
                          : KarvaanDesign.navigationSelected)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: compact
                    ? IconButton(
                        key: ValueKey('nav:${destination.name}'),
                        tooltip: destination.label.inMode(mode),
                        icon: Icon(destination.icon, size: 20),
                        color: active
                            ? Colors.white
                            : KarvaanDesign.navigationMuted,
                        isSelected: active,
                        onPressed: go,
                      )
                    : InkWell(
                        key: ValueKey('nav:${destination.name}'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: go,
                        child: Semantics(
                          button: true,
                          selected: active,
                          label:
                              '${destination.label.en}. ${destination.label.ur}',
                          excludeSemantics: true,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                // Holds a single-language row at the 40px
                                // target; the Urdu companion's taller line
                                // sets the height of a bilingual row.
                                const SizedBox(height: 20),
                                Icon(
                                  destination.icon,
                                  size: 18,
                                  color: active
                                      ? Colors.white
                                      : KarvaanDesign.navigationMuted,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: tasks
                                      ? TaskLabel(
                                          label,
                                          color: Colors.white,
                                          inline: true,
                                        )
                                      : _RailPair(
                                          label,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            height: 18 / 13.5,
                                            fontWeight: active
                                                ? FontWeight.w600
                                                : FontWeight.w500,
                                            color: active
                                                ? Colors.white
                                                : KarvaanDesign.navigationText,
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
            );
          }

          return Container(
            width: compact ? 64 : 232,
            decoration: BoxDecoration(
              color: tasks ? TaskColors.ink : KarvaanDesign.navigationInk,
              border: const Border(
                right: BorderSide(color: KarvaanDesign.navigationRule),
              ),
            ),
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(compact ? 0 : 16, 14, 16, 10),
                  child: Row(
                    mainAxisAlignment: compact
                        ? MainAxisAlignment.center
                        : MainAxisAlignment.start,
                    children: [
                      if (compact) const SizedBox(width: 16),
                      if (tasks)
                        const Padding(
                          padding: EdgeInsets.all(6),
                          child: Icon(
                            Icons.route,
                            size: 24,
                            color: TaskColors.accent,
                          ),
                        )
                      else
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            color: KarvaanDesign.navigationSelected,
                            borderRadius: BorderRadius.all(Radius.circular(7)),
                          ),
                          child: Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(
                              Icons.route,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      if (!compact) ...[
                        const SizedBox(width: 10),
                        const Expanded(
                          child: BilingualText(
                            L10n.brand,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                      if (dismiss != null)
                        CloseButton(color: Colors.white, onPressed: dismiss),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.only(bottom: 8),
                    children: [
                      for (var i = 0; i < destinations.length; i++) ...[
                        if (!tasks &&
                            !compact &&
                            (i == 0 ||
                                destinations[i].group !=
                                    destinations[i - 1].group))
                          Padding(
                            padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                            // Section headers are uppercase and non-interactive
                            // so they are never mistaken for navigation items.
                            child: _RailPair(
                              Bilingual(
                                destinations[i].group.key,
                                destinations[i].group.en.toUpperCase(),
                                destinations[i].group.ur,
                              ),
                              style: const TextStyle(
                                fontSize: KarvaanTypography.micro,
                                height: 16 / KarvaanTypography.micro,
                                letterSpacing: 0.8,
                                fontWeight: FontWeight.w600,
                                color: KarvaanDesign.navigationMuted,
                              ),
                            ),
                          ),
                        if (compact &&
                            i > 0 &&
                            destinations[i].group != destinations[i - 1].group)
                          const Divider(
                            height: 13,
                            indent: 16,
                            endIndent: 16,
                            color: KarvaanDesign.navigationRule,
                          ),
                        item(destinations[i]),
                      ],
                    ],
                  ),
                ),
                if (!tasks && dismiss == null)
                  const Divider(height: 1, color: KarvaanDesign.navigationRule),
                if (!tasks && dismiss == null)
                  Align(
                    alignment: compact
                        ? Alignment.center
                        : Alignment.centerRight,
                    child: IconButton(
                      onPressed:
                          expandDrawer ??
                          () => setState(() => collapsed = !collapsed),
                      tooltip:
                          (compact
                                  ? L10n.expandNavigation
                                  : L10n.collapseNavigation)
                              .inMode(mode),
                      iconSize: 18,
                      color: KarvaanDesign.navigationMuted,
                      icon: Icon(
                        compact
                            ? Icons.keyboard_double_arrow_right
                            : Icons.keyboard_double_arrow_left,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        final account = PopupMenuButton<String>(
          popUpAnimationStyle: AnimationStyle.noAnimation,
          tooltip: L10n.accountNavigation.inMode(
            LanguageModeStore.instance.mode.value,
          ),
          icon: tasks ? null : const Icon(Icons.account_circle_outlined),
          child: tasks
              ? const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: TaskLabel(TaskCopy.account, size: 14),
                )
              : null,
          onSelected: (value) async {
            if (widget.canReturnHome?.call() == false) return;
            if (value == 'account') {
              widget.navigatorKey.currentState!.popUntil((r) => r.isFirst);
              setState(() => selected = null);
            } else {
              await session.signOut();
              widget.navigatorKey.currentState?.popUntil((r) => r.isFirst);
            }
          },
          itemBuilder: (_) => [
            PopupMenuItem(
              value: 'account',
              child: BilingualText(L10n.accountNavigation),
            ),
            PopupMenuItem(value: 'logout', child: BilingualText(L10n.signOut)),
          ],
        );
        final shell = ShellHeaderScope(
          registry: _headers,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final narrow = width < (tasks ? 1024 : 760);
              // Tablet band (GUI handoff group 8): between 760 and 1024
              // the rail is always the compact icon rail — the full 208px
              // rail left too little room for content at 768–1023px. The
              // manual collapse toggle still applies at desktop widths.
              final compactRail = collapsed || (!narrow && width < 1024);
              return Scaffold(
                drawer: width < 1024
                    ? Drawer(
                        width: 288,
                        backgroundColor: KarvaanDesign.navigationInk,
                        child: SafeArea(
                          child: Builder(
                            builder: (drawerContext) => navigation(
                              false,
                              dismiss: () =>
                                  Scaffold.of(drawerContext).closeDrawer(),
                            ),
                          ),
                        ),
                      )
                    : null,
                body: SafeArea(
                  child: Row(
                    children: [
                      if (!narrow)
                        Builder(
                          builder: (railContext) => navigation(
                            compactRail,
                            expandDrawer: width < 1024
                                ? Scaffold.of(railContext).openDrawer
                                : null,
                          ),
                        ),
                      Expanded(
                        child: Column(
                          children: [
                            // ONE header row (header compaction pass): the
                            // current screen's one-line title + its primary
                            // actions live here, beside the language menu
                            // and account control. The signed-in name is a
                            // compact chip, never a full-width bar of its
                            // own; screens register their spec through
                            // ShellHeader instead of stacking an AppBar.
                            ListenableBuilder(
                              listenable: _headers,
                              builder: (context, _) {
                                final spec = _headers.current;
                                final canPop =
                                    widget.navigatorKey.currentState
                                        ?.canPop() ??
                                    false;
                                return DecoratedBox(
                                  decoration: const BoxDecoration(
                                    color: KarvaanDesign.surface,
                                    border: Border(
                                      bottom: BorderSide(
                                        color: KarvaanDesign.borderColor,
                                      ),
                                    ),
                                  ),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 52,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 4,
                                      ),
                                      child: Row(
                                        children: [
                                          if (narrow && tasks)
                                            Builder(
                                              builder: (context) => TextButton(
                                                onPressed: Scaffold.of(context)
                                                    .openDrawer,
                                                child: const TaskLabel(
                                                  TaskCopy.navigation,
                                                  size: 14,
                                                ),
                                              ),
                                            )
                                          else if (narrow)
                                            Builder(
                                              builder: (context) => IconButton(
                                                tooltip: L10n.expandNavigation
                                                    .inMode(
                                                      LanguageModeStore
                                                          .instance
                                                          .mode
                                                          .value,
                                                    ),
                                                icon: const Icon(Icons.menu),
                                                onPressed: Scaffold.of(context)
                                                    .openDrawer,
                                              ),
                                            ),
                                          if (tasks && spec != null && canPop)
                                            TextButton(
                                              onPressed: () => widget
                                                  .navigatorKey
                                                  .currentState
                                                  ?.maybePop(),
                                              child: const TaskLabel(
                                                TaskCopy.back,
                                                size: 14,
                                              ),
                                            )
                                          else if (spec != null && canPop)
                                            IconButton(
                                              tooltip: MaterialLocalizations.of(
                                                context,
                                              ).backButtonTooltip,
                                              icon: const Icon(
                                                Icons.arrow_back,
                                              ),
                                              onPressed: () => widget
                                                  .navigatorKey
                                                  .currentState
                                                  ?.maybePop(),
                                            ),
                                          Expanded(
                                            child: spec == null
                                                ? const SizedBox.shrink()
                                                : Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                        ),
                                                    child: tasks
                                                        ? TaskLabel(
                                                            spec.title,
                                                            size: narrow
                                                                ? 18
                                                                : 26,
                                                            weight:
                                                                FontWeight.w700,
                                                            color:
                                                                TaskColors.ink,
                                                            inline: !narrow,
                                                          )
                                                        : BilingualHeaderTitle(
                                                            spec.title,
                                                            key: const ValueKey(
                                                              'shell-header-title',
                                                            ),
                                                          ),
                                                  ),
                                          ),
                                          if (spec != null)
                                            for (final action in spec.actions)
                                              if (action.form(narrow) != null)
                                                action.form(narrow)!,
                                          if (!narrow && !tasks)
                                            Padding(
                                              key: const ValueKey(
                                                'shell-user-chip',
                                              ),
                                              padding: const EdgeInsets.only(
                                                left: 8,
                                              ),
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: KarvaanDesign.muted,
                                                  borderRadius:
                                                      BorderRadius.circular(
                                                        999,
                                                      ),
                                                ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 6,
                                                      ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      const Icon(
                                                        Icons.person_outline,
                                                        size: 16,
                                                      ),
                                                      const SizedBox(width: 6),
                                                      ConstrainedBox(
                                                        constraints:
                                                            const BoxConstraints(
                                                              maxWidth: 160,
                                                            ),
                                                        child: Text(
                                                          p['display_name']
                                                              .toString(),
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          maxLines: 1,
                                                          textDirection:
                                                              TextDirection.ltr,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ),
                                          if (tasks)
                                            TextButton(
                                              onPressed: showLanguages,
                                              child: TaskLabel(
                                                TaskCopy.language,
                                                size: 14,
                                                inline: !narrow,
                                              ),
                                            )
                                          else
                                            const LanguageModeMenuButton(),
                                          account,
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            Expanded(child: widget.child),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
        return tasks
            ? TaskPresentation(
                child: Theme(data: TaskColors.theme(), child: shell),
              )
            : shell;
      },
    );
  }
}

/// A rail row's label: English on the left, its Urdu companion on the right
/// of the same line. Single-language modes show just that language. The
/// rail's width is fixed, so the pair is sized to always share one line; a
/// long English label ellipsizes rather than pushing the Urdu to a new row.
class _RailPair extends StatelessWidget {
  const _RailPair(this.text, {required this.style});
  final Bilingual text;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => LanguageModeBuilder(
    builder: (context, mode) {
      final english = Text(
        text.en,
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textDirection: TextDirection.ltr,
      );
      if (text.ur.isEmpty || mode == KarvaanLanguageMode.english) {
        return english;
      }
      // Sized from the row's body step, not from an uppercase micro header.
      final base = style.copyWith(
        fontSize: 13.5,
        letterSpacing: 0,
        height: null,
      );
      if (mode == KarvaanLanguageMode.urdu) {
        return Text(
          text.ur,
          style: karvaanUrduStyle(context, base),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textDirection: TextDirection.rtl,
          textAlign: TextAlign.left,
        );
      }
      // Side by side while both fit; at a large text scale the Urdu drops
      // beneath the English instead of squeezing it into an ellipsis.
      return Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          english,
          Text(
            text.ur,
            style: karvaanUrduStyle(context, base, companion: true),
            maxLines: 1,
            textDirection: TextDirection.rtl,
          ),
        ],
      );
    },
  );
}
