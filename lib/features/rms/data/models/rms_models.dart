import 'package:solar_sales/shared/utils/formatters.dart';

double? _asDoubleOrNull(dynamic value) {
  if (value == null) return null;
  return asNum(value)?.toDouble();
}

int? _asIntOrNull(dynamic value) {
  if (value == null) return null;
  return asNum(value)?.toInt();
}

/// IST calendar day `YYYY-MM-DD` (UTC+05:30).
String rmsIstDateString([DateTime? instant]) {
  final utc = (instant ?? DateTime.now()).toUtc();
  final ist = utc.add(const Duration(hours: 5, minutes: 30));
  final m = ist.month.toString().padLeft(2, '0');
  final d = ist.day.toString().padLeft(2, '0');
  return '${ist.year}-$m-$d';
}

String formatRmsNumber(num? value, {int fractionDigits = 1}) {
  if (value == null) return '—';
  if (value == value.roundToDouble()) {
    return value.toInt().toString();
  }
  return value.toStringAsFixed(fractionDigits);
}

class RmsBrand {
  const RmsBrand({
    required this.id,
    required this.label,
    this.short = '',
    this.loginHint = '',
    this.extraFields = const [],
  });

  final String id;
  final String label;
  final String short;
  final String loginHint;
  final List<String> extraFields;

  factory RmsBrand.fromJson(Map<String, dynamic> json) {
    final extras = <String>[];
    final raw = json['extra_fields'];
    if (raw is List) {
      for (final e in raw) {
        final s = asString(e);
        if (s.isNotEmpty) extras.add(s);
      }
    }
    return RmsBrand(
      id: asString(json['id']),
      label: asString(json['label']),
      short: asString(json['short']),
      loginHint: asString(json['login_hint']),
      extraFields: extras,
    );
  }
}

class RmsOemStatus {
  const RmsOemStatus({
    required this.id,
    required this.label,
    this.short = '',
    this.configured = false,
    this.enabled = false,
    this.email = '',
    this.appId,
  });

  final String id;
  final String label;
  final String short;
  final bool configured;
  final bool enabled;
  final String email;
  final String? appId;

  factory RmsOemStatus.fromJson(Map<String, dynamic> json) {
    return RmsOemStatus(
      id: asString(json['id']),
      label: asString(json['label']),
      short: asString(json['short']),
      configured: asBool(json['configured']),
      enabled: asBool(json['enabled']),
      email: asString(json['email']),
      appId: json['app_id'] == null ? null : asString(json['app_id']),
    );
  }
}

class RmsStatus {
  const RmsStatus({
    this.configured = false,
    this.canUpdate = false,
    this.brands = const [],
    this.oems = const [],
  });

  final bool configured;
  final bool canUpdate;
  final List<RmsBrand> brands;
  final List<RmsOemStatus> oems;

  factory RmsStatus.fromJson(Map<String, dynamic> json) {
    return RmsStatus(
      configured: asBool(json['configured']),
      canUpdate: asBool(json['can_update']),
      brands: _mapList(json['brands'], RmsBrand.fromJson),
      oems: _mapList(json['oems'], RmsOemStatus.fromJson),
    );
  }
}

class RmsSummary {
  const RmsSummary({
    this.plants = 0,
    this.online = 0,
    this.offline = 0,
    this.liveKw = 0,
    this.todayKwh = 0,
    this.monthKwh = 0,
    this.lifetimeKwh = 0,
    this.capacityKw = 0,
    this.peakHoursToday = 0,
    this.lowGeneration = 0,
  });

  final int plants;
  final int online;
  final int offline;
  final double liveKw;
  final double todayKwh;
  final double monthKwh;
  final double lifetimeKwh;
  final double capacityKw;
  final double peakHoursToday;
  final int lowGeneration;

