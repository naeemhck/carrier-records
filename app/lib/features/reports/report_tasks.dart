import 'package:flutter/material.dart';

import '../../app/bilingual.dart';
import '../../app/task_design.dart';
import '../finance/financial_repository.dart';
import '../trips/trip_repository.dart';
import 'report_repository.dart';

Map<String, dynamic> taskMonth(DateTime month) => {
  'from': DateTime(month.year, month.month).toIso8601String().substring(0, 10),
  'to': DateTime(
    month.year,
    month.month + 1,
    0,
  ).toIso8601String().substring(0, 10),
};

const moneyQuestions = [
  (L10n.moneyHeld, 'custody'),
  (TaskCopy.whoPaysUs, 'customer_outstanding'),
  (TaskCopy.wePay, 'owner_due'),
];

class HomeTasks extends StatefulWidget {
  const HomeTasks({
    super.key,
    required this.name,
    required this.trips,
    required this.reports,
    required this.newTrip,
    required this.addExpense,
    required this.openTrips,
    required this.openTrip,
    required this.openMoney,
    this.balanceChanges,
  });
  final Listenable? balanceChanges;
  final String name;
  final TripRepository trips;
  final ReportCommands reports;
  final Future<void> Function() newTrip, addExpense;
  final ValueChanged<String?> openTrips;
  final ValueChanged<String> openTrip, openMoney;

  @override
  State<HomeTasks> createState() => _HomeTasksState();
}

class _HomeTasksState extends State<HomeTasks> {
  @override
  void initState() {
    super.initState();
    widget.balanceChanges?.addListener(_refreshMoney);
  }

  @override
  void dispose() {
    widget.balanceChanges?.removeListener(_refreshMoney);
    super.dispose();
  }

  void _refreshMoney() => setState(() => money = loadMoney());

  int selected = 0;
  late Future<List<TripPage>> lists = Future.wait([
    widget.trips.list(state: 'DRAFT'),
    widget.trips.list(state: 'DISPATCHED'),
    widget.trips.list(),
  ]);
  late Future<Map<String, dynamic>> money = loadMoney();

  Future<Map<String, dynamic>> loadMoney() =>
      widget.reports.report('MONTHLY_VEHICLE', taskMonth(DateTime.now()));

  void refreshTrips() => setState(() {
    lists = Future.wait([
      widget.trips.list(state: 'DRAFT'),
      widget.trips.list(state: 'DISPATCHED'),
      widget.trips.list(),
    ]);
    money = loadMoney();
  });

  Future<void> openTask(Future<void> Function() open) async {
    await open();
    if (mounted) refreshTrips();
  }

  @override
  Widget build(BuildContext context) => TaskPage(
    title: TaskCopy.home,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (index, label) in [
            (0, TaskCopy.today),
            (1, TaskCopy.moneyToday),
            (2, TaskCopy.recentTrips),
          ])
            OutlinedButton(
              onPressed: () => setState(() => selected = index),
              style: selected == index
                  ? OutlinedButton.styleFrom(backgroundColor: TaskColors.info)
                  : null,
              child: TaskLabel(label, inline: true),
            ),
        ],
      ),
      if (selected == 0) ...[
        TaskLabel(
          TaskCopy.greeting.withValues([widget.name]),
          size: 26,
          weight: FontWeight.w700,
        ),
        FutureBuilder(
          future: lists,
          builder: (_, snapshot) {
            if (snapshot.hasError) return TaskRetry(onRetry: refreshTrips);
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final (drafts, onRoad) = (
              snapshot.data![0].rows,
              snapshot.data![1].rows,
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                if (drafts.isNotEmpty)
                  ChoiceCard(
                    label: TaskCopy.draftsWaiting,
                    icon: Icons.flag_outlined,
                    urgent: true,
                    detail: Text(drafts.first['trip_number'].toString()),
                    onTap: () => widget.openTrips('DRAFT'),
                  ),
                if (onRoad.isNotEmpty)
                  ChoiceCard(
                    label: TaskCopy.arrivalsWaiting,
                    icon: Icons.local_shipping_outlined,
                    onTap: () => widget.openTrips('DISPATCHED'),
                  ),
                if (drafts.isEmpty && onRoad.isEmpty)
                  const TaskLabel(
                    L10n.noTripsInThisScope,
                    weight: FontWeight.w400,
                  ),
              ],
            );
          },
        ),
        BigActionButton(
          label: L10n.newTrip,
          icon: Icons.add,
          onPressed: () => openTask(widget.newTrip),
        ),
        BigActionButton(
          label: TaskCopy.addExpense,
          icon: Icons.receipt_long_outlined,
          outline: true,
          onPressed: () => openTask(widget.addExpense),
        ),
      ],
      if (selected == 1)
        FutureBuilder(
          future: money,
          builder: (_, snapshot) {
            if (snapshot.hasError) {
              return TaskRetry(
                onRetry: () => setState(() => money = loadMoney()),
              );
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final totals = snapshot.data!['totals'] as Map;
            return Column(
              spacing: 8,
              children: [
                for (final (question, metric) in moneyQuestions)
                  MoneyAnswerCard(
                    question: question,
                    amount: totals[metric],
                    onTap: () => widget.openMoney(metric),
                  ),
              ],
            );
          },
        ),
      if (selected == 2) ...[
        FutureBuilder(
          future: lists,
          builder: (_, snapshot) {
            if (snapshot.hasError) return TaskRetry(onRetry: refreshTrips);
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final recent = snapshot.data![2].rows;
            return Column(
              spacing: 8,
              children: [
                if (recent.isEmpty) const TaskLabel(L10n.noTripsInThisScope),
                for (final row in recent.take(5))
                  RouteCard.record(
                    row,
                    onTap: () => widget.openTrip(row['id'] as String),
                  ),
              ],
            );
          },
        ),
        BigActionButton(
          label: TaskCopy.seeAllTrips,
          outline: true,
          onPressed: () => widget.openTrips(null),
        ),
      ],
    ],
  );
}

