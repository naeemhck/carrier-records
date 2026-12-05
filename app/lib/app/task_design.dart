import 'package:flutter/material.dart';

import 'bilingual.dart';
import 'karvaan_design.dart';
import 'karvaan_typography.dart';
import 'shell_header.dart';
export 'task_presentation.dart';

abstract final class TaskColors {
  static const ink = Color(0xFF10233F);
  static const primary = Color(0xFF1663C7);
  static const pressed = Color(0xFF0F4C9C);
  static const page = Color(0xFFEEF2F6);
  static const card = Colors.white;
  static const line = Color(0xFFD7DEE7);
  static const text = Color(0xFF1A2433);
  static const soft = Color(0xFF5A6B80);
  static const accent = Color(0xFFE07B24);
  static const good = Color(0xFF1E7D46);
  static const warn = Color(0xFFB25E09);
  static const bad = Color(0xFFB3261E);
  static const info = Color(0xFFDCE9FA);
  static const radius = BorderRadius.all(Radius.circular(14));
  static const shape = RoundedRectangleBorder(borderRadius: radius);

  static ThemeData theme() {
    final base = KarvaanDesign.theme();
    final type = base.textTheme;
    TextStyle style(double size, [FontWeight weight = FontWeight.w400]) =>
        TextStyle(
          fontSize: size,
          height: 1.35,
          fontWeight: weight,
          fontFamily: KarvaanTypography.latinFamily,
          fontFamilyFallback: KarvaanTypography.latinFallback,
          fontFeatures: const [FontFeature.tabularFigures()],
        );
    return base.copyWith(
      scaffoldBackgroundColor: page,
      dividerColor: line,
      colorScheme: base.colorScheme.copyWith(
        primary: primary,
        primaryContainer: info,
        onPrimaryContainer: pressed,
        onSurface: text,
        onSurfaceVariant: soft,
        outlineVariant: line,
        error: bad,
      ),
      textTheme: type.copyWith(
        headlineMedium: style(26, FontWeight.w700),
        titleLarge: style(20, FontWeight.w700),
        titleMedium: style(18, FontWeight.w600),
        bodyLarge: style(16),
        bodyMedium: style(16),
        bodySmall: style(14),
        labelLarge: style(17, FontWeight.w600),
        labelMedium: style(16, FontWeight.w600),
        labelSmall: style(14, FontWeight.w600),
      ),
      cardTheme: const CardThemeData(
        color: card,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: line),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: shape,
          minimumSize: const Size(48, 48),
          backgroundColor: primary,
          foregroundColor: Colors.white,
          textStyle: style(17, FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: shape,
          minimumSize: const Size(48, 48),
          foregroundColor: pressed,
          side: const BorderSide(color: line),
          textStyle: style(17, FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: shape,
          minimumSize: const Size(48, 48),
          foregroundColor: pressed,
          textStyle: style(16, FontWeight.w600),
        ),
      ),
    );
  }
}

class TaskLabel extends StatelessWidget {
  const TaskLabel(
    this.label, {
    super.key,
    this.size = 16,
    this.weight = FontWeight.w600,
    this.color,
    this.inline = false,
  });
  final Bilingual label;
  final double size;
  final FontWeight weight;
  final Color? color;
  final bool inline;

  @override
  Widget build(BuildContext context) => LanguageModeBuilder(
    builder: (context, mode) {
      final labelSize = size < 15 && label.ur.isNotEmpty ? 15.0 : size;
      final english = Text(
        label.en,
        textDirection: TextDirection.ltr,
        style: TextStyle(
          fontSize: labelSize,
          height: 1.35,
          fontWeight: weight,
          color: color,
        ),
      );
      if (label.ur.isEmpty || mode == KarvaanLanguageMode.english) {
        return english;
      }
      final urdu = Text(
        label.ur,
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.start,
        style: TextStyle(
          fontFamily: KarvaanTypography.urduBodyFamily,
          fontFamilyFallback: KarvaanTypography.urduFallback,
          fontSize: labelSize,
          height: 1.6,
          fontWeight: FontWeight.w400,
          color: color,
          letterSpacing: 0,
        ),
      );
      if (mode == KarvaanLanguageMode.urdu) return urdu;
      return inline
          ? Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [english, urdu],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [english, urdu],
            );
    },
  );
}