  factory RmsSummary.fromJson(Map<String, dynamic> json) {
    return RmsSummary(
      plants: asInt(json['plants']),
      online: asInt(json['online']),
      offline: asInt(json['offline']),
      liveKw: asDouble(json['live_kw']),
      todayKwh: asDouble(json['today_kwh']),
      monthKwh: asDouble(json['month_kwh']),
      lifetimeKwh: asDouble(json['lifetime_kwh']),
      capacityKw: asDouble(json['capacity_kw']),
      peakHoursToday: asDouble(json['peak_hours_today']),
      lowGeneration: asInt(json['low_generation']),
    );
  }
}

class RmsChartPoint {
  const RmsChartPoint({
    required this.label,
    this.recordedAt,
    this.solarPowerKw,
    this.energyKwh,
  });

  final String label;
  final String? recordedAt;
  final double? solarPowerKw;
  final double? energyKwh;

  factory RmsChartPoint.fromJson(Map<String, dynamic> json) {
    return RmsChartPoint(
      label: asString(json['label']),
      recordedAt:
          json['recorded_at'] == null ? null : asString(json['recorded_at']),
      solarPowerKw: _asDoubleOrNull(json['solar_power_kw']),
      energyKwh: _asDoubleOrNull(json['energy_kwh']),
    );
  }
}

class RmsCharts {
  const RmsCharts({
    this.daily = const [],
    this.monthly = const [],
    this.yearly = const [],
    this.total = const [],
  });

  final List<RmsChartPoint> daily;
  final List<RmsChartPoint> monthly;
  final List<RmsChartPoint> yearly;
  final List<RmsChartPoint> total;

  factory RmsCharts.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const RmsCharts();
    return RmsCharts(
      daily: _mapList(json['daily'], RmsChartPoint.fromJson),
      monthly: _mapList(json['monthly'], RmsChartPoint.fromJson),
      yearly: _mapList(json['yearly'], RmsChartPoint.fromJson),
      total: _mapList(json['total'], RmsChartPoint.fromJson),
    );
  }
}

class RmsUtlPlant {
  const RmsUtlPlant({
    this.plantId = '',
    this.plantName = '',
    this.capacityKw,
    this.location = '',
    this.tiltAngle,
    this.azimuth,
    this.systemType = '',
    this.onGridDate = '',
  });

  final String plantId;
  final String plantName;
  final double? capacityKw;
  final String location;
  final double? tiltAngle;
  final double? azimuth;
  final String systemType;
  final String onGridDate;

  factory RmsUtlPlant.fromJson(Map<String, dynamic> json) {
    return RmsUtlPlant(
      plantId: asString(json['plant_id']),
      plantName: asString(json['plant_name']),
      capacityKw: _asDoubleOrNull(json['capacity_kw']),
      location: asString(json['location']),
      tiltAngle: _asDoubleOrNull(json['tilt_angle']),
      azimuth: _asDoubleOrNull(json['azimuth']),
      systemType: asString(json['system_type']),
      onGridDate: asString(json['on_grid_date']),
    );
  }
}

class RmsLinkedLead {
  const RmsLinkedLead({
    this.leadId = '',
    this.leadCode = '',
    this.fullName = '',
    this.email = '',
    this.mobile = '',
    this.status = '',
    this.city = '',
    this.capacity = '',
    this.inverterSerialNumber = '',
    this.customerId = '',
  });

  final String leadId;
  final String leadCode;
  final String fullName;
  final String email;
  final String mobile;
  final String status;
  final String city;
  final String capacity;
  final String inverterSerialNumber;
  final String customerId;

  factory RmsLinkedLead.fromJson(Map<String, dynamic> json) {
    return RmsLinkedLead(
      leadId: asString(json['lead_id']),
      leadCode: asString(json['lead_code']),
      fullName: asString(json['full_name']),
      email: asString(json['email']),
      mobile: asString(json['mobile']),
      status: asString(json['status']),
      city: asString(json['city']),
      capacity: asString(json['capacity']),
      inverterSerialNumber: asString(json['inverter_serial_number']),
      customerId: asString(json['customer_id']),
    );
  }
}

