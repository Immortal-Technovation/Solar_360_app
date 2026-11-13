import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:solar_sales/core/theme/app_design.dart';
import 'package:solar_sales/core/utils/file_download.dart';
import 'package:solar_sales/features/auth/presentation/providers/auth_provider.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/features/rms/presentation/providers/rms_providers.dart';
import 'package:solar_sales/features/rms/presentation/rms_access.dart';
import 'package:solar_sales/features/rms/presentation/screens/rms_plant_detail_screen.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_connect_cloud_sheet.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_kpi_row.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_plant_tile.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_power_chart.dart';
import 'package:solar_sales/features/rms/presentation/widgets/rms_register_user_sheet.dart';
import 'package:solar_sales/shared/utils/app_snackbar.dart';
import 'package:solar_sales/shared/utils/formatters.dart';
import 'package:solar_sales/shared/widgets/app_bar.dart';
import 'package:solar_sales/shared/widgets/async_states.dart';

class RmsMonitoringScreen extends ConsumerStatefulWidget {
  const RmsMonitoringScreen({super.key});

  @override
  ConsumerState<RmsMonitoringScreen> createState() =>
      _RmsMonitoringScreenState();
}

class _RmsMonitoringScreenState extends ConsumerState<RmsMonitoringScreen> {
  final _search = TextEditingController();
  bool _bootstrapped = false;
  bool _downloading = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _bootstrapped) return;
      _bootstrapped = true;
      try {
        await ref.read(authProvider.notifier).refreshPermissions();
      } catch (_) {}
      if (!mounted) return;
      if (RmsAccess.canRead(ref.read(authProvider))) {
        await ref.read(rmsHomeProvider.notifier).bootstrap();
      }
    });
  }

  Future<void> _openPlant(RmsPlant plant) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RmsPlantDetailScreen(
          loggerSn: plant.loggerSn,
          oem: plant.oem,
        ),
        settings: const RouteSettings(name: '/solar/monitoring/plant'),
      ),
    );
    if (!mounted) return;
    await ref.read(rmsHomeProvider.notifier).refresh();
  }

  Future<void> _connectCloud() async {
    final state = ref.read(rmsHomeProvider);
    final body = await showRmsConnectCloudSheet(context, status: state.status);
    if (body == null || !mounted) return;
    try {
      final message =
          await ref.read(rmsHomeProvider.notifier).connectCloud(body);
      if (!mounted) return;
      showAppSnackBar(context, message);
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, cleanError(e), isError: true);
    }
  }

  Future<void> _registerUser() async {
    final state = ref.read(rmsHomeProvider);
    final body = await showRmsRegisterUserSheet(context, status: state.status);
    if (body == null || !mounted) return;
    try {
      final result =
          await ref.read(rmsHomeProvider.notifier).registerUser(body);
      if (!mounted) return;
      final msg = result.message.isNotEmpty
          ? result.message
          : 'Customer and plant registered';
      showAppSnackBar(context, msg);
      if (result.loginPassword != null && result.loginPassword!.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Portal login (show once)'),
            content: Text(
              'Email: ${result.loginEmail ?? body['email']}\n'
              'Password: ${result.loginPassword}\n\n'
              'Send this to the customer. It is not stored in the app.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Done'),
              ),
            ],
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, cleanError(e), isError: true);
    }
  }

  Future<void> _downloadReport(String format) async {
    if (_downloading) return;
    setState(() => _downloading = true);
    try {
      final bytes =
          await ref.read(rmsHomeProvider.notifier).downloadReport(format);
      final name = format == 'pdf'
          ? 'solar-generation.pdf'
          : 'solar-generation.xlsx';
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
    final auth = ref.watch(authProvider);
    final scheme = Theme.of(context).colorScheme;

    if (!RmsAccess.canRead(auth)) {
      return const Scaffold(
        appBar: AppAppBar(title: 'Monitoring'),
        body: EmptyState(
          title: 'No access',
          subtitle: 'You need rms.read permission to open Monitoring.',
          icon: Icons.lock_outline,
        ),
      );
    }

    final state = ref.watch(rmsHomeProvider);
    final canUpdate = state.canUpdate;
    final overview = state.overview;
    final summary = overview.summary;

    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      appBar: AppAppBar(
        title: 'Monitoring',
        subtitle: 'Live inverter fleet',
        actions: [
          if (canUpdate)
            IconButton(
              tooltip: 'Connect cloud',
              onPressed: _connectCloud,
              icon: const Icon(Icons.cloud_sync_outlined),
            ),
          if (canUpdate)
            IconButton(
              tooltip: 'Register user',
              onPressed: _registerUser,
              icon: const Icon(Icons.person_add_alt_1_outlined),
            ),
          PopupMenuButton<String>(
            tooltip: 'Report',
            enabled: !_downloading,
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
        onRefresh: () => ref.read(rmsHomeProvider.notifier).refresh(),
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
                  RmsKpiRow(summary: summary),
                  if (summary.lowGeneration > 0) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFD97706).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(
                          color:
                              const Color(0xFFD97706).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Text(
                        '${summary.lowGeneration} plant${summary.lowGeneration == 1 ? '' : 's'} generating far below expected today.',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFFB45309),
                            ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Text(
                    'Fleet power today',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                  ),
                  const SizedBox(height: 8),
                  RmsPowerChart(
                    points: overview.fleetChart,
                    mode: RmsChartMode.powerKw,
                    emptyLabel: overview.configured
                        ? 'No fleet samples yet today'
                        : 'Connect an inverter cloud to see live fleet power',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Online ${summary.online} · Offline ${summary.offline}',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _search,
                    decoration: InputDecoration(
                      hintText: 'Search customer, logger SN, brand…',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: state.searchInput.isEmpty
                          ? null
                          : IconButton(
                              onPressed: () {
                                _search.clear();
                                ref
                                    .read(rmsHomeProvider.notifier)
                                    .setSearchInput('');
                              },
                              icon: const Icon(Icons.clear),
                            ),
                    ),
                    onChanged: (v) =>
                        ref.read(rmsHomeProvider.notifier).setSearchInput(v),
                  ),
                  const SizedBox(height: 16),
                  if (overview.plants.isEmpty)
                    EmptyState(
                      title: overview.configured
                          ? 'No plants match'
                          : 'No customer plants yet',
                      subtitle: overview.configured
                          ? 'Try a different search.'
                          : 'Connect the inverter cloud, then register each customer with brand, logger SN, email, and password.',
                      icon: Icons.solar_power_outlined,
                      action: canUpdate
                          ? FilledButton.tonal(
                              onPressed: overview.configured
                                  ? _registerUser
                                  : _connectCloud,
                              child: Text(
                                overview.configured
                                    ? 'Register user'
                                    : 'Connect cloud',
                              ),
                            )
                          : null,
                    )
                  else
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
              ),
      ),
    );
  }
}
