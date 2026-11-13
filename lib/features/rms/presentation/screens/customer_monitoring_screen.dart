import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:solar_sales/core/theme/app_design.dart';
import 'package:solar_sales/core/utils/file_download.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/features/rms/presentation/providers/rms_providers.dart';
import 'package:solar_sales/features/rms/presentation/screens/rms_plant_detail_screen.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_kpi_row.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_plant_tile.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_power_chart.dart';
import 'package:solar_sales/shared/utils/app_snackbar.dart';
import 'package:solar_sales/shared/utils/formatters.dart';
import 'package:solar_sales/shared/widgets/app_bar.dart';
import 'package:solar_sales/shared/widgets/async_states.dart';

class CustomerMonitoringScreen extends ConsumerStatefulWidget {
  const CustomerMonitoringScreen({super.key});

  @override
  ConsumerState<CustomerMonitoringScreen> createState() =>
      _CustomerMonitoringScreenState();
}

class _CustomerMonitoringScreenState
    extends ConsumerState<CustomerMonitoringScreen> {
  bool _bootstrapped = false;
  bool _downloading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _bootstrapped) return;
      _bootstrapped = true;
      await ref.read(customerRmsHomeProvider.notifier).bootstrap();
    });
  }

  Future<void> _openPlant(RmsPlant plant) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RmsPlantDetailScreen(
          loggerSn: plant.loggerSn,
          oem: plant.oem,
          isCustomer: true,
        ),
        settings: const RouteSettings(name: '/customer/monitoring/plant'),
      ),
    );
    if (!mounted) return;
    await ref.read(customerRmsHomeProvider.notifier).refresh();
  }

  Future<void> _downloadReport(String format) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final bytes = await ref
          .read(customerRmsHomeProvider.notifier)
          .downloadReport(format);
      final name = format == 'pdf'
          ? 'my-solar-generation.pdf'
          : 'my-solar-generation.xlsx';
      await saveBytesAsDownload(bytes: bytes, fileName: name);
      if (!mounted) return;
      showAppSnackBar(context, 'Saved $name');
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, cleanError(e), isError: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.watch(customerRmsHomeProvider);
    final overview = state.overview;
    final summary = overview.summary;

    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppAppBar(
        title: 'My plant',
        subtitle: 'Your generation',
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Report',
            enabled: !_downloading && overview.plants.isNotEmpty,
            onSelected: _downloadReport,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'xlsx', child: Text('Excel report')),
              PopupMenuItem(value: 'pdf', child: Text('PDF report')),
            ],
            icon: _downloading
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () =>
            ref.read(customerRmsHomeProvider.notifier).refresh(),
        child: state.isLoading && overview.plants.isEmpty
            ? ListView(
                children: const [
                  SizedBox(height: 120),
                  Center(child: CircularProgressIndicator()),
                ],
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  if (state.error != null) ...[
                    Text(
                      state.error!,
                      style: TextStyle(color: scheme.error),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (overview.plants.isEmpty)
                    const EmptyState(
                      title: 'No plant linked',
                      subtitle:
                          'No plant linked to this login. Ask your installer to register your logger SN.',
                      icon: Icons.solar_power_outlined,
                    )
                  else ...[
                    RmsKpiRow(summary: summary),
                    if (summary.lowGeneration > 0) ...[
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFFD97706).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          border: Border.all(
                            color: const Color(0xFFD97706)
                                .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Text(
                          'Generation is below expected today. Contact your installer if this continues.',
                          style:
                              Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: const Color(0xFFB45309),
                                  ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    Text(
                      'Power today',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                    const SizedBox(height: 8),
                    RmsPowerChart(
                      points: overview.fleetChart,
                      mode: RmsChartMode.powerKw,
                    ),
                    const SizedBox(height: 16),
                    ...overview.plants.map(
                      (p) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: RmsPlantTile(
                          plant: p,
                          onTap: () => _openPlant(p),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }
}