class RmsPlant {
  const RmsPlant({
    this.id = '',
    this.oem = '',
    this.oemLabel = '',
    this.loggerSn = '',
    this.inverterSn = '',
    this.deviceType = '',
    this.status = 'unknown',
    this.lastSeenAt,
    this.solarPowerKw,
    this.dailyKwh,
    this.monthKwh,
    this.lifetimeKwh,
    this.acVoltage,
    this.acCurrent,
    this.dcVoltage,
    this.dcCurrent,
    this.gridStatus = '',
    this.peakHoursToday,
    this.powerNormalized,
    this.capacityKw,
    this.plantName = '',
    this.location = '',
    this.onGridStatus = '',
    this.expectedKwh,
    this.generationHealth = 'unknown',
    this.generationRatio,
    this.utlPlant,
    this.plant,
    this.date,
    this.samplesToday,
    this.chart = const [],
    this.charts = const RmsCharts(),
  });

  final String id;
  final String oem;
  final String oemLabel;
  final String loggerSn;
  final String inverterSn;
  final String deviceType;
  final String status;
  final String? lastSeenAt;
  final double? solarPowerKw;
  final double? dailyKwh;
  final double? monthKwh;
  final double? lifetimeKwh;
  final double? acVoltage;
  final double? acCurrent;
  final double? dcVoltage;
  final double? dcCurrent;
  final String gridStatus;
  final double? peakHoursToday;
  final double? powerNormalized;
  final double? capacityKw;
  final String plantName;
  final String location;
  final String onGridStatus;
  final double? expectedKwh;
  final String generationHealth;
  final int? generationRatio;
  final RmsUtlPlant? utlPlant;
  final RmsLinkedLead? plant;
  final String? date;
  final int? samplesToday;
  final List<RmsChartPoint> chart;
  final RmsCharts charts;

  String get listKey => '$oem:${id.isNotEmpty ? id : loggerSn}';

  String get customerLabel {
    final name = plant?.fullName.trim() ?? '';
    if (name.isNotEmpty) return name;
    if (plantName.trim().isNotEmpty) return plantName.trim();
    return loggerSn.isNotEmpty ? loggerSn : 'Plant';
  }

  bool get isLowGeneration => generationHealth == 'low';

  factory RmsPlant.fromJson(Map<String, dynamic> json) {
    RmsUtlPlant? utl;
    final utlRaw = json['utl_plant'];
    if (utlRaw is Map) {
      utl = RmsUtlPlant.fromJson(Map<String, dynamic>.from(utlRaw));
    }
    RmsLinkedLead? linked;
    final plantRaw = json['plant'];
    if (plantRaw is Map) {
      linked = RmsLinkedLead.fromJson(Map<String, dynamic>.from(plantRaw));
    }
    Map<String, dynamic>? chartsRaw;
    final c = json['charts'];
    if (c is Map) chartsRaw = Map<String, dynamic>.from(c);

    return RmsPlant(
      id: asString(json['id']),
      oem: asString(json['oem']),
      oemLabel: asString(json['oem_label']),
      loggerSn: asString(json['logger_sn']),
      inverterSn: asString(json['inverter_sn']),
      deviceType: asString(json['device_type']),
      status: asString(json['status'], 'unknown'),
      lastSeenAt:
          json['last_seen_at'] == null ? null : asString(json['last_seen_at']),
      solarPowerKw: _asDoubleOrNull(json['solar_power_kw']),
      dailyKwh: _asDoubleOrNull(json['daily_kwh']),
      monthKwh: _asDoubleOrNull(json['month_kwh']),
      lifetimeKwh: _asDoubleOrNull(json['lifetime_kwh']),
      acVoltage: _asDoubleOrNull(json['ac_voltage']),
      acCurrent: _asDoubleOrNull(json['ac_current']),
      dcVoltage: _asDoubleOrNull(json['dc_voltage']),
      dcCurrent: _asDoubleOrNull(json['dc_current']),
      gridStatus: asString(json['grid_status']),
      peakHoursToday: _asDoubleOrNull(json['peak_hours_today']),
      powerNormalized: _asDoubleOrNull(json['power_normalized']),
      capacityKw: _asDoubleOrNull(json['capacity_kw']),
      plantName: asString(json['plant_name']),
      location: asString(json['location']),
      onGridStatus: asString(json['on_grid_status']),
      expectedKwh: _asDoubleOrNull(json['expected_kwh']),
      generationHealth: asString(json['generation_health'], 'unknown'),
      generationRatio: _asIntOrNull(json['generation_ratio']),
      utlPlant: utl,
      plant: linked,
      date: json['date'] == null ? null : asString(json['date']),
      samplesToday: _asIntOrNull(json['samples_today']),
      chart: _mapList(json['chart'], RmsChartPoint.fromJson),
      charts: RmsCharts.fromJson(chartsRaw),
    );
  }
}

