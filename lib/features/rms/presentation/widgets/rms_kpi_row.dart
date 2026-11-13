import 'package:flutter/material.dart';

import 'package:solar_sales/core/theme/app_design.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';

const _rmsAmber = Color(0xFFD97706);

class RmsKpiRow extends StatelessWidget {
  const RmsKpiRow({super.key, required this.summary});

  final RmsSummary summary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = [
      _Kpi('Plants', '${summary.plants}', 'Registered'),
      _Kpi('Online', '${summary.online}', 'Live now'),
      _Kpi('Offline', '${summary.offline}', 'Not reporting',
          alert: summary.offline > 0),
      _Kpi('Live kW', formatRmsNumber(summary.liveKw), 'Fleet power'),
      _Kpi('Today', formatRmsNumber(summary.todayKwh), 'kWh'),
      _Kpi('Month', formatRmsNumber(summary.monthKwh), 'kWh'),
      _Kpi('Lifetime', formatRmsNumber(summary.lifetimeKwh, fractionDigits: 0),
          'kWh'),
      _Kpi('Capacity', formatRmsNumber(summary.capacityKw), 'kW'),
      _Kpi(
        'Low gen',
        '${summary.lowGeneration}',
        'Need check',
        alert: summary.lowGeneration > 0,
      ),
    ];

    return SizedBox(
      height: 92,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = items[index];
          return Container(
            width: 118,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: .5),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.label.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        fontSize: 10,
                      ),
                ),
                const Spacer(),
                Text(
                  item.value,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: item.alert ? _rmsAmber : scheme.onSurface,
                      ),
                ),
                Text(
                  item.hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Kpi {
  const _Kpi(this.label, this.value, this.hint, {this.alert = false});
  final String label;
  final String value;
  final String hint;
  final bool alert;
}