enum ReportQuestion {
  earned(TaskCopy.earned, 'customer_fare', Icons.trending_up),
  spent(TaskCopy.spent, 'vehicle_cost', Icons.receipt_long_outlined),
  vehicle(TaskCopy.bestVehicle, 'customer_fare', Icons.local_shipping_outlined);

  const ReportQuestion(this.title, this.metric, this.icon);
  final Bilingual title;
  final String metric;
  final IconData icon;
}

class ReportsTasks extends StatelessWidget {
  const ReportsTasks({
    super.key,
    required this.reports,
    required this.guard,
    required this.configure,
    required this.advanced,
  });
  final ReportCommands reports;
  final Widget Function(Widget) guard;
  final ValueChanged<Map<String, dynamic>> configure;
  final VoidCallback advanced;

  @override
  Widget build(BuildContext context) => TaskPage(
    title: L10n.reports,
    children: [
      for (final question in ReportQuestion.values)
        ChoiceCard(
          label: question.title,
          icon: question.icon,
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => guard(
                _ReportAnswer(
                  question: question,
                  reports: reports,
                  configure: configure,
                ),
              ),
            ),
          ),
        ),
      BigActionButton(
        label: L10n.createReport,
        icon: Icons.post_add,
        onPressed: () => configure({}),
      ),
      BigActionButton(
        label: TaskCopy.moreReports,
        outline: true,
        onPressed: advanced,
      ),
    ],
  );
}

class _ReportAnswer extends StatefulWidget {
  const _ReportAnswer({
    required this.question,
    required this.reports,
    required this.configure,
  });
  final ReportQuestion question;
  final ReportCommands reports;
  final ValueChanged<Map<String, dynamic>> configure;

  @override
  State<_ReportAnswer> createState() => _ReportAnswerState();
}

class _ReportAnswerState extends State<_ReportAnswer> {
  DateTime month = DateTime.now();
  late Future<({Map totals, List<Map> rows})> answer = load(month);

  Future<({Map totals, List<Map> rows})> load(DateTime selected) async {
    final filters = taskMonth(selected);
    final first = await widget.reports.report('MONTHLY_VEHICLE', filters);
    final rows = (first['rows'] as List).cast<Map>().toList();
    if (widget.question == ReportQuestion.vehicle) {
      var page = first;
      while (page['has_more'] == true && (page['rows'] as List).isNotEmpty) {
        page = await widget.reports.report(
          'MONTHLY_VEHICLE',
          filters,
          offset: rows.length,
        );
        rows.addAll((page['rows'] as List).cast<Map>());
      }
      BigInt fare(Map row) => LedgerAmount.fromJson(
        (row['values'] as Map)['customer_fare'] ?? '0.00',
      ).paisa;
      rows.sort((a, b) => fare(b).compareTo(fare(a)));
    }
    return (totals: first['totals'] as Map, rows: rows);
  }

  void move(int months) => setState(() {
    month = DateTime(month.year, month.month + months);
    answer = load(month);
  });

  @override
  Widget build(BuildContext context) => TaskPage(
    title: L10n.reports,
    children: [
      TaskLabel(widget.question.title, size: 20, weight: FontWeight.w700),
      TaskCard(
        child: Row(
          children: [
            IconButton(
              tooltip: L10n.previous.en,
              onPressed: () => move(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(
                MaterialLocalizations.of(context).formatMonthYear(month),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              tooltip: L10n.next.en,
              onPressed: () => move(1),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
      ),
      FutureBuilder(
        future: answer,
        builder: (_, snapshot) {
          if (snapshot.hasError) return TaskRetry(onRetry: () => move(0));
          if (snapshot.connectionState != ConnectionState.done) {
            return const LinearProgressIndicator();
          }
          final result = snapshot.data!;
          final vehicle = widget.question == ReportQuestion.vehicle;
          if (vehicle && result.rows.isEmpty) {
            return const TaskLabel(L10n.noRecordsInThisPeriodScope);
          }
          final first = result.rows.firstOrNull;
          final metric = widget.question.metric;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              MoneyAnswerCard(
                question: vehicle
                    ? Bilingual.data(first!['name'])
                    : widget.question == ReportQuestion.earned
                    ? TaskCopy.customerFares
                    : widget.question.title,
                amount: vehicle
                    ? (first!['values'] as Map)[metric]
                    : result.totals[metric] ?? '0.00',
              ),
              if (result.rows.isEmpty)
                const TaskLabel(L10n.noRecordsInThisPeriodScope),
              for (final row in result.rows.skip(vehicle ? 1 : 0).take(5))
                TaskCard(
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(row['name'].toString()),
                      TaskAmount((row['values'] as Map)[metric], size: 18),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
      BigActionButton(
        label: TaskCopy.downloadReport,
        icon: Icons.picture_as_pdf_outlined,
        onPressed: () => widget.configure({
          'report_kind': 'MONTHLY_VEHICLE',
          'recipient_kind': 'INTERNAL',
          'filters': taskMonth(month),
        }),
      ),
    ],
  );
}
