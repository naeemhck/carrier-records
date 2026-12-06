import 'package:carrier_records/app/bilingual.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app/karvaan_design.dart';
import '../../app/karvaan_typography.dart';
import '../../app/shell_header.dart';
import '../../app/task_design.dart';
import 'master_repository.dart';

Bilingual masterRecordSummary(MasterKind kind, MasterRecord row) {
  final parts = <Bilingual>[
    if (row.data['code'] != null) Bilingual.data(row.value('code')),
    for (final role in row.roles)
      role == 'CUSTOMER' ? TaskCopy.customerRole : ownedMessage(role),
    if (kind == MasterKind.vehicle)
      L10n.vehicleOwnerDriverSummary.withValues([
        row.value('current_owner_name'),
        row.value('default_driver_name'),
      ]),
    if (kind == MasterKind.route)
      Bilingual.data(
        MasterStrings.routeSummary(
          row.value('origin_label'),
          row.value('destination_label'),
          row.value('suggested_fare').isEmpty
              ? ''
              : displayMoneyDigits(row.value('suggested_fare')),
        ),
      ),
    if (row.archived) ownedMessage(MasterStrings.archived),
    if (kind == MasterKind.company)
      ownedMessage(
        row.data['setup_completed'] == true
            ? MasterStrings.companyReady
            : MasterStrings.setupRequired,
      ),
  ];
  return Bilingual(
    'master.recordSummary',
    parts.map((p) => p.en).join(' · '),
    parts.every((p) => p.ur.isEmpty)
        ? ''
        : parts
              .map((p) => p.ur.isEmpty ? '\u2068${p.en}\u2069' : p.ur)
              .join(' · '),
  );
}

class MasterWorkspace extends StatefulWidget {
  const MasterWorkspace({
    super.key,
    required this.repository,
    this.onLanguage,
    this.initialKind = MasterKind.company,
    this.directory = false,
    this.guard = _unguarded,
  });
  static Widget _unguarded(Widget child) => child;
  final MasterRepository repository;
  final VoidCallback? onLanguage;
  final MasterKind initialKind;
  final bool directory;
  final Widget Function(Widget) guard;
  @override
  State<MasterWorkspace> createState() => _MasterWorkspaceState();
}