class BigActionButton extends StatelessWidget {
  const BigActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.outline = false,
  });
  final Bilingual label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool outline;

  @override
  Widget build(BuildContext context) {
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[Icon(icon, size: 22), const SizedBox(width: 12)],
        Flexible(child: TaskLabel(label, size: 17, inline: true)),
      ],
    );
    final style = ButtonStyle(
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      ),
      minimumSize: const WidgetStatePropertyAll(Size(48, 56)),
      backgroundColor: outline
          ? const WidgetStatePropertyAll(TaskColors.card)
          : WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) return null;
              return states.contains(WidgetState.pressed)
                  ? TaskColors.pressed
                  : TaskColors.primary;
            }),
    );
    return SizedBox(
      width: double.infinity,
      child: outline
          ? OutlinedButton(onPressed: onPressed, style: style, child: child)
          : FilledButton(onPressed: onPressed, style: style, child: child),
    );
  }
}

class ChoiceCard extends StatelessWidget {
  const ChoiceCard({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.detail,
    this.selected = false,
    this.urgent = false,
  });
  final Bilingual label;
  final IconData? icon;
  final Widget? detail;
  final VoidCallback? onTap;
  final bool selected, urgent;

  @override
  Widget build(BuildContext context) => TaskCard(
    onTap: onTap,
    selected: selected,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 40),
      child: Row(
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              color: urgent ? TaskColors.accent : TaskColors.pressed,
              size: 24,
            ),
            const SizedBox(width: 16),
          ],
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [TaskLabel(label), ?detail],
            ),
          ),
          if (selected)
            const Icon(Icons.check_circle_outline, color: TaskColors.pressed)
          else if (onTap != null)
            const Icon(Icons.chevron_right, color: TaskColors.soft),
        ],
      ),
    ),
  );
}

class TaskCard extends StatelessWidget {
  const TaskCard({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
  });
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final body = Padding(padding: const EdgeInsets.all(16), child: child);
    return Material(
      color: selected ? TaskColors.info : TaskColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: TaskColors.radius,
        side: BorderSide(
          color: selected ? TaskColors.primary : TaskColors.line,
        ),
      ),
      child: onTap == null
          ? body
          : InkWell(borderRadius: TaskColors.radius, onTap: onTap, child: body),
    );
  }
}

class MoneyAnswerCard extends StatelessWidget {
  const MoneyAnswerCard({
    super.key,
    required this.question,
    required this.amount,
    this.onTap,
  });
  final Bilingual question;
  final Object? amount;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => TaskCard(
    onTap: onTap,
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TaskLabel(question),
              const SizedBox(height: 4),
              TaskAmount(amount),
            ],
          ),
        ),
        if (onTap != null)
          const Icon(Icons.chevron_right, color: TaskColors.pressed),
      ],
    ),
  );
}

class TaskAmount extends StatelessWidget {
  const TaskAmount(this.value, {super.key, this.size = 30});
  final Object? value;
  final double size;

  @override
  Widget build(BuildContext context) => Text(
    displayField('MONEY', value),
    textDirection: TextDirection.ltr,
    style: TextStyle(
      fontFamily: KarvaanTypography.figureFamily,
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w700,
      fontSize: size,
      height: 1.35,
      color: TaskColors.ink,
    ),
  );
}

