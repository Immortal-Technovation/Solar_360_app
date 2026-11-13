import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import 'package:solar_sales/core/theme/app_design.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/shared/widgets/persistent_chart_touch.dart';

enum RmsChartMode { powerKw, energyKwh }

class RmsPowerChart extends StatefulWidget {
  const RmsPowerChart({
    super.key,
    required this.points,
    required this.mode,
    this.height = 200,
    this.emptyLabel = 'No samples yet',
  });

  final List<RmsChartPoint> points;
  final RmsChartMode mode;
  final double height;
  final String emptyLabel;

  @override
  State<RmsPowerChart> createState() => _RmsPowerChartState();
}

class _RmsPowerChartState extends State<RmsPowerChart> {
  late final TimedChartSelection _selection =
      TimedChartSelection(() => setState(() {}));

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final points = widget.points;
    if (points.isEmpty) {
      return Container(
        height: widget.height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
        ),
        child: Text(
          widget.emptyLabel,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
        ),
      );
    }

    final spots = <FlSpot>[];
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final y = widget.mode == RmsChartMode.powerKw
          ? (p.solarPowerKw ?? 0)
          : (p.energyKwh ?? 0);
      spots.add(FlSpot(i.toDouble(), y.toDouble()));
    }

    final bar = LineChartBarData(
      spots: spots,
      isCurved: true,
      color: scheme.primary,
      barWidth: 2.5,
      dotData: const FlDotData(show: false),
      belowBarData: BarAreaData(
        show: true,
        color: scheme.primary.withValues(alpha: 0.12),
      ),
    );

    final unit = widget.mode == RmsChartMode.powerKw ? 'kW' : 'kWh';

    return Container(
      height: widget.height,
      padding: const EdgeInsets.fromLTRB(8, 16, 16, 8),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      child: LineChart(
        LineChartData(
          minY: 0,
          lineBarsData: [bar],
          showingTooltipIndicators: lineTooltipsAtIndex(
            bars: [bar],
            index: _selection.index,
          ),
          gridData: FlGridData(
            show: true,
            drawVerticalLine: false,
            getDrawingHorizontalLine: (_) => FlLine(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
              strokeWidth: 1,
            ),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            rightTitles:
                const AxisTitles(sideTitles: SideTitles(showTitles: false)),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 36,
                getTitlesWidget: (value, meta) => Text(
                  value.toStringAsFixed(value >= 10 ? 0 : 1),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontSize: 10,
                      ),
                ),
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 22,
                interval: _labelInterval(points.length),
                getTitlesWidget: (value, meta) {
                  final i = value.round();
                  if (i < 0 || i >= points.length) {
                    return const SizedBox.shrink();
                  }
                  if ((i % _labelInterval(points.length).round()) != 0 &&
                      i != points.length - 1) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      points[i].label,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontSize: 9,
                          ),
                    ),
                  );
                },
              ),
            ),
          ),
          lineTouchData: LineTouchData(
            handleBuiltInTouches: false,
            touchCallback: (event, response) {
              if (!persistChartTap(event)) return;
              final index = selectedLineSpotIndex(response);
              if (index != null) _selection.select(index);
            },
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => scheme.inverseSurface,
              getTooltipItems: (spots) {
                return spots.map((s) {
                  final i = s.spotIndex;
                  final label =
                      i >= 0 && i < points.length ? points[i].label : '';
                  return LineTooltipItem(
                    '$label\n${s.y.toStringAsFixed(2)} $unit',
                    TextStyle(
                      color: scheme.onInverseSurface,
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                    ),
                  );
                }).toList();
              },
            ),
          ),
        ),
      ),
    );
  }

  double _labelInterval(int length) {
    if (length <= 6) return 1;
    if (length <= 12) return 2;
    if (length <= 24) return 4;
    return (length / 6).ceilToDouble();
  }
}
