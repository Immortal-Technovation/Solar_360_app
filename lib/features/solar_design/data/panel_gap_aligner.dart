import 'dart:math' as math;

/// Closes accidental gaps between panels on each roof by snapping centres onto
/// the roof's row/facing grid (same local frame as the web designer:
/// x = metres east, y = metres north).
///
/// Used when WebView drag rejects small nudges with "Overlaps another panel".
class PanelGapAligner {
  PanelGapAligner._();

  /// Returns a new `design` map with panel lat/lng snapped, or the input if
  /// nothing changed / inputs were incomplete.
  static Map<String, dynamic> align(
    Map<String, dynamic> design, {
    required double centerLat,
    required double centerLng,
  }) {
    final roofsRaw = design['roofs'];
    final panelsRaw = design['panels'];
    final module = design['module'];
    if (roofsRaw is! List || panelsRaw is! List || module is! Map) {
      return design;
    }

    final widthM = _num(module['width_m'], fallback: 1.134);
    final lengthM = _num(module['length_m'], fallback: 2.278);
    if (widthM <= 0.2 || lengthM <= 0.2) return design;

    final roofs = roofsRaw.whereType<Map>().toList();
    if (roofs.isEmpty) return design;

    final panels = panelsRaw
        .whereType<Map>()
        .map((p) => Map<String, dynamic>.from(p))
        .toList();
    if (panels.isEmpty) return design;

    var changed = false;
    for (final roof in roofs) {
      final roofId = '${roof['id'] ?? ''}';
      if (roofId.isEmpty) continue;
      final roofPanels =
          panels.where((p) => '${p['roof_id'] ?? ''}' == roofId).toList();
      if (roofPanels.length < 2) continue;

      final az = _num(roof['azimuth_deg'], fallback: 180) * math.pi / 180;
      final facing = _Vec(math.sin(az), math.cos(az));
      final row = _Vec(math.cos(az), -math.sin(az));
      final tilt = _num(roof['tilt_deg'], fallback: 0) * math.pi / 180;
      final portrait = '${roof['orientation'] ?? 'portrait'}' != 'landscape';
      final along = portrait ? widthM : lengthM;
      final slope = portrait ? lengthM : widthM;
      final depth = slope * math.cos(tilt).abs().clamp(0.05, 1.0);
      final colGap = _num(roof['col_gap_m'], fallback: 0);
      final rowGap = _num(roof['row_gap_m'], fallback: 0);
      // Match web pitch: panel size + configured gap (never below 1 cm).
      final pitchU = math.max(0.05, along + colGap);
      final pitchV = math.max(0.05, depth + rowGap);

      final locals = <_PanelLocal>[];
      for (final p in roofPanels) {
        final lat = _numOrNull(p['lat']);
        final lng = _numOrNull(p['lng']);
        if (lat == null || lng == null) continue;
        final xy = _toLocal(lat, lng, centerLat, centerLng);
        final u = xy.x * row.x + xy.y * row.y;
        final v = xy.x * facing.x + xy.y * facing.y;
        locals.add(_PanelLocal(panel: p, u: u, v: v));
      }
      if (locals.length < 2) continue;

      // Cluster into rows by facing coordinate.
      locals.sort((a, b) => a.v.compareTo(b.v));
      final rows = <List<_PanelLocal>>[];
      for (final p in locals) {
        if (rows.isEmpty) {
          rows.add([p]);
          continue;
        }
        final rowList = rows.last;
        final rowV =
            rowList.map((e) => e.v).reduce((a, b) => a + b) / rowList.length;
        if ((p.v - rowV).abs() <= pitchV * 0.45) {
          rowList.add(p);
        } else {
          rows.add([p]);
        }
      }

      // Snap each row's V to the mean, then pack U tightly from the leftmost.
      for (final rowList in rows) {
        rowList.sort((a, b) => a.u.compareTo(b.u));
        final meanV =
            rowList.map((e) => e.v).reduce((a, b) => a + b) / rowList.length;
        final snappedV = (meanV / pitchV).round() * pitchV;
        // Keep relative order; close gaps by placing on a contiguous U grid
        // anchored at the first panel's snapped U.
        final u0 = (rowList.first.u / pitchU).round() * pitchU;
        for (var i = 0; i < rowList.length; i++) {
          final snappedU = u0 + i * pitchU;
          final world = _Vec(
            row.x * snappedU + facing.x * snappedV,
            row.y * snappedU + facing.y * snappedV,
          );
          final ll = _toLatLng(world.x, world.y, centerLat, centerLng);
          final panel = rowList[i].panel;
          final oldLat = _numOrNull(panel['lat']);
          final oldLng = _numOrNull(panel['lng']);
          final newLat = _round7(ll.lat);
          final newLng = _round7(ll.lng);
          if (oldLat == null ||
              oldLng == null ||
              (oldLat - newLat).abs() > 1e-8 ||
              (oldLng - newLng).abs() > 1e-8) {
            panel['lat'] = newLat;
            panel['lng'] = newLng;
            panel['manual'] = true;
            changed = true;
          }
        }
      }
    }

    if (!changed) return design;
    return {
      ...design,
      'panels': panels,
    };
  }

  static _Vec _toLocal(
    double lat,
    double lng,
    double centerLat,
    double centerLng,
  ) {
    final cosLat = math.cos(centerLat * math.pi / 180);
    return _Vec(
      (lng - centerLng) * 111320 * cosLat,
      (lat - centerLat) * 110540,
    );
  }

  static ({double lat, double lng}) _toLatLng(
    double x,
    double y,
    double centerLat,
    double centerLng,
  ) {
    final cosLat = math.cos(centerLat * math.pi / 180);
    return (
      lat: centerLat + y / 110540,
      lng: centerLng + x / (111320 * cosLat),
    );
  }

  static double _round7(double v) => (v * 1e7).round() / 1e7;

  static double _num(dynamic v, {required double fallback}) {
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? fallback;
  }

  static double? _numOrNull(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('$v');
  }
}

class _Vec {
  const _Vec(this.x, this.y);
  final double x;
  final double y;
}

class _PanelLocal {
  _PanelLocal({required this.panel, required this.u, required this.v});
  final Map<String, dynamic> panel;
  final double u;
  final double v;
}