class RouteCard extends StatelessWidget {
  const RouteCard({
    super.key,
    required this.origin,
    required this.destination,
    required this.vehicle,
    required this.date,
    required this.status,
    this.number,
    this.onTap,
    this.extra,
  });
  factory RouteCard.record(Map row, {VoidCallback? onTap, Widget? extra}) =>
      RouteCard(
        origin: (row['origin_name'] ?? '').toString(),
        destination: (row['destination_name'] ?? '').toString(),
        vehicle: (row['registration'] ?? '').toString(),
        date: displayField(
          'DATE',
          row['dispatch_date'] ?? row['planned_dispatch_date'],
        ),
        status: (row['state'] ?? '').toString(),
        number: row['trip_number']?.toString(),
        onTap: onTap,
        extra: extra,
      );
  final String origin, destination, vehicle, date, status;
  final String? number;
  final Widget? extra;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final allDetails = [
      if (number?.isNotEmpty == true) number!,
      if (vehicle.isNotEmpty) vehicle,
      if (date.isNotEmpty) date,
    ];
    return TaskCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _city(origin)),
              const SizedBox(width: 8),
              Expanded(
                child: Row(
                  children: [
                    Icon(
                      Icons.circle,
                      size: 10,
                      color: status == 'DISPATCHED'
                          ? TaskColors.accent
                          : TaskColors.soft,
                    ),
                    Expanded(
                      child: Divider(
                        thickness: 2,
                        color: status == 'DISPATCHED'
                            ? TaskColors.accent
                            : TaskColors.line,
                      ),
                    ),
                    const Icon(
                      Icons.circle_outlined,
                      size: 11,
                      color: TaskColors.soft,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: _city(destination, align: TextAlign.end)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              if (allDetails.isNotEmpty)
                Text(
                  allDetails.join(' · '),
                  style: const TextStyle(
                    fontSize: 16,
                    height: 1.35,
                    color: TaskColors.soft,
                  ),
                ),
              if (status.isNotEmpty) StatusPill(status),
              ?extra,
            ],
          ),
        ],
      ),
    );
  }

  Widget _city(String value, {TextAlign align = TextAlign.start}) => Text(
    value.isEmpty ? '—' : value,
    textAlign: align,
    style: const TextStyle(
      fontSize: 20,
      height: 1.6,
      fontWeight: FontWeight.w700,
      color: TaskColors.ink,
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.status, {super.key});
  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, foreground, fill) = switch (status) {
      'DRAFT' => (
        TaskCopy.draft,
        const Color(0xFF9F5308),
        const Color(0xFFFDF0E0),
      ),
      'DISPATCHED' => (
        TaskCopy.dispatched,
        TaskColors.pressed,
        TaskColors.info,
      ),
      'ARRIVED' => (TaskCopy.arrived, TaskColors.good, const Color(0xFFE8F4EC)),
      'CANCELLED' => (
        TaskCopy.cancelled,
        TaskColors.bad,
        const Color(0xFFFBEAE8),
      ),
      _ => (Bilingual.data(status), TaskColors.soft, TaskColors.page),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(50),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: TaskLabel(label, size: 14, color: foreground, inline: true),
      ),
    );
  }
}

class StepHeader extends StatelessWidget {
  const StepHeader({
    super.key,
    required this.step,
    required this.count,
    required this.title,
  });
  final int step, count;
  final Bilingual title;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TaskLabel(
        TaskCopy.step.withValues([step.toString(), count.toString()]),
        size: 14,
        color: TaskColors.soft,
        inline: true,
      ),
      const SizedBox(height: 8),
      LinearProgressIndicator(
        value: step / count,
        borderRadius: TaskColors.radius,
      ),
      const SizedBox(height: 16),
      TaskLabel(title, size: 20, weight: FontWeight.w700),
    ],
  );
}

class TaskPage extends StatelessWidget {
  const TaskPage({
    super.key,
    required this.title,
    required this.children,
    this.maximum = 840,
    this.controller,
  });
  final Bilingual title;
  final List<Widget> children;
  final double maximum;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => ShellHeader(
    title: title,
    child: Scaffold(
      body: TaskBody(
        maximum: maximum,
        controller: controller,
        children: children,
      ),
    ),
  );
}

class TaskBody extends StatelessWidget {
  const TaskBody({
    super.key,
    required this.children,
    this.maximum = 840,
    this.controller,
  });
  final List<Widget> children;
  final double maximum;
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    controller: controller,
    padding: const EdgeInsets.all(16),
    child: Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maximum),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < children.length; index++) ...[
              if (index > 0) const SizedBox(height: 12),
              children[index],
            ],
          ],
        ),
      ),
    ),
  );
}

class TaskRetry extends StatelessWidget {
  const TaskRetry({super.key, required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onRetry,
    child: const TaskLabel(L10n.recordsUnavailableRetry, inline: true),
  );
}

class LanguageTasks extends StatelessWidget {
  const LanguageTasks({super.key});