class _MasterWorkspaceState extends State<MasterWorkspace> {
  late MasterKind kind = widget.initialKind;
  final search = TextEditingController();
  int offset = 0;
  bool archived = false;
  late Future<List<MasterRecord>> records;
  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void reload() => setState(() {
    records = widget.repository.list(
      kind,
      search: search.text.trim(),
      offset: offset,
      archived: archived,
    );
  });
  Future<void> edit([MasterRecord? record]) async {
    final saved = await showDialog<bool>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      barrierDismissible: false,
      builder: (_) => widget.guard(
        MasterDialog(repository: widget.repository, kind: kind, record: record),
      ),
    );
    if (!mounted) return;
    if (saved == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: BilingualText(L10n.savedByTheServer)),
      );
    }
    reload();
  }

  Widget _company() => TaskPage(
    title: L10n.company,
    maximum: 720,
    children: [
      FutureBuilder(
        future: records,
        builder: (_, snapshot) {
          if (snapshot.hasError) return TaskRetry(onRetry: reload);
          if (!snapshot.hasData) return const LinearProgressIndicator();
          final company = snapshot.data!.firstOrNull;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              TaskCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 12,
                  children: [
                    for (final (field, label) in [
                      ('name', L10n.company),
                      ('address', TaskCopy.address),
                      ('phone', TaskCopy.phone),
                      ('email', TaskCopy.email),
                    ])
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TaskLabel(label, inline: true),
                          if (company?.value(field).isNotEmpty == true)
                            Text(company!.value(field))
                          else
                            const TaskLabel(
                              TaskCopy.notAdded,
                              size: 14,
                              color: TaskColors.soft,
                              inline: true,
                            ),
                        ],
                      ),
                  ],
                ),
              ),
              BigActionButton(
                label: TaskCopy.change,
                icon: Icons.edit_outlined,
                onPressed: () => edit(company),
              ),
            ],
          );
        },
      ),
      ChoiceCard(
        label: TaskCopy.masterRecords,
        icon: Icons.business_outlined,
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => widget.guard(
              MasterWorkspace(
                repository: widget.repository,
                initialKind: MasterKind.office,
                directory: true,
                guard: widget.guard,
              ),
            ),
          ),
        ),
      ),
      if (widget.onLanguage != null)
        ChoiceCard(
          label: TaskCopy.language,
          icon: Icons.language_outlined,
          onTap: widget.onLanguage,
        ),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      TaskPresentation.of(context) && !widget.directory
      ? _company()
      : _directory(context);

  Widget _directory(BuildContext context) => ShellHeader(
    // Title lives in the shell's single header row (header compaction).
    title: L10n.companyAndMasterRecords,
    child: Scaffold(
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
        children: [
          KarvaanSection(
            title: L10n.masterRecordTypeSection,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in MasterKind.values)
                      ChoiceChip(
                        label: BilingualOwnedText(item.label),
                        selected: item == kind,
                        onSelected: (_) {
                          kind = item;
                          offset = 0;
                          search.clear();
                          reload();
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                if (kind == MasterKind.company)
                  const BilingualText(
                    L10n.enterYourActualCompanyIdentitySaveItBeforeIssuing,
                  ),
                if (kind == MasterKind.office)
                  const BilingualText(
                    L10n.suggestedOfficeNamesKarachiAndIslamabadEnterYourActual,
                  ),
                if (kind == MasterKind.category)
                  const BilingualText(
                    L10n.suggestionsDieselOilChangeTollsDriverAllowanceRepairsTyres,
                  ),
                if (kind == MasterKind.vehicle || kind == MasterKind.route)
                  const BilingualText(
                    L10n.ownerChangesApplyToNewTripsSavedTripOwners,
                  ),
              ],
            ),
          ),
          if (kind != MasterKind.company)
            KarvaanSection(
              title: L10n.findRecordsSection,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: search,
                    maxLength: 100,
                    decoration: bilingualDecoration(
                      context,
                      InputDecoration(
                        label: BilingualCaption(L10n.searchNamesCodes),
                        suffixIcon: const Icon(Icons.search),
                      ),
                    ),
                    onChanged: (_) {
                      offset = 0;
                      reload();
                    },
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton(
                        onPressed: () => edit(),
                        child: const BilingualCaption(L10n.newRecord),
                      ),
                      TextButton(
                        onPressed: () {
                          offset = 0;
                          reload();
                        },
                        child: const BilingualCaption(L10n.searchRefresh),
                      ),
                      FilterChip(
                        label: const BilingualText(L10n.includeArchived),
                        selected: archived,
                        onSelected: (v) {
                          archived = v;
                          offset = 0;
                          reload();
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          FutureBuilder<List<MasterRecord>>(
            future: records,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 32),
                    child: TextButton(
                      onPressed: reload,
                      child: const BilingualCaption(
                        L10n.recordsUnavailableRetry,
                      ),
                    ),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: CircularProgressIndicator(),
                  ),
                );
              }
              final rows = snapshot.data!;
              if (rows.isEmpty) return _emptyRecords();
              return Column(
                children: [
                  const SizedBox(height: 8),
                  for (final row in rows)
                    Card(
                      child: BilingualListTile(
                        title: Text(row.label),
                        subtitle: BilingualText(masterRecordSummary(kind, row)),
                        trailing: TextButton(
                          onPressed: () => edit(row),
                          child: const BilingualCaption(L10n.edit),
                        ),
                      ),
                    ),
                  if (kind != MasterKind.company)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TextButton(
                            onPressed: offset == 0
                                ? null
                                : () {
                                    offset -= 50;
                                    reload();
                                  },
                            child: const BilingualCaption(L10n.previous),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            child: Text(
                              '${displayCount(offset + 1)}–${displayCount(offset + rows.length)}',
                              style: KarvaanTypography.textTheme.bodyMedium,
                            ),
                          ),
                          TextButton(
                            onPressed: rows.length < 50
                                ? null
                                : () {
                                    offset += 50;
                                    reload();
                                  },
                            child: const BilingualCaption(L10n.next),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  /// Empty state: one line of guidance plus the primary action, per the
  /// restructure spec. Company has no create flow, so it shows guidance only.
  Widget _emptyRecords() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        BilingualText(
          // The empty categories master gets its own first-run wording
          // (plan §5.9); every other kind keeps the generic line.
          kind == MasterKind.category
              ? L10n.noCategoriesYet
              : L10n.noRecordsFound,
          textAlign: TextAlign.center,
        ),
        if (kind != MasterKind.company) ...[
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => edit(),
            child: const BilingualCaption(L10n.newRecord),
          ),
        ],
      ],
    ),
  );
}

