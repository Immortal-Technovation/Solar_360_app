import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:solar_sales/core/theme/app_design.dart';
import 'package:solar_sales/features/auth/presentation/providers/auth_provider.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/features/rms/presentation/providers/rms_providers.dart';
import 'package:solar_sales/features/rms/presentation/rms_access.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_chips.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_power_chart.dart';
import 'package:solar_sales/shared/utils/app_snackbar.dart';
import 'package:solar_sales/shared/utils/formatters.dart';
import 'package:solar_sales/shared/widgets/app_bar.dart';
import 'package:solar_sales/shared/widgets/async_states.dart';

class RmsPlantDetailScreen extends ConsumerStatefulWidget {
  const RmsPlantDetailScreen({
    super.key,
    required this.loggerSn,
    this.oem = '',
    this.isCustomer = false,
  });

  final String loggerSn;
  final String oem;
  final bool isCustomer;

  @override
  ConsumerState<RmsPlantDetailScreen> createState() =>
      _RmsPlantDetailScreenState();
}

class _RmsPlantDetailScreenState extends ConsumerState<RmsPlantDetailScreen> {
  late String _date;
  int _chartTab = 0; // 0 day, 1 month, 2 year, 3 lifetime

  @override
  void initState() {
    super.initState();
    _date = rmsIstDateString();
  }

  RmsPlantArgs get _args => RmsPlantArgs(
        loggerSn: widget.loggerSn,
        oem: widget.oem,
        isCustomer: widget.isCustomer,
      );