  @override
  Widget build(BuildContext context) => LanguageModeBuilder(
    builder: (_, mode) => TaskPage(
      title: TaskCopy.language,
      maximum: 720,
      children: [
        for (final (option, label) in [
          (KarvaanLanguageMode.english, Bilingual.data('English')),
          (KarvaanLanguageMode.urdu, Bilingual.data('اردو')),
          (KarvaanLanguageMode.bilingual, Bilingual.data('English + اردو')),
        ])
          ChoiceCard(
            label: label,
            icon: Icons.language_outlined,
            selected: mode == option,
            onTap: () => LanguageModeStore.instance.setMode(option),
          ),
      ],
    ),
  );
}

abstract final class TaskCopy {
  static const returnOfficeAccess = Bilingual(
    'tasks.returnOfficeAccess',
    'Ask the destination office to create the linked return.',
    'منسلک واپسی کا سفر بنانے کے لیے منزل کے دفتر سے کہیں۔',
  );
  static const createDocument = Bilingual(
    'tasks.createDocument',
    'Create document',
    'دستاویز بنائیں',
  );
  static const customerRole = Bilingual(
    'tasks.customerRole',
    'Customer',
    'گاہک',
  );
  static const discardDraft = Bilingual(
    'tasks.discardDraft',
    'Leave without saving this draft?',
    'یہ مسودہ محفوظ کیے بغیر واپس جائیں؟',
  );
  static const keepEditing = Bilingual(
    'tasks.keepEditing',
    'Keep editing',
    'ترمیم جاری رکھیں',
  );
  static const discardChanges = Bilingual(
    'tasks.discardChanges',
    'Discard changes',
    'تبدیلیاں ضائع کریں',
  );
  static const noHeldFunds = Bilingual(
    'tasks.noHeldFunds',
    'This payer has no held funds on this trip.',
    'اس سفر میں اس ادا کرنے والے کے پاس زیرِ تحویل رقم نہیں۔',
  );
  static const noMatchingBalance = Bilingual(
    'tasks.noMatchingBalance',
    'This person has no matching balance on this trip.',
    'اس سفر میں اس فرد کی متعلقہ واجب رقم نہیں۔',
  );
  static const customerFares = Bilingual(
    'tasks.customerFares',
    'Customer fares',
    'گاہکوں کے کرائے',
  );
  static const departFrom = Bilingual(
    'tasks.departFrom',
    'Where does the trip start?',
    'سفر کہاں سے شروع ہوتا ہے؟',
  );
  static const home = Bilingual('tasks.home', 'Home', 'گھر');
  static const today = Bilingual('tasks.today', 'Today', 'آج');
  static const greeting = Bilingual(
    'tasks.greeting',
    'Hello, {0}',
    'سلام، {0}',
  );
  static const moneyToday = Bilingual(
    'tasks.moneyToday',
    'Money today',
    'آج کی رقم',
  );
  static const recentTrips = Bilingual(
    'tasks.recentTrips',
    'Recent trips',
    'حالیہ سفر',
  );
  static const moneyWeHave = Bilingual(
    'tasks.moneyWeHave',
    'Money we have',
    'ہمارے پاس پیسے',
  );
  static const whoPaysUs = Bilingual(
    'tasks.whoPaysUs',
    'Who has to pay us',
    'کس نے پیسے دینے ہیں',
  );
  static const wePay = Bilingual(
    'tasks.wePay',
    'We have to pay',
    'ہم نے پیسے دینے ہیں',
  );
  static const giveMoney = Bilingual(
    'tasks.giveMoney',
    'Give money',
    'پیسے دیں',
  );
  static const takeMoney = Bilingual(
    'tasks.takeMoney',
    'Take money',
    'پیسے لیں',
  );
  static const moneySpent = Bilingual(
    'tasks.moneySpent',
    'Money spent this month',
    'اس مہینے خرچ',
  );
  static const find = Bilingual('tasks.find', 'Find', 'تلاش کریں');
  static const findTrip = Bilingual(
    'tasks.findTrip',
    'Find a trip',
    'سفر تلاش کریں',
  );
  static const tripSearch = Bilingual(
    'tasks.tripSearch',
    'City, vehicle number, or date',
    'شہر، گاڑی نمبر، یا تاریخ',
  );
  static const seeAllTrips = Bilingual(
    'tasks.seeAllTrips',
    'See all trips',
    'سب سفر دیکھیں',
  );
  static const draftsWaiting = Bilingual(
    'tasks.draftsWaiting',
    'Trips that have not left',
    'جو سفر ابھی شروع نہیں ہوئے',
  );
  static const arrivalsWaiting = Bilingual(
    'tasks.arrivalsWaiting',
    'Trips on the road',
    'راستے میں سفر',
  );
  static const pastExpenses = Bilingual(
    'tasks.pastExpenses',
    'Past expenses',
    'پچھلے اخراجات',
  );
  static const addExpense = Bilingual(
    'tasks.addExpense',
    'Add expense',
    'خرچ شامل کریں',
  );
  static const moreReports = Bilingual(
    'tasks.moreReports',
    'More reports',
    'مزید رپورٹس',
  );
  static const downloadReport = Bilingual(
    'tasks.downloadReport',
    'Open print and download options',
    'پرنٹ اور ڈاؤن لوڈ کے اختیارات کھولیں',
  );
  static const back = Bilingual('tasks.back', 'Back', 'واپس');
  static const language = Bilingual('tasks.language', 'Language', 'زبان');
  static const account = Bilingual('tasks.account', 'Account', 'اکاؤنٹ');
  static const navigation = Bilingual('tasks.navigation', 'Menu', 'مینو');
  static const masterRecords = Bilingual(
    'tasks.masterRecords',
    'Offices, vehicles and people',
    'دفاتر، گاڑیاں اور لوگ',
  );
  static const person = Bilingual('tasks.person', 'Person', 'فرد');
  static const check = Bilingual(
    'tasks.check',
    'Check and confirm',
    'جانچ کر تصدیق کریں',
  );
  static const amount = Bilingual('tasks.amount', 'Amount', 'رقم');
  static const route = Bilingual(
    'tasks.route',
    'From and to',
    'روانگی اور منزل',
  );
  static const payment = Bilingual(
    'tasks.payment',
    'Payment details',
    'ادائیگی کی تفصیل',
  );
  static const expenseType = Bilingual(
    'tasks.expenseType',
    'What was the expense for?',
    'خرچ کس چیز پر ہوا؟',
  );
  static const saved = Bilingual('tasks.saved', 'Saved', 'محفوظ ہو گیا');
  static const done = Bilingual('tasks.done', 'Done', 'مکمل');
  static const documents = Bilingual(
    'tasks.documents',
    'Documents',
    'دستاویزات',
  );
  static const partyTrips = Bilingual(
    'tasks.partyTrips',
    'See trips and statement',
    'سفر اور حساب دیکھیں',
  );
  static const tripPayments = Bilingual(
    'tasks.tripPayments',
    'Trip payments',
    'سفر کی ادائیگیاں',
  );
  static const openDocument = Bilingual('tasks.openDocument', 'Open', 'کھولیں');
  static const address = Bilingual('tasks.address', 'Address', 'پتہ');
  static const phone = Bilingual('tasks.phone', 'Phone', 'فون');
  static const email = Bilingual('tasks.email', 'Email', 'ای میل');
  static const whoGave = Bilingual(
    'tasks.whoGave',
    'Who gave the money?',
    'کس نے رقم دی؟',
  );
  static const whoReceived = Bilingual(
    'tasks.whoReceived',
    'Who got the money?',
    'کس کو رقم ملی؟',
  );
  static const createReceipt = Bilingual(
    'tasks.createReceipt',
    'Create receipt',
    'رسید بنائیں',
  );
  static const addAnother = Bilingual(
    'tasks.addAnother',
    'Add another',
    'ایک اور شامل کریں',
  );
  static const recentTransactions = Bilingual(
    'tasks.recentTransactions',
    'Recent transactions',
    'حالیہ لین دین',
  );
  static const month = Bilingual('tasks.month', 'Month', 'مہینہ');
  static const earned = Bilingual(
    'tasks.earned',
    'How much did we earn this month?',
    'اس مہینے کتنا کمایا؟',
  );
  static const spent = Bilingual(
    'tasks.spent',
    'How much did we spend?',
    'کتنا خرچ ہوا؟',
  );
  static const bestVehicle = Bilingual(
    'tasks.bestVehicle',
    'Which vehicle earned the most?',
    'کس گاڑی نے زیادہ کمایا؟',
  );
  static const notAdded = Bilingual('tasks.notAdded', 'Not added', 'شامل نہیں');
  static const change = Bilingual('tasks.change', 'Change', 'تبدیل کریں');
  static const step = Bilingual(
    'tasks.step',
    'Step {0} of {1}',
    'مرحلہ {0} از {1}',
  );
  static const draft = Bilingual('tasks.draft', 'Draft', 'مسودہ');
  static const dispatched = Bilingual(
    'tasks.dispatched',
    'Dispatched',
    'روانہ شدہ',
  );
  static const arrived = Bilingual('tasks.arrived', 'Arrived', 'پہنچ گیا');
  static const cancelled = Bilingual('tasks.cancelled', 'Cancelled', 'منسوخ');
}
