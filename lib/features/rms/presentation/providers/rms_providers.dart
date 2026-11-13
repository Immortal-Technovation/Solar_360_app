import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:solar_sales/core/providers/network_providers.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/features/rms/data/rms_api_service.dart';
import 'package:solar_sales/shared/utils/formatters.dart';

final rmsApiServiceProvider = Provider<RmsApiService>((ref) {
  return RmsApiService(ref.watch(apiServiceProvider));
});

class RmsHomeState {
  const RmsHomeState({
    this.status = const RmsStatus(),
    this.overview = const RmsOverview(),
    this.isLoading = false,
    this.isRefreshing = false,
    this.searchInput = '',
    this.search = '',
    this.error,
  });

  final RmsStatus status;
  final RmsOverview overview;
  final bool isLoading;
  final bool isRefreshing;
  final String searchInput;
  final String search;
  final String? error;

  bool get canUpdate => status.canUpdate;

  RmsHomeState copyWith({
    RmsStatus? status,
    RmsOverview? overview,
    bool? isLoading,
    bool? isRefreshing,
    String? searchInput,
    String? search,
    String? error,
    bool clearError = false,
  }) {
    return RmsHomeState(
      status: status ?? this.status,
      overview: overview ?? this.overview,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      searchInput: searchInput ?? this.searchInput,
      search: search ?? this.search,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class RmsHomeNotifier extends Notifier<RmsHomeState> {
  Timer? _debounce;

  @override
  RmsHomeState build() {
    ref.onDispose(() => _debounce?.cancel());
    return const RmsHomeState();
  }

  RmsApiService get _api => ref.read(rmsApiServiceProvider);

  Future<void> bootstrap() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final results = await Future.wait([
        _api.status(),
        _api.overview(search: state.search),
      ]);
      state = state.copyWith(
        status: results[0] as RmsStatus,
        overview: results[1] as RmsOverview,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: cleanError(e));
    }
  }

  Future<void> refresh() async {
    if (state.isRefreshing) return;
    state = state.copyWith(isRefreshing: true, clearError: true);
    try {
      final results = await Future.wait([
        _api.status(),
        _api.overview(search: state.search),
      ]);
      state = state.copyWith(
        status: results[0] as RmsStatus,
        overview: results[1] as RmsOverview,
        isRefreshing: false,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        isRefreshing: false,
        isLoading: false,
        error: cleanError(e),
      );
    }
  }

  void setSearchInput(String value) {
    state = state.copyWith(searchInput: value);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      state = state.copyWith(search: value.trim());
      try {
        final overview = await _api.overview(search: state.search);
        state = state.copyWith(overview: overview, clearError: true);
      } catch (e) {
        state = state.copyWith(error: cleanError(e));
      }
    });
  }

  Future<String> connectCloud(Map<String, dynamic> body) async {
    final message = await _api.saveCredentialsMessage(body);
    await refresh();
    return message;
  }

  Future<RmsRegisterResult> registerUser(Map<String, dynamic> body) async {
    final result = await _api.register(body);
    await refresh();
    return result;
  }

  Future<Uint8List> downloadReport(String format) {
    return _api.report(format: format);
  }
}

final rmsHomeProvider =
    NotifierProvider<RmsHomeNotifier, RmsHomeState>(RmsHomeNotifier.new);

class CustomerRmsHomeState {
  const CustomerRmsHomeState({
    this.overview = const RmsOverview(),
    this.isLoading = false,
    this.isRefreshing = false,
    this.error,
  });

  final RmsOverview overview;
  final bool isLoading;
  final bool isRefreshing;
  final String? error;

  CustomerRmsHomeState copyWith({
    RmsOverview? overview,
    bool? isLoading,
    bool? isRefreshing,
    String? error,
    bool clearError = false,
  }) {
    return CustomerRmsHomeState(
      overview: overview ?? this.overview,
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class CustomerRmsHomeNotifier extends Notifier<CustomerRmsHomeState> {
  @override
  CustomerRmsHomeState build() => const CustomerRmsHomeState();

  RmsApiService get _api => ref.read(rmsApiServiceProvider);

  Future<void> bootstrap() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final overview = await _api.customerMonitoring();
      state = state.copyWith(
        overview: overview,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, error: cleanError(e));
    }
  }

  Future<void> refresh() async {
    if (state.isRefreshing) return;
    state = state.copyWith(isRefreshing: true, clearError: true);
    try {
      final overview = await _api.customerMonitoring();
      state = state.copyWith(
        overview: overview,
        isRefreshing: false,
        isLoading: false,
        clearError: true,
      );
    } catch (e) {
      state = state.copyWith(
        isRefreshing: false,
        isLoading: false,
        error: cleanError(e),
      );
    }
  }

  Future<Uint8List> downloadReport(String format) {
    return _api.customerReport(format: format);
  }
}

final customerRmsHomeProvider =
    NotifierProvider<CustomerRmsHomeNotifier, CustomerRmsHomeState>(
  CustomerRmsHomeNotifier.new,
);

class RmsPlantArgs {
  const RmsPlantArgs({
    required this.loggerSn,
    this.oem = '',
    this.isCustomer = false,
  });

  final String loggerSn;
  final String oem;
  final bool isCustomer;

  @override
  bool operator ==(Object other) {
    return other is RmsPlantArgs &&
        other.loggerSn == loggerSn &&
        other.oem == oem &&
        other.isCustomer == isCustomer;
  }

  @override
  int get hashCode => Object.hash(loggerSn, oem, isCustomer);
}

final rmsPlantDetailProvider = FutureProvider.autoDispose
    .family<RmsPlant, ({RmsPlantArgs args, String date})>((ref, key) async {
  final api = ref.watch(rmsApiServiceProvider);
  if (key.args.isCustomer) {
    return api.customerPlant(
      loggerSn: key.args.loggerSn,
      date: key.date,
      oem: key.args.oem.isEmpty ? null : key.args.oem,
    );
  }
  return api.plant(
    loggerSn: key.args.loggerSn,
    date: key.date,
    oem: key.args.oem.isEmpty ? null : key.args.oem,
  );
});