class RmsOverview {
  const RmsOverview({
    this.configured = false,
    this.oems = const [],
    this.summary = const RmsSummary(),
    this.fleetChart = const [],
    this.plants = const [],
  });

  final bool configured;
  final List<RmsOemStatus> oems;
  final RmsSummary summary;
  final List<RmsChartPoint> fleetChart;
  final List<RmsPlant> plants;

  factory RmsOverview.fromJson(Map<String, dynamic> json) {
    return RmsOverview(
      configured: asBool(json['configured']),
      oems: _mapList(json['oems'], RmsOemStatus.fromJson),
      summary: RmsSummary.fromJson(
        json['summary'] is Map
            ? Map<String, dynamic>.from(json['summary'] as Map)
            : const {},
      ),
      fleetChart: _mapList(json['fleet_chart'], RmsChartPoint.fromJson),
      plants: _mapList(json['plants'], RmsPlant.fromJson),
    );
  }
}

class RmsCandidate {
  const RmsCandidate({
    required this.leadId,
    this.leadCode = '',
    this.fullName = '',
    this.email = '',
    this.mobile = '',
    this.inverterSerialNumber = '',
  });

  final String leadId;
  final String leadCode;
  final String fullName;
  final String email;
  final String mobile;
  final String inverterSerialNumber;

  factory RmsCandidate.fromJson(Map<String, dynamic> json) {
    return RmsCandidate(
      leadId: asString(json['lead_id']),
      leadCode: asString(json['lead_code']),
      fullName: asString(json['full_name']),
      email: asString(json['email']),
      mobile: asString(json['mobile']),
      inverterSerialNumber: asString(json['inverter_serial_number']),
    );
  }

  String get label {
    final code = leadCode.trim();
    final name = fullName.trim();
    if (code.isNotEmpty && name.isNotEmpty) return '$code · $name';
    if (name.isNotEmpty) return name;
    if (code.isNotEmpty) return code;
    return leadId;
  }
}

class RmsRegisterResult {
  const RmsRegisterResult({
    this.plant,
    this.customer,
    this.loginEmail,
    this.loginPassword,
    this.message = '',
  });

  final RmsPlant? plant;
  final Map<String, dynamic>? customer;
  final String? loginEmail;
  final String? loginPassword;
  final String message;

  factory RmsRegisterResult.fromJson(Map<String, dynamic> json) {
    RmsPlant? plant;
    final data = json['data'];
    if (data is Map) {
      plant = RmsPlant.fromJson(Map<String, dynamic>.from(data));
    }
    Map<String, dynamic>? customer;
    final c = json['customer'];
    if (c is Map) customer = Map<String, dynamic>.from(c);
    String? email;
    String? password;
    final creds = json['login_credentials'];
    if (creds is Map) {
      email = asString(creds['email']);
      final p = asString(creds['password']);
      password = p.isEmpty ? null : p;
    }
    return RmsRegisterResult(
      plant: plant,
      customer: customer,
      loginEmail: email,
      loginPassword: password,
      message: asString(json['message']),
    );
  }
}

List<T> _mapList<T>(
  dynamic raw,
  T Function(Map<String, dynamic>) fromJson,
) {
  if (raw is! List) return const [];
  return raw
      .whereType<Map>()
      .map((e) => fromJson(Map<String, dynamic>.from(e)))
      .toList(growable: false);
}
