import 'package:flutter/material.dart';

import 'package:solar_sales/core/theme/app_design.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_chips.dart';

class RmsPlantTile extends StatelessWidget {
  const RmsPlantTile({
    super.key,
    required this.plant,
    required this.onTap,
  });

  final RmsPlant plant;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mobile = plant.plant?.mobile.trim() ?? '';

    return Material(
      color: scheme.surface,
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.45),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      plant.customerLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                  ),
                  RmsStatusChip(status: plant.status),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  RmsOemChip(
                    label: plant.oemLabel.isNotEmpty
                        ? plant.oemLabel
                        : plant.oem.toUpperCase(),
                  ),
                  if (plant.isLowGeneration) const RmsLowGenChip(),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Logger ${plant.loggerSn.isEmpty ? '—' : plant.loggerSn}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
              if (mobile.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  mobile,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  _Metric(
                    label: 'Live',
                    value: '${formatRmsNumber(plant.solarPowerKw)} kW',
                  ),
                  _Metric(
                    label: 'Today',
                    value: '${formatRmsNumber(plant.dailyKwh)} kWh',
                  ),
                  _Metric(
                    label: 'Month',
                    value: '${formatRmsNumber(plant.monthKwh)} kWh',
                  ),
                  _Metric(
                    label: 'Life',
                    value:
                        '${formatRmsNumber(plant.lifetimeKwh, fractionDigits: 0)} kWh',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}