class MasterDialog extends StatefulWidget {
  const MasterDialog({
    super.key,
    required this.repository,
    required this.kind,
    this.record,
  });
  final MasterRepository repository;
  final MasterKind kind;
  final MasterRecord? record;
  @override
  State<MasterDialog> createState() => _MasterDialogState();
}

class _MasterDialogState extends State<MasterDialog> {
  final fields = <String, TextEditingController>{};
  final roles = <String>{};
  late final String id;
  bool archived = false, busy = false, conflict = false;
  String? owner, driver, ownerName, driverName, error, lastBody, requestId;
  @override
  void initState() {
    super.initState();
    id = widget.record?.id ?? newRecordId();
    for (final field in widget.kind.fields) {
      fields[field] = TextEditingController(
        text: widget.record?.value(field) ?? '',
      );
    }
    roles.addAll(widget.record?.roles ?? []);
    archived = widget.record?.archived ?? false;
    owner = widget.record?.data['current_owner_id'] as String?;
    driver = widget.record?.data['default_driver_id'] as String?;
    ownerName = widget.record?.data['current_owner_name'] as String?;
    driverName = widget.record?.data['default_driver_name'] as String?;
  }

  @override
  void dispose() {
    for (final field in fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> chooseParty(bool forOwner) async {
    final selected = await showDialog<MasterRecord>(
      animationStyle: AnimationStyle.noAnimation,
      context: context,
      builder: (_) => PartyChoiceDialog(
        repository: widget.repository,
        role: forOwner ? 'OWNER' : 'DRIVER',
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        if (forOwner) {
          owner = selected.id;
          ownerName = selected.label;
        } else {
          driver = selected.id;
          driverName = selected.label;
        }
      });
    }
  }

  Future<void> save() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final email = fields['email']?.text.trim() ?? '';
      if (email.isNotEmpty &&
          !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
        throw const FormatException('Enter a valid email address.');
      }
      final payload = masterPayload(
        widget.kind,
        fields.map((key, controller) => MapEntry(key, controller.text)),
        archived: archived,
        roles: roles,
        ownerId: owner,
        driverId: driver,
      );
      final body = jsonEncode(payload);
      // Retain the retry ID only for the same user input after an uncertain response.
      if (body != lastBody) {
        lastBody = body;
        requestId = newRecordId();
      }
      await widget.repository.save(
        widget.kind,
        id,
        requestId!,
        widget.record?.version ?? 0,
        payload,
      );
      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (e) {
      if (mounted) {
        setState(() {
          conflict = e.code == 'PT409' || e.code == '40001';
          error = e.code == 'PREVIEW'
              ? e.message
              : conflict
              ? MasterStrings.conflict
              : MasterStrings.serverValidation[e.message] ??
                    MasterStrings.failure;
        });
      }
    } on FormatException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = MasterStrings.failure);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: BilingualText(
      L10n.labelValues10866a.withValues([
        widget.record == null ? L10n.newRecordWord : L10n.edit,
        ownedMessage(widget.kind.label),
      ]),
    ),
    content: SizedBox(
      width: 500,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final field in widget.kind.fields)
              TextField(
                controller: fields[field],
                enabled: !busy && !conflict,
                maxLength:
                    ['address', 'phone', 'email', 'logo_url'].contains(field)
                    ? 500
                    : 150,
                decoration: bilingualDecoration(
                  context,
                  InputDecoration(
                    label: BilingualOwnedCaption(
                      MasterStrings.fieldLabels[field],
                    ),
                  ),
                ),
                keyboardType: field == 'suggested_fare'
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.text,
              ),
            if (widget.kind == MasterKind.party) ...[
              const BilingualText(
                L10n.onePersonCanHaveSeveralRolesRemovedRolesAre,
              ),
              for (final role in MasterStrings.partyRoles)
                CheckboxListTile(
                  title: BilingualOwnedText(role),
                  value: roles.contains(role),
                  onChanged: busy || conflict
                      ? null
                      : (v) => setState(() {
                          v == true ? roles.add(role) : roles.remove(role);
                        }),
                ),
            ],
            if (widget.kind == MasterKind.vehicle) ...[
              BilingualListTile(
                title: const BilingualText(L10n.currentOwnerRequired),
                subtitle: BilingualText(
                  (owner == null
                      ? L10n.chooseAnActiveOwner
                      : (ownerName != null
                            ? Bilingual.data(ownerName)
                            : L10n.ownerUnavailable)),
                ),
                trailing: TextButton(
                  onPressed: busy || conflict ? null : () => chooseParty(true),
                  child: const BilingualCaption(L10n.choose),
                ),
              ),
              BilingualListTile(
                title: const BilingualText(L10n.defaultDriverOptional),
                subtitle: BilingualText(
                  (driver == null
                      ? L10n.none
                      : (driverName != null
                            ? Bilingual.data(driverName)
                            : L10n.driverUnavailable)),
                ),
                trailing: TextButton(
                  onPressed: busy || conflict ? null : () => chooseParty(false),
                  child: const BilingualCaption(L10n.choose),
                ),
              ),
              if (driver != null)
                TextButton(
                  onPressed: busy || conflict
                      ? null
                      : () => setState(() => driver = null),
                  child: const BilingualCaption(L10n.clearDefaultDriver),
                ),
              const BilingualText(
                L10n.ownerChangesApplyToNewTripsSavedTripOwners,
              ),
            ],
            if (widget.kind != MasterKind.company && widget.record != null)
              SwitchListTile(
                title: const BilingualText(L10n.archived),
                subtitle: const BilingualText(
                  L10n.excludedFromNewEntryChoicesExistingHistoryIsRetained,
                ),
                value: archived,
                onChanged: busy || conflict
                    ? null
                    : (v) => setState(() => archived = v),
              ),
            if (error != null)
              BilingualOwnedText(error!, key: const Key('master-error')),
            if (busy) const LinearProgressIndicator(),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context, false),
        child: BilingualCaption((conflict ? L10n.closeAndReview : L10n.cancel)),
      ),
      FilledButton(
        onPressed: busy || conflict ? null : save,
        child: const BilingualCaption(L10n.save),
      ),
    ],
  );
}

