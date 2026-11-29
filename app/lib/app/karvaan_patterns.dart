import 'package:flutter/material.dart';

import 'bilingual.dart';
import 'karvaan_design.dart';
import 'karvaan_typography.dart';

/// Shared presentation patterns borrowed from the Super Dispatch / Odobase
/// reviews (see codex-prompt-addendum-competitor-ideas.md). Presentation
/// only: these widgets never compute totals or change navigation targets.
/// All text renders stacked bilingual per the branch convention; amounts use
/// Latin digits with tabular figures.

/// Origin pin (movement blue) -> dashed route line -> destination pin
/// (money green). Each leg carries a small caption (city, date, office).
/// Spatial order is authoritative: always LTR, like RouteLabel.
class TripRouteLine extends StatelessWidget {
  const TripRouteLine({
    super.key,
    required this.origin,
    required this.originMeta,
    required this.destination,
    required this.destinationMeta,
    this.stopDots = 0,
  });
  final String origin, originMeta, destination, destinationMeta;

  /// Intermediate stops drawn as small dots along the line (plan §5.4).
  final int stopDots;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        textDirection: TextDirection.ltr,
        children: [
          const Icon(Icons.location_on, color: KarvaanDesign.primary, size: 20),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: SizedBox(height: 20, child: _DashedLine(stops: stopDots)),
            ),
          ),
          const Icon(Icons.location_on, color: KarvaanDesign.accent, size: 20),
        ],
      ),
      const SizedBox(height: 4),
      Row(
        textDirection: TextDirection.ltr,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  origin,
                  textDirection: TextDirection.ltr,
                  style: KarvaanTypography.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  originMeta,
                  textDirection: TextDirection.ltr,
                  style: KarvaanTypography.textTheme.bodySmall?.copyWith(
                    color: KarvaanDesign.secondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  destination,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: KarvaanTypography.textTheme.titleSmall,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  destinationMeta,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: KarvaanTypography.textTheme.bodySmall?.copyWith(
                    color: KarvaanDesign.secondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ],
  );
}

class _DashedLine extends StatelessWidget {
  const _DashedLine({this.stops = 0});
  final int stops;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _DashedLinePainter(stops), size: Size.infinite);
}

class _DashedLinePainter extends CustomPainter {
  const _DashedLinePainter(this.stops);
  final int stops;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = KarvaanDesign.secondary.withValues(alpha: 0.45)
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final y = size.height / 2;
    var x = 0.0;
    while (x < size.width) {
      canvas.drawLine(Offset(x, y), Offset(x + 5, y), paint);
      x += 11;
    }
    if (stops > 0) {
      final dot = Paint()..color = KarvaanDesign.secondary;
      for (var i = 1; i <= stops; i++) {
        canvas.drawCircle(Offset(size.width * i / (stops + 1), y), 3, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLinePainter oldDelegate) =>
      oldDelegate.stops != stops;
}

/// A dashboard section card: quiet label, one headline tabular figure, then
/// an optional supporting fact and period. Tapping drills into the records
/// behind the figure. The chevron indicates whether the breakdown is open.
class KpiCard extends StatelessWidget {
  const KpiCard({
    super.key,
    required this.label,
    required this.figure,
    this.icon,
    this.featured = false,
    this.accent = KarvaanDesign.primary,
    this.detail,
    this.period,
    this.onTap,
    this.selected = false,
  });
  final Bilingual label;
  final String figure;
  final IconData? icon;
  final bool featured;
  final Color accent;

  /// One supporting fact under the figure, in the card's emphasis weight.
  final Widget? detail;
  final String? period;
  final VoidCallback? onTap;

  /// Marks the card whose records are open in the drill-down beneath it.
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final type = KarvaanTypography.textTheme;
    final ink = featured ? Colors.white : KarvaanDesign.headingInk;
    final muted = featured ? const Color(0xFFDBEAFE) : KarvaanDesign.secondary;
    final quiet = type.bodySmall?.copyWith(color: muted);
    final compact = icon != null && MediaQuery.sizeOf(context).width < 600;
    final title = BilingualText(
      label,
      stacked: false,
      style: type.labelLarge?.copyWith(color: ink),
    );
    final radius = BorderRadius.circular(14);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: selected
              ? accent
              : featured
              ? KarvaanDesign.primary
              : KarvaanDesign.borderColor,
        ),
        color: KarvaanDesign.surface,
        gradient: featured
            ? const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF182F60), Color(0xFF264D9B)],
              )
            : null,
        boxShadow: [
          if (selected)
            BoxShadow(
              color: KarvaanDesign.primary.withValues(alpha: 0.16),
              spreadRadius: 2,
            )
          else
            const BoxShadow(
              color: Color(0x0A0F172A),
              blurRadius: 2,
              offset: Offset(0, 1),
            ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: CustomPaint(
            painter: featured ? const _RouteWatermark() : null,
            child: Semantics(
              button: onTap != null,
              selected: selected,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: featured
                                  ? Colors.white.withValues(alpha: .14)
                                  : accent.withValues(alpha: .08),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(7),
                              child: Icon(
                                icon,
                                color: featured ? Colors.white : accent,
                                size: 18,
                              ),
                            ),
                          ),
                          if (compact) ...[
                            const SizedBox(width: 10),
                            Expanded(child: title),
                          ] else
                            const Spacer(),
                          if (onTap != null)
                            Icon(
                              selected ? Icons.expand_less : Icons.expand_more,
                              size: 18,
                              color: muted,
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (!compact) title,
                    const SizedBox(height: 4),
                    KarvaanFigure(
                      figure,
                      style: type.headlineSmall?.copyWith(
                        color: ink,
                        fontSize: featured ? 32 : null,
                      ),
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: 4),
                      DefaultTextStyle.merge(
                        style: type.bodySmall?.copyWith(
                          color: muted,
                          fontWeight: FontWeight.w500,
                        ),
                        child: detail!,
                      ),
                    ],
                    if (period != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        period!,
                        textDirection: TextDirection.ltr,
                        style: quiet,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A route line behind the in-transit count.
class _RouteWatermark extends CustomPainter {
  const _RouteWatermark();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x20FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    canvas.save();
    canvas.clipRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14)),
    );
    final stop = Offset(size.width * .86, size.height * .62);
    final path = Path()
      ..moveTo(size.width * .6, size.height + 1)
      ..lineTo(size.width * .6, stop.dy + 28)
      ..quadraticBezierTo(
        size.width * .6,
        stop.dy + 20,
        size.width * .6 + 8,
        stop.dy + 20,
      )
      ..lineTo(stop.dx - 20, stop.dy + 20)
      ..lineTo(stop.dx, stop.dy)
      ..lineTo(stop.dx, -1);
    canvas.drawPath(path, paint);
    canvas.drawCircle(stop, 5, paint..style = PaintingStyle.fill);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RouteWatermark oldDelegate) => false;
}