  Future<void> _pickDate() async {
    final parts = _date.split('-');
    final initial = parts.length == 3
        ? DateTime(
            int.tryParse(parts[0]) ?? DateTime.now().year,
            int.tryParse(parts[1]) ?? 1,
            int.tryParse(parts[2]) ?? 1,
          )
        : DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2018),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked == null) return;
    setState(() {
      _date =
          '${picked.year.toString().padLeft(4, '0')}-'
          '${picked.month.toString().padLeft(2, '0')}-'
          '${picked.day.toString().padLeft(2, '0')}';
    });
  }

  Future<void> _doLink(RmsPlant plant, String? leadId) async {
    try {
      await ref.read(rmsApiServiceProvider).linkPlant(
            loggerSn: plant.loggerSn,
            leadId: leadId,
            oem: plant.oem.isNotEmpty ? plant.oem : widget.oem,
          );
      if (!mounted) return;
      showAppSnackBar(
        context,
        leadId == null ? 'Plant unlinked' : 'Plant linked',
      );
      ref.invalidate(rmsPlantDetailProvider((args: _args, date: _date)));
      ref.read(rmsHomeProvider.notifier).refresh();
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, cleanError(e), isError: true);
    }
  }

  Future<void> _openLinkSheet(RmsPlant plant) async {
    final result = await showModalBottomSheet<_LinkResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _LinkLeadSheet(
        currentLeadId: plant.plant?.leadId,
        currentLeadLabel: plant.plant?.fullName,
      ),
    );
    if (result == null || !mounted) return;
    await _doLink(plant, result.leadId);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final async = ref.watch(
      rmsPlantDetailProvider((args: _args, date: _date)),
    );
    final canUpdate =
        !widget.isCustomer && (RmsAccess.canUpdate(auth));
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppAppBar(
        title: 'Plant detail',
        subtitle: widget.loggerSn,
        actions: [
          if (canUpdate)
            IconButton(
              tooltip: 'Link lead',
              onPressed: async.asData == null
                  ? null
                  : () => _openLinkSheet(async.asData!.value),
              icon: const Icon(Icons.link),
            ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => EmptyState(
          title: 'Could not load plant',
          subtitle: cleanError(e),
          icon: Icons.error_outline,
        ),
        data: (plant) {
          final charts = plant.charts;
          final daily =
              charts.daily.isNotEmpty ? charts.daily : plant.chart;
          List<RmsChartPoint> chartPoints;
          RmsChartMode mode;
          switch (_chartTab) {
            case 1:
              chartPoints = charts.monthly;
              mode = RmsChartMode.energyKwh;
            case 2:
              chartPoints = charts.yearly;
              mode = RmsChartMode.energyKwh;
            case 3:
              chartPoints = charts.total;
              mode = RmsChartMode.energyKwh;
            default:
              chartPoints = daily;
              mode = RmsChartMode.powerKw;
          }

          return RefreshIndicator(
            onRefresh: () async {
              final key = (args: _args, date: _date);
              ref.invalidate(rmsPlantDetailProvider(key));
              await ref.read(rmsPlantDetailProvider(key).future);
            },
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        plant.customerLabel,
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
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
                const SizedBox(height: 14),
                _PlantKpis(plant: plant),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _pickDate,
                        icon: const Icon(Icons.calendar_today_outlined, size: 18),
                        label: Text(_date),
                      ),
                    ),
                    if (canUpdate &&
                        plant.plant?.leadId.isNotEmpty == true) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () => _doLink(plant, null),
                        child: const Text('Unlink'),
                      ),
                    ],
                    if (canUpdate &&
                        plant.plant?.leadId.isNotEmpty == true &&
                        RmsAccess.canOpenLead(auth)) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.of(context).pushNamed(
                            '/solar/leads/detail',
                            arguments: plant.plant!.leadId,
                          );
                        },
                        child: const Text('Lead'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('Day')),
                    ButtonSegment(value: 1, label: Text('Month')),
                    ButtonSegment(value: 2, label: Text('Year')),
                    ButtonSegment(value: 3, label: Text('Life')),
                  ],
                  selected: {_chartTab},
                  onSelectionChanged: (s) =>
                      setState(() => _chartTab = s.first),
                ),
                const SizedBox(height: 12),
                Text(
                  _chartTab == 0 ? 'Power (kW)' : 'Energy (kWh)',
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                RmsPowerChart(points: chartPoints, mode: mode, height: 220),
                if (plant.lastSeenAt != null &&
                    plant.lastSeenAt!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Last seen ${plant.lastSeenAt}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
                if (plant.samplesToday != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Samples today: ${plant.samplesToday}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _PlantKpis extends StatelessWidget {
  const _PlantKpis({required this.plant});

  final RmsPlant plant;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = [
      ('Live', '${formatRmsNumber(plant.solarPowerKw)} kW'),
      ('Today', '${formatRmsNumber(plant.dailyKwh)} kWh'),
      ('Month', '${formatRmsNumber(plant.monthKwh)} kWh'),
      (
        'Lifetime',
        '${formatRmsNumber(plant.lifetimeKwh, fractionDigits: 0)} kWh'
      ),
      ('Capacity', '${formatRmsNumber(plant.capacityKw)} kW'),
      (
        'Ratio',
        plant.generationRatio == null ? '—' : '${plant.generationRatio}%'
      ),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final item in items)
          Container(
            width: 108,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.$1,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                ),
                const SizedBox(height: 4),
                Text(
                  item.$2,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _LinkResult {
  const _LinkResult(this.leadId);
  final String? leadId;
}

class _LinkLeadSheet extends ConsumerStatefulWidget {
  const _LinkLeadSheet({
    this.currentLeadId,
    this.currentLeadLabel,
  });

  final String? currentLeadId;
  final String? currentLeadLabel;

  @override
  ConsumerState<_LinkLeadSheet> createState() => _LinkLeadSheetState();
}

class _LinkLeadSheetState extends ConsumerState<_LinkLeadSheet> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<RmsCandidate> _candidates = const [];
  bool _searching = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onQuery(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      final q = value.trim();
      if (q.isEmpty) {
        setState(() {
          _candidates = const [];
          _searching = false;
        });
        return;
      }
      setState(() => _searching = true);
      try {
        final list = await ref.read(rmsApiServiceProvider).candidates(q: q);
        if (!mounted) return;
        setState(() {
          _candidates = list;
          _searching = false;
        });
      } catch (e) {
        if (!mounted) return;
        setState(() => _searching = false);
        showAppSnackBar(context, cleanError(e), isError: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Link lead',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            if (widget.currentLeadLabel != null &&
                widget.currentLeadLabel!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('Current: ${widget.currentLeadLabel}'),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              decoration: InputDecoration(
                labelText: 'Search leads',
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : const Icon(Icons.search),
              ),
              onChanged: _onQuery,
            ),
            const SizedBox(height: 8),
            ..._candidates.take(10).map(
                  (c) => ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(c.label),
                    subtitle: Text(
                      [
                        if (c.mobile.isNotEmpty) c.mobile,
                        if (c.email.isNotEmpty) c.email,
                      ].join(' · '),
                    ),
                    onTap: () =>
                        Navigator.pop(context, _LinkResult(c.leadId)),
                  ),
                ),
            if (widget.currentLeadId != null &&
                widget.currentLeadId!.isNotEmpty)
              TextButton(
                onPressed: () =>
                    Navigator.pop(context, const _LinkResult(null)),
                child: const Text('Unlink lead'),
              ),
          ],
        ),
      ),
    );
  }
}