class PartyChoiceDialog extends StatefulWidget {
  const PartyChoiceDialog({
    super.key,
    required this.repository,
    required this.role,
  });
  final MasterRepository repository;
  final String role;
  @override
  State<PartyChoiceDialog> createState() => _PartyChoiceDialogState();
}

class _PartyChoiceDialogState extends State<PartyChoiceDialog> {
  final search = TextEditingController();
  int offset = 0;
  late Future<List<MasterRecord>> records;
  @override
  void initState() {
    super.initState();
    reload();
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void reload() => setState(() {
    records = widget.repository.list(
      MasterKind.party,
      search: search.text.trim(),
      offset: offset,
    );
  });
  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: BilingualText(
      L10n.chooseRole.withValues([ownedMessage(widget.role.toLowerCase())]),
    ),
    content: SizedBox(
      width: 450,
      height: 400,
      child: Column(
        children: [
          TextField(
            controller: search,
            maxLength: 100,
            decoration: bilingualDecoration(
              context,
              InputDecoration(
                label: BilingualCaption(L10n.searchPartyNameCode),
              ),
            ),
            onSubmitted: (_) {
              offset = 0;
              reload();
            },
          ),
          TextButton(
            onPressed: () {
              offset = 0;
              reload();
            },
            child: const BilingualCaption(L10n.search),
          ),
          Expanded(
            child: FutureBuilder<List<MasterRecord>>(
              future: records,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return TextButton(
                    onPressed: reload,
                    child: const BilingualCaption(L10n.unavailableRetry),
                  );
                }
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final all = snapshot.data!,
                    eligible = all
                        .where((r) => r.roles.contains(widget.role))
                        .toList();
                return Column(
                  children: [
                    Expanded(
                      child: ListView(
                        children: [
                          if (eligible.isEmpty)
                            const BilingualText(L10n.noMatchingRoleOnThisPage),
                          for (final row in eligible)
                            BilingualListTile(
                              title: Text(row.label),
                              subtitle: Text(row.value('code')),
                              onTap: () => Navigator.pop(context, row),
                            ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        TextButton(
                          onPressed: offset == 0
                              ? null
                              : () {
                                  offset -= 50;
                                  reload();
                                },
                          child: const BilingualCaption(L10n.previous),
                        ),
                        TextButton(
                          onPressed: all.length < 50
                              ? null
                              : () {
                                  offset += 50;
                                  reload();
                                },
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
        child: const BilingualCaption(L10n.cancel),
      ),
    ],
  );
}
