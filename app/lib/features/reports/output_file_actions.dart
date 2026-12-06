import 'dart:async';

import 'package:carrier_records/app/bilingual.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'output_export_service.dart';
import 'bilingual_output.dart';

abstract interface class OutputDestination {
  Future<bool> save(Uint8List bytes, String format, String name);
  Future<bool> print(Uint8List bytes, String name);
}

class NativeOutputDestination implements OutputDestination {
  @override
  Future<bool> save(Uint8List bytes, String format, String name) async {
    final mime = format == 'pdf'
        ? 'application/pdf'
        : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    if (defaultTargetPlatform == TargetPlatform.android) {
      if (format == 'pdf') {
        return Printing.sharePdf(bytes: bytes, filename: name);
      }
      final result = await SharePlus.instance.share(
        ShareParams(
          files: [XFile.fromData(bytes, mimeType: mime, name: name)],
          fileNameOverrides: [name],
        ),
      );
      return result.status == ShareResultStatus.success;
    }
    final target = await getSaveLocation(
      suggestedName: name,
      acceptedTypeGroups: [
        XTypeGroup(label: format.toUpperCase(), extensions: [format]),
      ],
    );
    if (target == null) {
      return false;
    }
    await XFile.fromData(bytes, mimeType: mime, name: name).saveTo(target.path);
    return true;
  }

  @override
  Future<bool> print(Uint8List bytes, String name) {
    final job = Printing.layoutPdf(
      onLayout: (_) => bytes,
      name: name,
      dynamicLayout: false,
    );
    return kIsWeb ? job.timeout(const Duration(seconds: 15)) : job;
  }
}

class OutputFileActions extends StatefulWidget {
  const OutputFileActions({
    super.key,
    required this.service,
    required this.load,
    this.destination,
    this.invoiceLanguage,
  });
  final OutputExportService service;
  final Future<Map<String, dynamic>> Function() load;
  final OutputDestination? destination;
  final InvoiceLanguage? invoiceLanguage;
  @override
  State<OutputFileActions> createState() => _OutputFileActionsState();
}

class _OutputFileActionsState extends State<OutputFileActions> {
  bool busy = false;
  Bilingual? status;
  Future<void> run(String operation) async {
    setState(() {
      busy = true;
      status = null;
    });
    try {
      final payload = await widget.load();
      final format = operation == 'print' ? 'pdf' : operation;
      final bytes = await widget.service.generate(
        payload,
        format,
        language: widget.invoiceLanguage ?? InvoiceLanguage.bilingual,
      );
      if (!mounted) {
        return;
      }
      final identity = payload['issued'] == true
          ? payload['metadata']['document_number'] as String
          : payload['report_kind'] as String;
      final languageSuffix = widget.invoiceLanguage == null
          ? ''
          : '-${widget.invoiceLanguage!.name}';
      final name =
          '${identity.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}$languageSuffix.$format';
      final destination = widget.destination ?? NativeOutputDestination();
      final bool done;
      if (operation == 'print') {
        try {
          done = await destination.print(bytes, name);
        } on TimeoutException {
          if (mounted) {
            setState(() => status = L10n.printUnconfirmedDownloadPdf);
          }
          return;
        }
      } else {
        done = await destination.save(bytes, format, name);
      }
      if (mounted) {
        // Statuses use the existing catalogue entries directly — the
        // same strings previously resolved through ownedMessage
        // (GUI handoff group 7 keeps them explicit and typed).
        setState(
          () => status = done
              ? operation == 'print'
                    ? L10n.printJobSubmittedCheckPrinterStatus
                    : payload['issued'] != true
                    ? _previewExported
                    : defaultTargetPlatform == TargetPlatform.android
                    ? L10n.shareCompleted
                    : L10n.fileSaved
              : L10n.saveSharePrintCancelledOrNotConfirmed,
        );
      }
    } catch (_) {
      if (mounted) {
        setState(() => status = L10n.unableToExportOrPrintCurrentAccessAndA);
      }
    } finally {
      if (mounted) {
        setState(() => busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            onPressed: busy ? null : () => run('pdf'),
            child: const BilingualCaption(L10n.saveSharePDF),
          ),
          OutlinedButton(
            onPressed: busy ? null : () => run('xlsx'),
            child: const BilingualCaption(L10n.saveShareExcel),
          ),
          OutlinedButton(
            onPressed: busy ? null : () => run('print'),
            child: const BilingualCaption(L10n.print),
          ),
        ],
      ),
      if (busy) const LinearProgressIndicator(),
      if (status != null) BilingualText(status!),
    ],
  );
}

const _previewExported = Bilingual(
  'output.previewExported',
  'Preview exported. To issue a numbered invoice or receipt, open Documents and choose Create document.',
  'پیش منظر برآمد ہو گیا۔ نمبر والا بل یا رسید جاری کرنے کے لیے دستاویزات کھولیں اور دستاویز بنائیں منتخب کریں۔',
);
