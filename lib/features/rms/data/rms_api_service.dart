import 'dart:typed_data';

import 'package:solar_sales/core/network/api_endpoints.dart';
import 'package:solar_sales/core/network/api_service.dart';
import 'package:solar_sales/features/rms/data/models/rms_models.dart';

class RmsApiService {
  RmsApiService(this._api);

  final ApiService _api;

  Future<RmsStatus> status() async {
    final res = await _api.get(ApiEndpoints.rmsStatus);
    return RmsStatus.fromJson(_unwrapMap(res));
  }

  Future<String> saveCredentialsMessage(Map<String, dynamic> body) async {
    final res = await _api.post(ApiEndpoints.rmsCredentials, body);
    if (res is Map) {
      final msg = res['message']?.toString();
      if (msg != null && msg.isNotEmpty) return msg;
    }
    return 'Cloud connected';
  }

  Future<RmsOverview> overview({String? search}) async {
    final res = await _api.get(
      ApiEndpoints.rmsOverview,
      queryParams: {
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    return RmsOverview.fromJson(_unwrapMap(res));
  }

  Future<RmsPlant> plant({
    required String loggerSn,
    String? date,
    String? oem,
  }) async {
    final res = await _api.get(
      ApiEndpoints.rmsPlant(loggerSn),
      queryParams: {
        if (date != null && date.isNotEmpty) 'date': date,
        if (oem != null && oem.isNotEmpty) 'oem': oem,
      },
    );
    return RmsPlant.fromJson(_unwrapMap(res));
  }

  Future<RmsRegisterResult> register(Map<String, dynamic> body) async {
    final res = await _api.post(ApiEndpoints.rmsRegister, body);
    if (res is Map) {
      return RmsRegisterResult.fromJson(Map<String, dynamic>.from(res));
    }
    return const RmsRegisterResult(message: 'Registered');
  }

  Future<RmsPlant> linkPlant({
    required String loggerSn,
    required String? leadId,
    required String oem,
  }) async {
    final res = await _api.post(ApiEndpoints.rmsPlantLink(loggerSn), {
      'lead_id': leadId,
      'oem': oem,
    });
    return RmsPlant.fromJson(_unwrapMap(res));
  }

  Future<List<RmsCandidate>> candidates({String? q}) async {
    final res = await _api.get(
      ApiEndpoints.rmsCandidates,
      queryParams: {
        if (q != null && q.trim().isNotEmpty) 'q': q.trim(),
      },
    );
    return _unwrapList(res)
        .whereType<Map>()
        .map((e) => RmsCandidate.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
  }

  Future<Uint8List> report({required String format}) async {
    return _api.getBytes(
      ApiEndpoints.rmsReport,
      queryParams: {'format': format},
    );
  }

  // —— Customer portal ——

  Future<RmsOverview> customerMonitoring() async {
    final res = await _api.get(ApiEndpoints.customerMonitoring);
    return RmsOverview.fromJson(_unwrapMap(res));
  }

  Future<RmsPlant> customerPlant({
    required String loggerSn,
    String? date,
    String? oem,
  }) async {
    final res = await _api.get(
      ApiEndpoints.customerMonitoringPlant(loggerSn),
      queryParams: {
        if (date != null && date.isNotEmpty) 'date': date,
        if (oem != null && oem.isNotEmpty) 'oem': oem,
      },
    );
    return RmsPlant.fromJson(_unwrapMap(res));
  }

  Future<Uint8List> customerReport({required String format}) async {
    return _api.getBytes(
      ApiEndpoints.customerMonitoringReport,
      queryParams: {'format': format},
    );
  }

  Map<String, dynamic> _unwrapMap(dynamic res) {
    if (res is Map) {
      final data = res['data'];
      if (data is Map) return Map<String, dynamic>.from(data);
      return Map<String, dynamic>.from(res);
    }
    return <String, dynamic>{};
  }

  List<dynamic> _unwrapList(dynamic res) {
    if (res is List) return res;
    if (res is Map) {
      final data = res['data'];
      if (data is List) return data;
    }
    return const [];
  }
}
