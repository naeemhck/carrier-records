import 'package:flutter/material.dart';

import '../../app/bilingual.dart';
import '../../app/karvaan_design.dart';
import '../../app/shell_header.dart';

class HeldMoneyWorkspace extends StatefulWidget {
  const HeldMoneyWorkspace({
    super.key,
    required this.holderName,
    required this.load,
    required this.openTrip,
  });

  final String holderName;
  final Future<Map<String, dynamic>> Function(int offset) load;
  final ValueChanged<String> openTrip;

  @override
  State<HeldMoneyWorkspace> createState() => _HeldMoneyWorkspaceState();
}

class _HeldMoneyWorkspaceState extends State<HeldMoneyWorkspace> {
  static const _pageSize = 50;
  int _offset = 0;
  late Future<Map<String, dynamic>> _report = widget.load(0);

  void _showPage(int offset) {
    setState(() {
      _offset = offset;
      _report = widget.load(offset);
    });
  }

  @override
  Widget build(BuildContext context) => ShellHeader(
    title: L10n.moneyHeld,
    child: Scaffold(
      body: FutureBuilder(
        future: _report,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return Center(
              child: TextButton(
                onPressed: () => _showPage(_offset),
                child: const BilingualCaption(L10n.recordsUnavailableRetry),
              ),
            );
          }
          final report = snapshot.data!;
          final rows = (report['rows'] as List).cast<Map>();
          final hasMore = report['has_more'] == true;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                widget.holderName,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              BilingualOwnedText(report['scope'] as String),
              BilingualInlineLine(
                L10n.periodEndShort,
                value: Bilingual.data(displayField('DATE', report['as_of'])),
              ),
              KarvaanAmount(
                label: L10n.moneyHeld,
                value: report['total'] as String,
              ),
              if (rows.isEmpty)
                const BilingualText(L10n.noRecordsInThisPeriodScope),
              for (final row in rows)
                Card(
                  child: ListTile(
                    title: row['trip_number'] == null
                        ? const BilingualText(L10n.noLinkedTrip)
                        : Text(row['trip_number'] as String),
                    subtitle: Text(
                      [
                        if (row['registration'] != null) row['registration'],
                        displayField('MONEY', row['amount']),
                      ].join(' · '),
                    ),
                    trailing: row['trip_id'] is String
                        ? const Icon(Icons.chevron_right)
                        : null,
                    onTap: row['trip_id'] is String
                        ? () => widget.openTrip(row['trip_id'] as String)
                        : null,
                  ),
                ),
              if (_offset > 0 || hasMore)
                Wrap(
                  spacing: 8,
                  children: [
                    if (_offset > 0)
                      TextButton(
                        onPressed: () => _showPage(_offset - _pageSize),
                        child: const BilingualCaption(L10n.previous),
                      ),
                    if (hasMore)
                      TextButton(
                        onPressed: () => _showPage(_offset + _pageSize),
                        child: const BilingualCaption(L10n.next),
                      ),
                  ],
                ),
            ],
          );
        },
      ),
    ),
  );
}