/// Receivables aging bands. Tapping a band filters the table beneath it.
class AgingBand {
  const AgingBand({required this.label, required this.figure});
  final Bilingual label;
  final String figure;
}

class AgingBandStrip extends StatelessWidget {
  const AgingBandStrip({
    super.key,
    required this.bands,
    required this.selected,
    required this.onSelect,
  });
  final List<AgingBand> bands;
  final int selected;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (var i = 0; i < bands.length; i++)
        ChoiceChip(
          label: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KarvaanFigure(
                bands[i].figure,
                style: KarvaanTypography.textTheme.titleMedium?.copyWith(
                  color: i == selected
                      ? KarvaanDesign.accent
                      : KarvaanDesign.ink,
                ),
              ),
              BilingualText(
                bands[i].label,
                style: KarvaanTypography.textTheme.bodySmall?.copyWith(
                  color: KarvaanDesign.secondary,
                ),
              ),
            ],
          ),
          selected: i == selected,
          onSelected: (_) => onSelect(i),
          showCheckmark: false,
          selectedColor: KarvaanDesign.primarySurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(
              color: i == selected
                  ? KarvaanDesign.primary
                  : const Color(0x16000000),
            ),
          ),
        ),
    ],
  );
}

/// Tiny provenance caption: created / updated / dispatched stamps.
/// Metadata only — never a labeled row.
class TimestampFooter extends StatelessWidget {
  const TimestampFooter({
    super.key,
    this.created,
    this.updated,
    this.dispatched,
  });
  final String? created, updated, dispatched;
  Bilingual _stamp(Bilingual label, String value) => Bilingual(
    'pattern.stamp',
    '${label.en}: $value',
    // Isolate the Latin date so it renders as one LTR unit in the RTL line.
    '${label.ur}: \u2066$value\u2069',
  );
  @override
  Widget build(BuildContext context) {
    final stamps = [
      if (created != null && created!.isNotEmpty)
        _stamp(L10n.createdOn, created!),
      if (updated != null && updated!.isNotEmpty)
        _stamp(L10n.updatedOn, updated!),
      if (dispatched != null && dispatched!.isNotEmpty)
        _stamp(L10n.dispatchedOn, dispatched!),
    ];
    if (stamps.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 12,
      runSpacing: 2,
      children: [
        for (final stamp in stamps)
          BilingualText(
            stamp,
            style: KarvaanTypography.textTheme.labelSmall?.copyWith(
              color: KarvaanDesign.secondary,
            ),
          ),
      ],
    );
  }
}

/// A money figure that deep-links to its source record (paper-trail rule).
/// The caller supplies the navigation target (usually the trip detail's
/// Money tab). Green marks the financial flow.
class PaperTrailAmount extends StatelessWidget {
  const PaperTrailAmount({
    super.key,
    required this.formatted,
    required this.onTap,
    this.style,
    this.semanticLabel,
  });
  final String formatted;
  final VoidCallback onTap;
  final TextStyle? style;
  final String? semanticLabel;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(4),
    child: Semantics(
      button: true,
      label: semanticLabel ?? formatted,
      excludeSemantics: true,
      child: Text(
        formatted,
        textDirection: TextDirection.ltr,
        style: (style ?? KarvaanTypography.textTheme.headlineSmall)?.copyWith(
          color: KarvaanDesign.accent,
          fontFeatures: KarvaanTypography.figureFeatures,
        ),
      ),
    ),
  );
}
