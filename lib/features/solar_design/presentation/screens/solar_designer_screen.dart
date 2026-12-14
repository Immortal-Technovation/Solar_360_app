import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'package:solar_sales/core/network/api_constants.dart';
import 'package:solar_sales/core/utils/file_download.dart';
import 'package:solar_sales/features/auth/presentation/providers/auth_provider.dart';
import 'package:solar_sales/features/solar_design/data/panel_gap_aligner.dart';
import 'package:solar_sales/features/solar_design/presentation/providers/solar_design_providers.dart';
import 'package:solar_sales/features/solar_design/presentation/screens/solar_design_preview_screen.dart';
import 'package:solar_sales/shared/module/module_access.dart';
import 'package:solar_sales/shared/utils/app_snackbar.dart';
import 'package:solar_sales/shared/utils/pdf_helper.dart';

/// Hosts the CRM SolarDesigner (`/solar/designs/:id`) for full web parity:
/// Map / 3D / Plan / SLD — same React designer as the CRM (WebView).
///
/// Important: do **not** poke the Leaflet DOM on every React re-render.
/// That was clearing roofs/panels when switching tools.
class SolarDesignerScreen extends ConsumerStatefulWidget {
  const SolarDesignerScreen({
    super.key,
    required this.designId,
    this.title = '3D Solar Design',
  });

  final String designId;
  final String title;

  @override
  ConsumerState<SolarDesignerScreen> createState() =>
      _SolarDesignerScreenState();
}

class _SolarDesignerScreenState extends ConsumerState<SolarDesignerScreen> {
  WebViewController? _controller;
  var _loading = true;
  var _hostScriptInjected = false;
  var _openingPreview = false;
  var _savingDownload = false;
  var _aligningPanels = false;
  /// Ignores stale bridge errors after a successful save (e.g. revoked blob fetch).
  DateTime? _downloadSucceededAt;
  String? _error;
  String? _token;
  late final String _designerUrl;
  late final Uri _webOrigin;

  @override
  void initState() {
    super.initState();
    _designerUrl = ApiConstants.solarDesignerUrl(widget.designId);
    _webOrigin = Uri.parse(ApiConstants.webAppBaseUrl);
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  Future<void> _bootstrap() async {
    final token =
        (await ref.read(authRepositoryProvider).getStoredToken())?.trim();
    if (!mounted) return;
    if (token == null || token.isEmpty) {
      setState(() {
        _loading = false;
        _error = 'Session expired. Sign in again to open the designer.';
      });
      return;
    }
    _token = token;

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFF5F5F5))
      // Leaflet must own pinch-zoom; WebView zoom steals gestures and breaks the map.
      ..enableZoom(false)
      ..addJavaScriptChannel(
        'Solar360Host',
        onMessageReceived: (message) {
          final msg = message.message.trim();
          if (!mounted) return;
          if (msg == 'close') {
            Navigator.of(context).maybePop();
            return;
          }
          if (msg == 'align-panels') {
            _alignPanelsAndReload();
            return;
          }
          if (msg == 'overlap-hint') {
            showAppSnackBar(
              context,
              'Gap too tight to drag — tap Align panels to close gaps',
            );
            return;
          }
          // Share dialog "Open preview" (target=_blank /p/<code>)
          if (msg.startsWith('preview:')) {
            final url = msg.substring('preview:'.length).trim();
            if (url.isNotEmpty) _openPublicPreview(url);
            return;
          }
          // Designer Report / Plan PNG·SVG / SLD PDF·SVG → blob downloads
          // (Android WebView can't open blob: URLs natively).
          if (msg == 'pdf-status:saving' || msg == 'download-status:saving') {
            showAppSnackBar(context, 'Saving download…');
            return;
          }
          if (msg == 'pdf-status:error' || msg == 'download-status:error') {
            // SVG export can fire a late blob-fetch error after Flutter already
            // saved the file — do not overwrite the success snackbar.
            if (_savingDownload) return;
            final okAt = _downloadSucceededAt;
            if (okAt != null &&
                DateTime.now().difference(okAt) < const Duration(seconds: 4)) {
              return;
            }
            showAppSnackBar(
              context,
              'Could not save the download',
              isError: true,
            );
            return;
          }
          if (msg.startsWith('download:')) {
            _saveDownloadFromWebDesigner(msg.substring('download:'.length));
            return;
          }
          if (msg.startsWith('pdf:')) {
            _saveDownloadFromWebDesigner(msg.substring('pdf:'.length));
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (url) {
            _hostScriptInjected = false;
            if (!mounted) return;
            setState(() {
              _loading = true;
              if (_isLoginUrl(url)) _error = null;
            });
          },
          onPageFinished: (url) async {
            await _ensureSession(url);
            await _injectHostScript(url);
            if (!mounted) return;
            setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (!mounted) return;
            if (error.isForMainFrame == false) return;
            setState(() {
              _loading = false;
              _error = error.description.isNotEmpty
                  ? error.description
                  : 'Could not load the 3D designer.';
            });
          },
          onNavigationRequest: _handleNavigation,
        ),
      );

    _controller = controller;
    if (mounted) setState(() {});
    await _loadBootstrapHtml(controller);
  }

  Future<void> _loadBootstrapHtml(WebViewController controller) async {
    final token = _token;
    if (token == null) return;
    final base = ApiConstants.webAppBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final html = '''
<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8"/>
  <meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover"/>
  <title>Opening designer</title>
  <style>
    body{font-family:system-ui,sans-serif;display:flex;align-items:center;justify-content:center;
      min-height:100vh;margin:0;background:#f5f7f6;color:#334155}
  </style>
</head>
<body>
  <p>Opening 3D rooftop designer…</p>
  <script>
    (function () {
      try {
        localStorage.setItem('LMS_accessToken', ${jsonEncode(token)});
        localStorage.setItem(${jsonEncode(storageModuleKey)}, ${jsonEncode(AppModules.solar)});
      } catch (e) {}
      window.location.replace(${jsonEncode(_designerUrl)});
    })();
  </script>
</body>
</html>
''';
    await controller.loadHtmlString(html, baseUrl: '$base/');
  }

  Future<void> _ensureSession(String url) async {
    final token = _token;
    final controller = _controller;
    if (token == null || controller == null) return;

    await controller.runJavaScript('''
      (function () {
        try {
          localStorage.setItem('LMS_accessToken', ${jsonEncode(token)});
          localStorage.setItem(${jsonEncode(storageModuleKey)}, ${jsonEncode(AppModules.solar)});
        } catch (e) {}
      })();
    ''');

    if (_isLoginUrl(url)) {
      await controller.runJavaScript(
        'window.location.replace(${jsonEncode(_designerUrl)});',
      );
    }
  }

  /// Minimal host glue only. Must not mutate Leaflet layers / remount the map
  /// when the user switches tools (that wiped roofs & auto-filled panels).
  Future<void> _injectHostScript(String url) async {
    final controller = _controller;
    if (controller == null || _hostScriptInjected) return;
    if (_isLoginUrl(url)) return;
    if (!url.contains('/solar/designs/')) return;

    _hostScriptInjected = true;
    // WebView often reports 0 for env(safe-area-inset-*); pass Flutter insets.
    // Prefer viewPadding: on edge-to-edge Android, MediaQuery.padding.top can be 0
    // while the status bar still overlays content (company name under the clock).
    final mq = mounted ? MediaQuery.of(context) : null;
    final viewPad = mq?.viewPadding;
    final topInset = (viewPad?.top ?? mq?.padding.top ?? 0)
        .clamp(0, 64)
        .toStringAsFixed(0);
    final bottomInset = (viewPad?.bottom ?? mq?.padding.bottom ?? 0)
        .clamp(0, 48)
        .toStringAsFixed(0);
    final shortestSide = mq?.size.shortestSide ?? 390;

    await controller.runJavaScript('''
(function () {
  if (window.__solar360Host) return;
  window.__solar360Host = true;

  /**
   * Web Report / Plan / SLD use createObjectURL + <a download>.click().
   * Android WebView navigates to blob: and shows ERR_FILE_NOT_FOUND.
   * Intercept blob downloads (pdf / png / svg) and send bytes to Flutter.
   */
  (function installBlobDownloadBridge() {
    if (window.__solar360PdfBridge) return;
    window.__solar360PdfBridge = true;

    function guessName(filename, blob) {
      var name = (filename || '').trim();
      if (name) return name;
      var type = (blob && blob.type) || '';
      if (type.indexOf('png') !== -1) return 'site-plan.png';
      if (type.indexOf('svg') !== -1) return 'diagram.svg';
      return 'Solar-Design-export.pdf';
    }

    /* —— SLD PDF: rebuild from the live sheet so the page is never blank —— */
    function pdfStrBytes(s) {
      var out = new Uint8Array(s.length);
      for (var i = 0; i < s.length; i++) out[i] = s.charCodeAt(i) & 255;
      return out;
    }
    function pdfConcat(chunks) {
      var total = 0, i;
      for (i = 0; i < chunks.length; i++) total += chunks[i].length;
      var out = new Uint8Array(total), off = 0;
      for (i = 0; i < chunks.length; i++) { out.set(chunks[i], off); off += chunks[i].length; }
      return out;
    }
    function bytesToBase64(bytes) {
      var bin = '', step = 8192;
      for (var i = 0; i < bytes.length; i += step) {
        bin += String.fromCharCode.apply(null, bytes.subarray(i, i + step));
      }
      return btoa(bin);
    }
    function buildJpegPdf(jpeg, wPx, hPx, wMm, hMm) {
      var pw = (wMm * 72 / 25.4).toFixed(3);
      var ph = (hMm * 72 / 25.4).toFixed(3);
      var content = pdfStrBytes('q\\n' + pw + ' 0 0 ' + ph + ' 0 0 cm\\n/Im0 Do\\nQ\\n');
      var objs = [
        pdfStrBytes('1 0 obj\\n<< /Type /Catalog /Pages 2 0 R >>\\nendobj\\n'),
        pdfStrBytes('2 0 obj\\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\\nendobj\\n'),
        pdfStrBytes('3 0 obj\\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ' + pw + ' ' + ph + '] /Contents 4 0 R /Resources << /XObject << /Im0 5 0 R >> /ProcSet [/PDF /ImageC] >> >>\\nendobj\\n'),
        pdfConcat([
          pdfStrBytes('4 0 obj\\n<< /Length ' + content.length + ' >>\\nstream\\n'),
          content,
          pdfStrBytes('\\nendstream\\nendobj\\n')
        ]),
        pdfConcat([
          pdfStrBytes('5 0 obj\\n<< /Type /XObject /Subtype /Image /Width ' + wPx + ' /Height ' + hPx + ' /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ' + jpeg.length + ' >>\\nstream\\n'),
          jpeg,
          pdfStrBytes('\\nendstream\\nendobj\\n')
        ])
      ];
      var header = pdfStrBytes('%PDF-1.4\\n%\\u00e2\\u00e3\\u00cf\\u00d3\\n');
      var chunks = [header], offsets = [], pos = header.length, i;
      for (i = 0; i < objs.length; i++) { offsets.push(pos); chunks.push(objs[i]); pos += objs[i].length; }
      var xref = 'xref\\n0 6\\n0000000000 65535 f \\n';
      for (i = 0; i < offsets.length; i++) {
        var o = String(offsets[i]);
        while (o.length < 10) o = '0' + o;
        xref += o + ' 00000 n \\n';
      }
      xref += 'trailer\\n<< /Size 6 /Root 1 0 R >>\\nstartxref\\n' + pos + '\\n%%EOF\\n';
      chunks.push(pdfStrBytes(xref));
      return pdfConcat(chunks);
    }
    /* —— Vector PDF straight from the SLD SVG (no canvas → fast + never blank) —— */
    var HELV_W = ('278 278 355 556 556 889 667 191 333 333 389 584 278 333 278 278 ' +
      '556 556 556 556 556 556 556 556 556 556 278 278 584 584 584 556 1015 ' +
      '667 667 722 722 667 611 778 722 278 500 667 556 833 722 778 667 778 722 667 611 722 667 944 667 667 611 ' +
      '278 278 278 469 556 333 ' +
      '556 556 500 556 556 278 556 556 222 222 500 222 833 556 556 556 556 333 500 278 556 500 722 500 500 500 ' +
      '334 260 334 584').split(' ');

    function nf(v) { return (Math.round(v * 100000) / 100000).toFixed(5); }
    function pdfChar(code) {
      if (code < 256) return String.fromCharCode(code);
      switch (code) {
        case 8212: return String.fromCharCode(151);
        case 8211: return String.fromCharCode(150);
        case 8230: return String.fromCharCode(133);
        case 8226: return String.fromCharCode(149);
        case 8217: return String.fromCharCode(146);
        case 8216: return String.fromCharCode(145);
        case 8220: return String.fromCharCode(147);
        case 8221: return String.fromCharCode(148);
        case 8722: return '-';
        case 937: return 'Ohm';
        case 916: return 'D';
        case 8776: return '~';
        case 8804: return '<=';
        case 8805: return '>=';
        case 8594: return '->';
        case 8592: return '<-';
        case 8451: return 'C';
        default: return '?';
      }
    }
    function pdfMapText(s) {
      var r = '';
      for (var i = 0; i < s.length; i++) r += pdfChar(s.charCodeAt(i));
      return r;
    }
    function pdfTextWidth(mapped, fs, bold) {
      var w = 0;
      for (var i = 0; i < mapped.length; i++) {
        var code = mapped.charCodeAt(i);
        w += (code >= 32 && code < 127) ? parseFloat(HELV_W[code - 32]) : (code === 151 ? 1000 : 556);
      }
      return w * fs / 1000 * (bold ? 1.07 : 1);
    }
    function pdfEscape(mapped) {
      var BS = String.fromCharCode(92), r = '';
      for (var i = 0; i < mapped.length; i++) {
        var ch = mapped.charAt(i);
        r += (ch === '(' || ch === ')' || ch === BS) ? BS + ch : ch;
      }
      return r;
    }
    function pdfColor(c) {
      if (c === null || c === undefined) return null;
      c = String(c).trim().toLowerCase();
      if (!c || c === 'none' || c === 'transparent') return null;
      if (c === 'white') c = '#fff';
      if (c === 'black' || c === 'currentcolor') c = '#000';
      if (c.charAt(0) === '#') {
        if (c.length === 4) c = '#' + c.charAt(1) + c.charAt(1) + c.charAt(2) + c.charAt(2) + c.charAt(3) + c.charAt(3);
        if (c.length === 7) {
          return (parseInt(c.substr(1, 2), 16) / 255).toFixed(4) + ' ' +
            (parseInt(c.substr(3, 2), 16) / 255).toFixed(4) + ' ' +
            (parseInt(c.substr(5, 2), 16) / 255).toFixed(4);
        }
      }
      var m = c.match(/^rgb\\(([^)]+)\\)/);
      if (m) {
        var p = m[1].split(',');
        return (parseFloat(p[0]) / 255).toFixed(4) + ' ' + (parseFloat(p[1]) / 255).toFixed(4) + ' ' + (parseFloat(p[2]) / 255).toFixed(4);
      }
      return '0 0 0';
    }
    function svgInherit(p, el) {
      var c = { fill: p.fill, stroke: p.stroke, sw: p.sw, dash: p.dash, fs: p.fs, bold: p.bold, anchor: p.anchor };
      var v = el.getAttribute('fill'); if (v !== null) c.fill = v;
      v = el.getAttribute('stroke'); if (v !== null) c.stroke = v;
      v = el.getAttribute('stroke-width'); if (v !== null && !isNaN(parseFloat(v))) c.sw = parseFloat(v);
      v = el.getAttribute('stroke-dasharray'); if (v !== null) c.dash = v;
      v = el.getAttribute('font-size'); if (v !== null && !isNaN(parseFloat(v))) c.fs = parseFloat(v);
      v = el.getAttribute('font-weight'); if (v !== null) c.bold = (v === 'bold' || parseInt(v, 10) >= 600);
      v = el.getAttribute('text-anchor'); if (v !== null) c.anchor = v;
      return c;
    }
    function svgNum(el, name, def) {
      var v = el.getAttribute(name);
      if (v === null || v === '') return def;
      var n = parseFloat(v);
      return isNaN(n) ? def : n;
    }
    function svgPaint(out, c) {
      var f = pdfColor(c.fill), s = pdfColor(c.stroke);
      if (f) out.push(f + ' rg\\n');
      if (s) {
        out.push(s + ' RG\\n' + nf(c.sw) + ' w\\n');
        var d = [];
        var parts = (c.dash && c.dash !== 'none') ? String(c.dash).split(/[\\s,]+/) : [];
        for (var i = 0; i < parts.length; i++) {
          var n = parseFloat(parts[i]);
          if (!isNaN(n)) d.push(nf(n));
        }
        out.push('[' + d.join(' ') + '] 0 d\\n');
      }
      out.push(f && s ? 'B\\n' : (f ? 'f\\n' : (s ? 'S\\n' : 'n\\n')));
    }
    function svgTransformOps(tr) {
      var re = /(\\w+)\\s*\\(([^)]*)\\)/g, m, s = '';
      while ((m = re.exec(tr)) !== null) {
        var raw = m[2].split(/[\\s,]+/), a = [];
        for (var i = 0; i < raw.length; i++) { if (raw[i] !== '') a.push(parseFloat(raw[i])); }
        var n = m[1];
        if (n === 'translate') {
          s += '1 0 0 1 ' + nf(a[0] || 0) + ' ' + nf(a[1] || 0) + ' cm\\n';
        } else if (n === 'scale') {
          var sx = a.length ? a[0] : 1, sy = a.length > 1 ? a[1] : sx;
          s += nf(sx) + ' 0 0 ' + nf(sy) + ' 0 0 cm\\n';
        } else if (n === 'rotate') {
          var r = (a[0] || 0) * Math.PI / 180;
          s += nf(Math.cos(r)) + ' ' + nf(Math.sin(r)) + ' ' + nf(-Math.sin(r)) + ' ' + nf(Math.cos(r)) + ' 0 0 cm\\n';
        } else if (n === 'matrix' && a.length === 6) {
          s += nf(a[0]) + ' ' + nf(a[1]) + ' ' + nf(a[2]) + ' ' + nf(a[3]) + ' ' + nf(a[4]) + ' ' + nf(a[5]) + ' cm\\n';
        }
      }
      return s;
    }
    function svgArcToBez(out, x1, y1, rx, ry, phiDeg, fa, fs, x2, y2) {
      if (rx === 0 || ry === 0 || (x1 === x2 && y1 === y2)) { out.push(nf(x2) + ' ' + nf(y2) + ' l\\n'); return; }
      var phi = phiDeg * Math.PI / 180, cs = Math.cos(phi), sn = Math.sin(phi);
      var dx = (x1 - x2) / 2, dy = (y1 - y2) / 2;
      var x1p = cs * dx + sn * dy, y1p = -sn * dx + cs * dy;
      rx = Math.abs(rx); ry = Math.abs(ry);
      var lam = (x1p * x1p) / (rx * rx) + (y1p * y1p) / (ry * ry);
      if (lam > 1) { var sq = Math.sqrt(lam); rx *= sq; ry *= sq; }
      var sign = (fa === fs) ? -1 : 1;
      var num = rx * rx * ry * ry - rx * rx * y1p * y1p - ry * ry * x1p * x1p;
      var den = rx * rx * y1p * y1p + ry * ry * x1p * x1p;
      var co = sign * Math.sqrt(Math.max(0, num / den));
      var cxp = co * rx * y1p / ry, cyp = -co * ry * x1p / rx;
      var cx = cs * cxp - sn * cyp + (x1 + x2) / 2, cy = sn * cxp + cs * cyp + (y1 + y2) / 2;
      function ang(ux, uy, vx, vy) { return Math.atan2(ux * vy - uy * vx, ux * vx + uy * vy); }
      var th1 = ang(1, 0, (x1p - cxp) / rx, (y1p - cyp) / ry);
      var dth = ang((x1p - cxp) / rx, (y1p - cyp) / ry, (-x1p - cxp) / rx, (-y1p - cyp) / ry);
      if (!fs && dth > 0) dth -= 2 * Math.PI; else if (fs && dth < 0) dth += 2 * Math.PI;
      var segs = Math.max(1, Math.ceil(Math.abs(dth) / (Math.PI / 2)));
      var d = dth / segs, t = 4 / 3 * Math.tan(d / 4);
      function mx(px, py) { return cx + rx * px * cs - ry * py * sn; }
      function my(px, py) { return cy + rx * px * sn + ry * py * cs; }
      for (var i = 0; i < segs; i++) {
        var a1 = th1 + i * d, a2 = a1 + d;
        var c1x = Math.cos(a1) - t * Math.sin(a1), c1y = Math.sin(a1) + t * Math.cos(a1);
        var c2x = Math.cos(a2) + t * Math.sin(a2), c2y = Math.sin(a2) - t * Math.cos(a2);
        out.push(nf(mx(c1x, c1y)) + ' ' + nf(my(c1x, c1y)) + ' ' + nf(mx(c2x, c2y)) + ' ' + nf(my(c2x, c2y)) + ' ' +
          nf(mx(Math.cos(a2), Math.sin(a2))) + ' ' + nf(my(Math.cos(a2), Math.sin(a2))) + ' c\\n');
      }
    }
    function svgPathOps(out, dAttr) {
      var toks = String(dAttr).match(/[a-zA-Z]|[-+]?(?:\\d+\\.?\\d*|\\.\\d+)(?:[eE][-+]?\\d+)?/g) || [];
      var i = 0, cmd = '', x = 0, y = 0, sx = 0, sy = 0;
      function nx() { return parseFloat(toks[i++]); }
      while (i < toks.length) {
        if (/[a-zA-Z]/.test(toks[i])) { cmd = toks[i++]; if (cmd === 'Z' || cmd === 'z') { out.push('h\\n'); x = sx; y = sy; continue; } }
        var rel = cmd === cmd.toLowerCase();
        var u = cmd.toUpperCase();
        if (u === 'M') {
          var mx0 = nx(), my0 = nx();
          x = rel ? x + mx0 : mx0; y = rel ? y + my0 : my0; sx = x; sy = y;
          out.push(nf(x) + ' ' + nf(y) + ' m\\n');
          cmd = rel ? 'l' : 'L';
        } else if (u === 'L') {
          var lx = nx(), ly = nx();
          x = rel ? x + lx : lx; y = rel ? y + ly : ly;
          out.push(nf(x) + ' ' + nf(y) + ' l\\n');
        } else if (u === 'H') {
          var hx = nx(); x = rel ? x + hx : hx;
          out.push(nf(x) + ' ' + nf(y) + ' l\\n');
        } else if (u === 'V') {
          var vy = nx(); y = rel ? y + vy : vy;
          out.push(nf(x) + ' ' + nf(y) + ' l\\n');
        } else if (u === 'C') {
          var a1 = nx(), b1 = nx(), a2 = nx(), b2 = nx(), a3 = nx(), b3 = nx();
          if (rel) { a1 += x; b1 += y; a2 += x; b2 += y; a3 += x; b3 += y; }
          out.push(nf(a1) + ' ' + nf(b1) + ' ' + nf(a2) + ' ' + nf(b2) + ' ' + nf(a3) + ' ' + nf(b3) + ' c\\n');
          x = a3; y = b3;
        } else if (u === 'A') {
          var arx = nx(), ary = nx(), rot = nx(), fa = nx(), fsw = nx(), ex = nx(), ey = nx();
          if (rel) { ex += x; ey += y; }
          svgArcToBez(out, x, y, arx, ary, rot, fa ? 1 : 0, fsw ? 1 : 0, ex, ey);
          x = ex; y = ey;
        } else {
          i++;
        }
      }
    }
    function svgDrawText(out, el, c) {
      var fill = pdfColor(c.fill);
      if (!fill) return;
      var tx = svgNum(el, 'x', 0), ty = svgNum(el, 'y', 0);
      var lines = [], i;
      var spans = [];
      for (i = 0; i < el.children.length; i++) {
        if ((el.children[i].tagName || '').toLowerCase() === 'tspan') spans.push(el.children[i]);
      }
      if (spans.length) {
        var cy = ty;
        for (i = 0; i < spans.length; i++) {
          cy += svgNum(spans[i], 'dy', 0);
          lines.push({ x: svgNum(spans[i], 'x', tx), y: cy, s: spans[i].textContent || '' });
        }
      } else {
        lines.push({ x: tx, y: ty, s: el.textContent || '' });
      }
      out.push(fill + ' rg\\n');
      for (i = 0; i < lines.length; i++) {
        var mapped = pdfMapText(lines[i].s);
        if (!mapped) continue;
        var w = pdfTextWidth(mapped, c.fs, c.bold);
        var sx = c.anchor === 'middle' ? lines[i].x - w / 2 : (c.anchor === 'end' ? lines[i].x - w : lines[i].x);
        out.push('BT\\n/' + (c.bold ? 'F2' : 'F1') + ' ' + nf(c.fs) + ' Tf\\n1 0 0 -1 ' + nf(sx) + ' ' + nf(lines[i].y) + ' Tm\\n(' + pdfEscape(mapped) + ') Tj\\nET\\n');
      }
    }
    function svgWalk(out, el, p) {
      if (!el || el.nodeType !== 1) return;
      var tag = (el.tagName || '').toLowerCase(), i;
      if (tag === 'defs' || tag === 'marker' || tag === 'title' || tag === 'desc' || tag === 'style' || tag === 'clippath' || tag === 'tspan') return;
      if (el.getAttribute('display') === 'none') return;
      var c = svgInherit(p, el);
      out.push('q\\n');
      var tr = el.getAttribute('transform');
      if (tr) out.push(svgTransformOps(tr));
      if (tag === 'svg' || tag === 'g') {
        for (i = 0; i < el.children.length; i++) svgWalk(out, el.children[i], c);
      } else if (tag === 'rect') {
        var x = svgNum(el, 'x', 0), y = svgNum(el, 'y', 0), w = svgNum(el, 'width', 0), h = svgNum(el, 'height', 0);
        var r = Math.min(svgNum(el, 'rx', svgNum(el, 'ry', 0)), w / 2, h / 2);
        if (w > 0 && h > 0) {
          if (r > 0) {
            var k = 0.5523 * r;
            out.push(nf(x + r) + ' ' + nf(y) + ' m\\n' + nf(x + w - r) + ' ' + nf(y) + ' l\\n' +
              nf(x + w - r + k) + ' ' + nf(y) + ' ' + nf(x + w) + ' ' + nf(y + r - k) + ' ' + nf(x + w) + ' ' + nf(y + r) + ' c\\n' +
              nf(x + w) + ' ' + nf(y + h - r) + ' l\\n' +
              nf(x + w) + ' ' + nf(y + h - r + k) + ' ' + nf(x + w - r + k) + ' ' + nf(y + h) + ' ' + nf(x + w - r) + ' ' + nf(y + h) + ' c\\n' +
              nf(x + r) + ' ' + nf(y + h) + ' l\\n' +
              nf(x + r - k) + ' ' + nf(y + h) + ' ' + nf(x) + ' ' + nf(y + h - r + k) + ' ' + nf(x) + ' ' + nf(y + h - r) + ' c\\n' +
              nf(x) + ' ' + nf(y + r) + ' l\\n' +
              nf(x) + ' ' + nf(y + r - k) + ' ' + nf(x + r - k) + ' ' + nf(y) + ' ' + nf(x + r) + ' ' + nf(y) + ' c\\nh\\n');
          } else {
            out.push(nf(x) + ' ' + nf(y) + ' ' + nf(w) + ' ' + nf(h) + ' re\\n');
          }
          svgPaint(out, c);
        }
      } else if (tag === 'circle') {
        var ccx = svgNum(el, 'cx', 0), ccy = svgNum(el, 'cy', 0), cr = svgNum(el, 'r', 0);
        if (cr > 0) {
          var kk = 0.5523 * cr;
          out.push(nf(ccx + cr) + ' ' + nf(ccy) + ' m\\n' +
            nf(ccx + cr) + ' ' + nf(ccy + kk) + ' ' + nf(ccx + kk) + ' ' + nf(ccy + cr) + ' ' + nf(ccx) + ' ' + nf(ccy + cr) + ' c\\n' +
            nf(ccx - kk) + ' ' + nf(ccy + cr) + ' ' + nf(ccx - cr) + ' ' + nf(ccy + kk) + ' ' + nf(ccx - cr) + ' ' + nf(ccy) + ' c\\n' +
            nf(ccx - cr) + ' ' + nf(ccy - kk) + ' ' + nf(ccx - kk) + ' ' + nf(ccy - cr) + ' ' + nf(ccx) + ' ' + nf(ccy - cr) + ' c\\n' +
            nf(ccx + kk) + ' ' + nf(ccy - cr) + ' ' + nf(ccx + cr) + ' ' + nf(ccy - kk) + ' ' + nf(ccx + cr) + ' ' + nf(ccy) + ' c\\nh\\n');
          svgPaint(out, c);
        }
      } else if (tag === 'line') {
        c.fill = 'none';
        out.push(nf(svgNum(el, 'x1', 0)) + ' ' + nf(svgNum(el, 'y1', 0)) + ' m\\n' +
          nf(svgNum(el, 'x2', 0)) + ' ' + nf(svgNum(el, 'y2', 0)) + ' l\\n');
        svgPaint(out, c);
      } else if (tag === 'path') {
        var dAttr = el.getAttribute('d');
        if (dAttr) { svgPathOps(out, dAttr); svgPaint(out, c); }
      } else if (tag === 'polyline' || tag === 'polygon') {
        var pts = (el.getAttribute('points') || '').split(/[\\s,]+/), nums = [];
        for (i = 0; i < pts.length; i++) { if (pts[i] !== '') nums.push(parseFloat(pts[i])); }
        for (i = 0; i + 1 < nums.length; i += 2) out.push(nf(nums[i]) + ' ' + nf(nums[i + 1]) + (i === 0 ? ' m\\n' : ' l\\n'));
        if (tag === 'polygon') out.push('h\\n');
        else c.fill = 'none';
        if (nums.length >= 4) svgPaint(out, c);
      } else if (tag === 'text') {
        svgDrawText(out, el, c);
      }
      out.push('Q\\n');
    }
    function buildVectorPdf(content, wMm, hMm) {
      var pw = nf(wMm * 72 / 25.4), ph = nf(hMm * 72 / 25.4);
      var contentBytes = pdfStrBytes(content);
      var objs = [
        pdfStrBytes('1 0 obj\\n<< /Type /Catalog /Pages 2 0 R >>\\nendobj\\n'),
        pdfStrBytes('2 0 obj\\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\\nendobj\\n'),
        pdfStrBytes('3 0 obj\\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ' + pw + ' ' + ph + '] /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R >> >> >>\\nendobj\\n'),
        pdfConcat([
          pdfStrBytes('4 0 obj\\n<< /Length ' + contentBytes.length + ' >>\\nstream\\n'),
          contentBytes,
          pdfStrBytes('\\nendstream\\nendobj\\n')
        ]),
        pdfStrBytes('5 0 obj\\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>\\nendobj\\n'),
        pdfStrBytes('6 0 obj\\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>\\nendobj\\n')
      ];
      var header = pdfStrBytes('%PDF-1.4\\n');
      var chunks = [header], offsets = [], pos = header.length, i;
      for (i = 0; i < objs.length; i++) { offsets.push(pos); chunks.push(objs[i]); pos += objs[i].length; }
      var xref = 'xref\\n0 7\\n0000000000 65535 f \\n';
      for (i = 0; i < offsets.length; i++) {
        var o = String(offsets[i]);
        while (o.length < 10) o = '0' + o;
        xref += o + ' 00000 n \\n';
      }
      xref += 'trailer\\n<< /Size 7 /Root 1 0 R >>\\nstartxref\\n' + pos + '\\n%%EOF\\n';
      chunks.push(pdfStrBytes(xref));
      return pdfConcat(chunks);
    }
    function buildSldVectorPdfDataUrl() {
      var svg = document.querySelector('svg[aria-label="Professional solar single line diagram"]');
      if (!svg) return null;
      var vb = (svg.getAttribute('viewBox') || '').split(/[\\s,]+/);
      var wMm = parseFloat(vb[2]) > 0 ? parseFloat(vb[2]) : 420;
      var hMm = parseFloat(vb[3]) > 0 ? parseFloat(vb[3]) : 297;
      var k = 72 / 25.4;
      var out = [nf(k) + ' 0 0 -' + nf(k) + ' 0 ' + nf(hMm * k) + ' cm\\n'];
      var base = { fill: '#000000', stroke: 'none', sw: 1, dash: 'none', fs: 10, bold: false, anchor: 'start' };
      for (var i = 0; i < svg.children.length; i++) svgWalk(out, svg.children[i], base);
      var content = out.join('');
      if (content.length < 400) return null;
      return 'data:application/pdf;base64,' + bytesToBase64(buildVectorPdf(content, wMm, hMm));
    }

    function buildSldPdfDataUrl(done) {
      try {
        var v = buildSldVectorPdfDataUrl();
        if (v) { done(v); return; }
      } catch (eVec) {}
      buildSldRasterPdfDataUrl(done);
    }

    function buildSldRasterPdfDataUrl(done) {
      var finished = false;
      function finish(v) { if (finished) return; finished = true; done(v); }
      try {
        var svg = document.querySelector('svg[aria-label="Professional solar single line diagram"]');
        if (!svg) { finish(null); return; }
        var vb = (svg.getAttribute('viewBox') || '').split(/[\\s,]+/);
        var wMm = parseFloat(vb[2]) > 0 ? parseFloat(vb[2]) : 420;
        var hMm = parseFloat(vb[3]) > 0 ? parseFloat(vb[3]) : 297;
        var cw = Math.round(wMm * 4), ch = Math.round(hMm * 4);
        var clone = svg.cloneNode(true);
        clone.removeAttribute('style');
        clone.removeAttribute('class');
        clone.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
        clone.setAttribute('width', String(cw));
        clone.setAttribute('height', String(ch));
        clone.setAttribute('viewBox', '0 0 ' + wMm + ' ' + hMm);
        var xml = new XMLSerializer().serializeToString(clone);
        xml = xml.split('ui-sans-serif, system-ui').join('Roboto, Arial, Helvetica, sans-serif');
        var img = new Image();
        img.onload = function () {
          try {
            var canvas = document.createElement('canvas');
            canvas.width = cw;
            canvas.height = ch;
            var ctx = canvas.getContext('2d');
            ctx.fillStyle = '#ffffff';
            ctx.fillRect(0, 0, cw, ch);
            ctx.drawImage(img, 0, 0, cw, ch);
            var jpegUrl = canvas.toDataURL('image/jpeg', 0.92);
            var b64 = jpegUrl.substring(jpegUrl.indexOf(',') + 1);
            var bin = atob(b64);
            var jpeg = new Uint8Array(bin.length);
            for (var i = 0; i < bin.length; i++) jpeg[i] = bin.charCodeAt(i);
            var pdf = buildJpegPdf(jpeg, cw, ch, wMm, hMm);
            finish('data:application/pdf;base64,' + bytesToBase64(pdf));
          } catch (e1) { finish(null); }
        };
        img.onerror = function () { finish(null); };
        setTimeout(function () { finish(null); }, 12000);
        img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(xml);
      } catch (e0) { finish(null); }
    }

    function handBlobToApp(blobUrl, filename) {
      if (/-sld\\.pdf\$/i.test(filename || '')) {
        try { Solar360Host.postMessage('download-status:saving'); } catch (e) {}
        buildSldPdfDataUrl(function (dataUrl) {
          if (dataUrl) {
            try {
              Solar360Host.postMessage('download:' + guessName(filename, null) + '\\n' + dataUrl);
              return;
            } catch (e2) {}
          }
          sendBlobToApp(blobUrl, filename);
        });
        return;
      }
      sendBlobToApp(blobUrl, filename);
    }

    function sendBlobToApp(blobUrl, filename) {
      try { Solar360Host.postMessage('download-status:saving'); } catch (e) {}
      fetch(blobUrl).then(function (res) { return res.blob(); }).then(function (blob) {
        var reader = new FileReader();
        reader.onloadend = function () {
          var dataUrl = reader.result || '';
          var name = guessName(filename, blob);
          try {
            Solar360Host.postMessage('download:' + name + '\\n' + dataUrl);
          } catch (err) {
            try { Solar360Host.postMessage('download-status:error'); } catch (e2) {}
          }
        };
        reader.onerror = function () {
          try { Solar360Host.postMessage('download-status:error'); } catch (e) {}
        };
        reader.readAsDataURL(blob);
      }).catch(function () {
        try { Solar360Host.postMessage('download-status:error'); } catch (e) {}
      });
    }

    var origClick = HTMLAnchorElement.prototype.click;
    HTMLAnchorElement.prototype.click = function () {
      var href = '';
      try { href = this.href || this.getAttribute('href') || ''; } catch (e) {}
      var dl = this.getAttribute('download');
      if (dl != null && href.indexOf('blob:') === 0) {
        handBlobToApp(href, dl);
        return;
      }
      return origClick.apply(this, arguments);
    };

    document.addEventListener('click', function (ev) {
      var a = ev.target && ev.target.closest ? ev.target.closest('a[download]') : null;
      if (!a) return;
      var href = '';
      try { href = a.href || ''; } catch (e) {}
      if (href.indexOf('blob:') !== 0) return;
      ev.preventDefault();
      ev.stopPropagation();
      handBlobToApp(href, a.getAttribute('download') || '');
    }, true);

    /* SLD "PDF (A3/A4)": build the vector PDF right away instead of waiting
       for the web canvas → JPEG → blob pipeline (slow and blank on Android). */
    document.addEventListener('click', function (ev) {
      var b = ev.target && ev.target.closest ? ev.target.closest('button') : null;
      if (!b || b.getAttribute('data-solar360')) return;
      var label = (b.textContent || '').replace(/\\s+/g, ' ').trim();
      if (!/^PDF\\b/i.test(label)) return;
      var svg = document.querySelector('svg[aria-label="Professional solar single line diagram"]');
      if (!svg) return;
      var rect = svg.getBoundingClientRect();
      if (!(rect.width > 0)) return;
      var dataUrl = null;
      try { dataUrl = buildSldVectorPdfDataUrl(); } catch (e) { dataUrl = null; }
      if (!dataUrl) return;
      ev.preventDefault();
      ev.stopPropagation();
      if (ev.stopImmediatePropagation) ev.stopImmediatePropagation();
      var pm = label.match(/A([34])/i);
      var paper = pm ? 'a' + pm[1] : 'a3';
      var h1 = document.querySelector('h1');
      var base = ((h1 && h1.textContent) || 'Design').replace(/\\s+/g, '-');
      try { Solar360Host.postMessage('download-status:saving'); } catch (e1) {}
      try {
        Solar360Host.postMessage('download:' + base + '-' + paper + '-sld.pdf' + '\\n' + dataUrl);
      } catch (e2) {
        try { Solar360Host.postMessage('download-status:error'); } catch (e3) {}
      }
    }, true);
  })();

  try {
    var meta = document.querySelector('meta[name="viewport"]');
    if (!meta) {
      meta = document.createElement('meta');
      meta.setAttribute('name', 'viewport');
      document.head.appendChild(meta);
    }
    meta.setAttribute(
      'content',
      'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no, viewport-fit=cover'
    );
  } catch (e) {}

  var style = document.createElement('style');
  style.setAttribute('data-solar360', 'host');
  style.textContent = [
    ':root { --solar360-top-inset: ${topInset}px; --solar360-bottom-inset: ${bottomInset}px; --solar360-shortest: ${shortestSide.toStringAsFixed(0)}px; }',
    /* —— Base: readable controls + no accidental page scroll —— */
    'html, body {',
    '  height: 100% !important;',
    '  max-height: 100% !important;',
    '  overflow: hidden !important;',
    '  overscroll-behavior: none !important;',
    '  -webkit-text-size-adjust: 100% !important;',
    '  text-size-adjust: 100% !important;',
    '}',
    'input, textarea, select {',
    '  color: #0f172a !important;',
    '  -webkit-text-fill-color: #0f172a !important;',
    '  caret-color: #ea580c !important;',
    '  font-size: 16px !important;',
    '  line-height: 1.25 !important;',
    '}',
    'input::placeholder, textarea::placeholder {',
    '  color: #94a3b8 !important;',
    '  -webkit-text-fill-color: #94a3b8 !important;',
    '}',
    '[role="combobox"] {',
    '  color: #0f172a !important;',
    '  -webkit-text-fill-color: #0f172a !important;',
    '  font-size: 16px !important;',
    '}',

    /* —— Designer shell fills the WebView on every phone height —— */
    'body > #root, body > #root > * {',
    '  min-height: 0 !important;',
    '}',
    '.fixed.inset-0.z-40.flex.flex-col {',
    '  top: 0 !important;',
    '  right: 0 !important;',
    '  bottom: 0 !important;',
    '  left: 0 !important;',
    '  width: 100% !important;',
    '  height: 100% !important;',
    '  max-height: 100% !important;',
    '  overflow: hidden !important;',
    '}',
    '.fixed.inset-0.z-40.flex.flex-col > .flex.min-h-0.flex-1 {',
    '  min-height: 0 !important;',
    '  flex: 1 1 0 !important;',
    '  overflow: hidden !important;',
    '}',

    /* Header stays above map; wraps instead of overflowing.
       Status-bar clearance is applied by Flutter (viewPadding), not here —
       padding again would double-space the company name. */
    'header {',
    '  position: relative !important;',
    '  z-index: 50 !important;',
    '  background: #fff !important;',
    '  flex-shrink: 0 !important;',
    '  max-width: 100% !important;',
    '}',
    'header .truncate {',
    '  max-width: 100% !important;',
    '  overflow: hidden !important;',
    '  text-overflow: ellipsis !important;',
    '  white-space: nowrap !important;',
    '}',
    'header .ml-auto {',
    '  max-width: 100% !important;',
    '}',

    /* Map pane: MUST shrink on short phones (web min-h-320 caused top clip) */
    'section.relative.isolate,',
    'section.relative {',
    '  position: relative !important;',
    '  flex: 1 1 0 !important;',
    '  min-height: 0 !important;',
    '  max-height: 100% !important;',
    '  overflow: hidden !important;',
    '  z-index: 1 !important;',
    '}',

    /* Keep search + sun toggles fully inside the map (not cut at top) */
    'section.relative > .absolute.left-3.top-3,',
    'section.relative > .absolute[class*="top-3"] {',
    '  top: 10px !important;',
    '  left: 10px !important;',
    '  right: auto !important;',
    '  max-width: calc(100% - 3.25rem) !important;',
    '  box-sizing: border-box !important;',
    '  pointer-events: auto !important;',
    '}',
    /* PlaceSearch (has input) stays above sun-toggle chips */
    'section.relative > .absolute[class*="top-3"]:has(input) {',
    '  z-index: 1000 !important;',
    '  width: min(400px, calc(100% - 3.25rem)) !important;',
    '}',
    'section.relative > .absolute[class*="top-3"]:not(:has(input)) {',
    '  z-index: 20 !important;',
    '}',
    'section.relative .absolute .flex.h-10.items-center,',
    'section.relative .relative > .flex.h-10.items-center {',
    '  height: auto !important;',
    '  min-height: 2.75rem !important;',
    '  max-height: none !important;',
    '  padding-top: 0.4rem !important;',
    '  padding-bottom: 0.4rem !important;',
    '  box-sizing: border-box !important;',
    '  overflow: visible !important;',
    '}',
    'section.relative .relative > .flex.h-10.items-center input {',
    '  height: auto !important;',
    '  min-height: 1.5rem !important;',
    '  font-size: 16px !important;',
    '  line-height: 1.3 !important;',
    '}',
    'section.relative ul[role="listbox"],',
    'section.relative .absolute.inset-x-0.top-full {',
    '  max-height: min(36vh, 260px) !important;',
    '  overflow-y: auto !important;',
    '  -webkit-overflow-scrolling: touch !important;',
    '  z-index: 1001 !important;',
    '}',

    /* Sun-path / panel-info chips wrap cleanly; stay fully visible */
    'section.relative > .absolute[class*="top-3"][class*="flex"] {',
    '  row-gap: 6px !important;',
    '  column-gap: 6px !important;',
    '  align-content: flex-start !important;',
    '}',
    'section.relative > .absolute[class*="top-3"] button {',
    '  max-width: 100% !important;',
    '  white-space: nowrap !important;',
    '}',

    /* Bottom tools / system-size panel: scroll + home-indicator padding */
    'aside[class*="max-h-"] {',
    '  max-height: min(42vh, 420px) !important;',
    '  min-height: 0 !important;',
    '  overflow-x: hidden !important;',
    '  overflow-y: auto !important;',
    '  -webkit-overflow-scrolling: touch !important;',
    '  overscroll-behavior: contain !important;',
    '  padding-bottom: max(12px, var(--solar360-bottom-inset, 0px)) !important;',
    '  box-sizing: border-box !important;',
    '}',

    /* Short phones: give map more room; keep search/overlays on-screen */
    '@media (max-height: 780px) {',
    '  header { padding-top: 0.35rem !important; padding-bottom: 0.35rem !important; }',
    '  aside[class*="max-h-"] { max-height: min(38vh, 340px) !important; }',
    '}',
    '@media (max-height: 680px) {',
    '  aside[class*="max-h-"] { max-height: min(34vh, 280px) !important; }',
    '  section.relative > .absolute.left-3.top-3,',
    '  section.relative > .absolute[class*="top-3"] {',
    '    top: 8px !important;',
    '    left: 8px !important;',
    '    max-width: calc(100% - 2.75rem) !important;',
    '  }',
    '}',
    '@media (max-width: 380px) {',
    '  header { padding-left: 0.5rem !important; padding-right: 0.5rem !important; gap: 0.35rem !important; }',
    '  section.relative > .absolute.left-3.top-3,',
    '  section.relative > .absolute[class*="top-3"] {',
    '    max-width: calc(100% - 2.5rem) !important;',
    '  }',
    '}',

    /* —— Map / 3D host controls: Full Screen + Zoom Out ——
       Map: under Leaflet zoom. 3D: top-right so they never cover Sun Date/Time. */
    '.solar360-map-controls {',
    '  position: absolute !important;',
    '  top: 108px !important;',
    /* Sit left of 3D compass / camera strip (right-3 ≈ 12px + ~44–56px). */
    '  right: 58px !important;',
    '  bottom: auto !important;',
    '  left: auto !important;',
    '  z-index: 1100 !important;',
    '  display: flex !important;',
    '  flex-direction: column !important;',
    '  align-items: flex-end !important;',
    '  gap: 8px !important;',
    '  pointer-events: none !important;',
    '}',
    /* 3D pane is short on phones — keep FS/Zoom at the top-right, clear of sun card */
    'html.solar360-3d-view .solar360-map-controls {',
    '  top: 10px !important;',
    '  right: 58px !important;',
    '}',
    'html.solar360-3d-view.solar360-map-fs .solar360-map-controls {',
    '  top: max(12px, calc(var(--solar360-top-inset, 0px) + 10px)) !important;',
    '}',
    '.solar360-map-controls > button {',
    '  pointer-events: auto !important;',
    '}',
    '.solar360-fs-btn,',
    '.solar360-zoom-btn {',
    '  display: inline-flex !important;',
    '  align-items: center !important;',
    '  justify-content: center !important;',
    '  gap: 6px !important;',
    '  max-width: min(168px, calc(100vw - 20px)) !important;',
    '  padding: 8px 10px !important;',
    '  border: none !important;',
    '  border-radius: 10px !important;',
    '  background: #0f172a !important;',
    '  color: #fff !important;',
    '  font: 600 11px/1.2 system-ui, -apple-system, sans-serif !important;',
    '  letter-spacing: 0.01em !important;',
    '  box-shadow: 0 4px 14px rgba(15, 23, 42, 0.35) !important;',
    '  -webkit-tap-highlight-color: transparent !important;',
    '  cursor: pointer !important;',
    '  white-space: nowrap !important;',
    '}',
    '.solar360-fs-btn svg,',
    '.solar360-zoom-btn svg {',
    '  width: 14px !important;',
    '  height: 14px !important;',
    '  flex-shrink: 0 !important;',
    '}',
    '.solar360-fs-btn[aria-pressed="true"] {',
    '  background: #ea580c !important;',
    '}',
    '@media (max-width: 380px) {',
    '  .solar360-map-controls { top: 100px !important; }',
    '  html.solar360-3d-view .solar360-map-controls { top: 8px !important; }',
    '  .solar360-fs-btn,',
    '  .solar360-zoom-btn {',
    '    padding: 8px !important;',
    '    max-width: 40px !important;',
    '  }',
    '  .solar360-fs-btn span,',
    '  .solar360-zoom-btn span { display: none !important; }',
    '}',
    /* 3D: compact FS/Zoom labels on typical phone widths so sun card has room */
    '@media (max-width: 430px) {',
    '  html.solar360-3d-view .solar360-fs-btn,',
    '  html.solar360-3d-view .solar360-zoom-btn {',
    '    padding: 8px !important;',
    '    max-width: 40px !important;',
    '  }',
    '  html.solar360-3d-view .solar360-fs-btn span,',
    '  html.solar360-3d-view .solar360-zoom-btn span { display: none !important; }',
    '}',
    /* 3D Sun Date/Time card — keep a right gutter for Full Screen / Zoom Out */
    'html.solar360-3d-view section.relative .absolute.bottom-3.left-3,',
    'html.solar360-3d-view section.relative .absolute[class*="bottom-3"][class*="left-3"] {',
    '  max-width: min(340px, calc(100% - 5.75rem)) !important;',
    '  width: min(340px, calc(100% - 5.75rem)) !important;',
    '  right: auto !important;',
    '  z-index: 40 !important;',
    '  box-sizing: border-box !important;',
    '}',
    /* Keep centered Draw-the-roof CTA from stretching under right-side controls */
    'section.relative .absolute[class*="bottom-3"][class*="left-1/2"] {',
    '  max-width: min(340px, calc(100% - 5rem)) !important;',
    '  z-index: 1000 !important;',
    '}',
    /*
     * Tool hint banner ("Click each roof corner…") — was a large dark block over
     * the satellite imagery. Keep the tip, but compact + park under search so the
     * roof outline stays visible while drawing. pointer-events already none.
     */
    'section.relative > .pointer-events-none.absolute[class*="left-1/2"][class*="bg-slate-900"],',
    'section.relative > .absolute.pointer-events-none[class*="left-1/2"][class*="bg-slate-900"] {',
    '  top: 52px !important;',
    '  bottom: auto !important;',
    '  left: 50% !important;',
    '  right: auto !important;',
    '  transform: translateX(-50%) !important;',
    '  width: auto !important;',
    '  max-width: min(280px, calc(100% - 5.5rem)) !important;',
    '  max-height: 2.5rem !important;',
    '  padding: 4px 8px !important;',
    '  font-size: 10px !important;',
    '  line-height: 1.2 !important;',
    '  text-align: center !important;',
    '  overflow: hidden !important;',
    '  display: -webkit-box !important;',
    '  -webkit-box-orient: vertical !important;',
    '  -webkit-line-clamp: 2 !important;',
    '  background: rgba(15, 23, 42, 0.78) !important;',
    '  box-shadow: 0 2px 8px rgba(15, 23, 42, 0.25) !important;',
    '  z-index: 900 !important;',
    '  pointer-events: none !important;',
    '}',
    '@media (max-width: 380px) {',
    '  section.relative > .pointer-events-none.absolute[class*="left-1/2"][class*="bg-slate-900"],',
    '  section.relative > .absolute.pointer-events-none[class*="left-1/2"][class*="bg-slate-900"] {',
    '    top: 48px !important;',
    '    max-width: min(240px, calc(100% - 4.5rem)) !important;',
    '    max-height: 2.35rem !important;',
    '    font-size: 9px !important;',
    '  }',
    '}',
    'html.solar360-map-fs .fixed.inset-0.z-40.flex.flex-col > header {',
    '  display: none !important;',
    '}',
    'html.solar360-map-fs aside[class*="max-h-"] {',
    '  display: none !important;',
    '}',
    'html.solar360-map-fs .fixed.inset-0.z-40.flex.flex-col > .flex.min-h-0.flex-1 {',
    '  overflow: visible !important;',
    '}',
    'html.solar360-map-fs section.relative.isolate,',
    'html.solar360-map-fs section.relative {',
    '  position: fixed !important;',
    '  top: 0 !important;',
    '  right: 0 !important;',
    '  bottom: 0 !important;',
    '  left: 0 !important;',
    '  width: 100% !important;',
    '  height: 100% !important;',
    '  max-height: none !important;',
    '  min-height: 0 !important;',
    '  flex: none !important;',
    '  z-index: 2000 !important;',
    '  overflow: hidden !important;',
    '}',
    'html.solar360-map-fs .solar360-map-controls {',
    '  top: max(12px, calc(var(--solar360-top-inset, 0px) + 10px)) !important;',
    '  right: 58px !important;',
    '  bottom: auto !important;',
    '}',
    '@media (max-width: 380px) {',
    '  html.solar360-map-fs .solar360-map-controls { right: 52px !important; }',
    '}',
    /* Hide Map/3D host controls on Plan / SLD. */
    'html.solar360-sheet-view .solar360-map-controls {',
    '  display: none !important;',
    '}',
    /* Plan/SLD: Full Screen control (same as Map/3D); pinch zooms the sheet. */
    '.solar360-sheet-controls { display: none !important; }',
    'html.solar360-sheet-view .solar360-sheet-controls {',
    '  display: flex !important;',
    '}',

    /* —— Plan / SLD sheets (same web UI, phone-friendly scroll) —— */
    'header .inline-flex.rounded-lg.border {',
    '  flex-wrap: wrap !important;',
    '  max-width: 100% !important;',
    '}',
    'header .inline-flex.rounded-lg.border > button {',
    '  min-height: 28px !important;',
    '  padding-left: 0.5rem !important;',
    '  padding-right: 0.5rem !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 {',
    '  display: flex !important;',
    '  flex-direction: column !important;',
    '  min-height: 0 !important;',
    '  overflow: hidden !important;',
    '  -webkit-overflow-scrolling: touch !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 > .relative.flex.h-full {',
    '  min-height: 0 !important;',
    '  height: 100% !important;',
    '  max-height: 100% !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .overflow-auto {',
    '  overflow-x: auto !important;',
    '  overflow-y: auto !important;',
    '  -webkit-overflow-scrolling: touch !important;',
    '  overscroll-behavior: contain !important;',
    '  touch-action: pan-x pan-y !important;',
    /* Room for Drawing/Blocks + Regenerate/PDF/SVG stacked on phones */
    '  padding-top: 5.75rem !important;',
    '}',
    'html.solar360-sheet-view [data-solar360-zoom-target="1"] {',
    /* top left so scale grows into scrollable margin (left+right pan both work) */
    '  transform-origin: top left !important;',
    '  will-change: transform !important;',
    '  width: 100% !important;',
    '  max-width: 100% !important;',
    '  box-sizing: border-box !important;',
    '}',
    'html.solar360-sheet-view [data-solar360-zoom-target="1"]:not([data-solar360-pinching="1"]) {',
    '  transition: transform 0.12s ease-out !important;',
    '}',
    /* SLD A3 sheet — full width, correct landscape ratio (no left-stuck card) */
    'html.solar360-sheet-view svg[aria-label="Professional solar single line diagram"] {',
    '  width: 100% !important;',
    '  max-width: 100% !important;',
    '  height: auto !important;',
    '  aspect-ratio: 420 / 297 !important;',
    '  display: block !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .overflow-auto > * {',
    '  width: 100% !important;',
    '  max-width: 100% !important;',
    '  margin-left: 0 !important;',
    '  margin-right: 0 !important;',
    '  box-sizing: border-box !important;',
    '}',
    /* Blocks view: canvas background must scroll the sheet (web sets touch-none
       on the whole SVG, which blocked scrolling). Only the draggable blocks
       keep touch-action none so drag-to-rearrange still works. */
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 svg.touch-none,',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 svg[class*="touch-none"] {',
    '  touch-action: pan-x pan-y !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 svg[class*="touch-none"] g[style*="cursor"] {',
    '  touch-action: none !important;',
    '}',
    /* Same position style as Map Full Screen — under Download/SVG on the right */
    '.solar360-sheet-controls {',
    '  position: absolute !important;',
    '  right: 10px !important;',
    '  top: 88px !important;',
    '  left: auto !important;',
    '  z-index: 1200 !important;',
    '  flex-direction: column !important;',
    '  align-items: flex-end !important;',
    '  gap: 8px !important;',
    '  pointer-events: none !important;',
    '}',
    'html.solar360-map-fs .solar360-sheet-controls {',
    '  position: fixed !important;',
    '  top: max(12px, calc(var(--solar360-top-inset, 0px) + 10px)) !important;',
    '  right: 10px !important;',
    '  z-index: 2100 !important;',
    '}',
    '.solar360-sheet-controls > button {',
    '  pointer-events: auto !important;',
    '  display: inline-flex !important;',
    '  align-items: center !important;',
    '  justify-content: center !important;',
    '  gap: 6px !important;',
    '  max-width: min(168px, calc(100vw - 20px)) !important;',
    '  padding: 8px 10px !important;',
    '  border: none !important;',
    '  border-radius: 10px !important;',
    '  background: #0f172a !important;',
    '  color: #fff !important;',
    '  font: 600 11px/1.2 system-ui, -apple-system, sans-serif !important;',
    '  box-shadow: 0 4px 14px rgba(15, 23, 42, 0.35) !important;',
    '  -webkit-tap-highlight-color: transparent !important;',
    '  cursor: pointer !important;',
    '  white-space: nowrap !important;',
    '}',
    '.solar360-sheet-controls > button svg {',
    '  width: 14px !important;',
    '  height: 14px !important;',
    '  flex-shrink: 0 !important;',
    '}',
    '.solar360-sheet-controls > button[aria-pressed="true"] {',
    '  background: #ea580c !important;',
    '}',
    /*
     * SLD/Plan floating toolbars: on phones Drawing/Blocks (left) collided with
     * Regenerate/PDF/SVG (right). Stack into two clear rows — keep every control.
     */
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .absolute.left-3.top-3 {',
    '  left: 8px !important;',
    '  right: auto !important;',
    '  top: 8px !important;',
    '  max-width: calc(100% - 16px) !important;',
    '  z-index: 36 !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .absolute.right-3.top-3 {',
    '  left: 8px !important;',
    '  right: 8px !important;',
    '  top: 44px !important;',
    '  max-width: none !important;',
    '  width: auto !important;',
    '  display: flex !important;',
    '  flex-wrap: wrap !important;',
    '  justify-content: flex-end !important;',
    '  align-items: center !important;',
    '  gap: 6px !important;',
    '  z-index: 35 !important;',
    '}',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .absolute.right-3.top-3 > button,',
    'html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .absolute.left-3.top-3 > button {',
    '  flex-shrink: 0 !important;',
    '}',
    /* Full screen Plan/SLD: Exit button sits top-right on its own row; the
       Regenerate/PDF/Download toolbar moves just below it (no overlap). */
    'html.solar360-map-fs.solar360-sheet-view .solar360-sheet-controls {',
    '  top: 8px !important;',
    '}',
    'html.solar360-map-fs.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .absolute.right-3.top-3 {',
    '  top: 52px !important;',
    '}',
    'html.solar360-map-fs.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .overflow-auto {',
    '  padding-top: 6.5rem !important;',
    '}',
    '@media (max-width: 420px) {',
    '  .solar360-sheet-controls {',
    '    right: 8px !important;',
    '    top: 84px !important;',
    '  }',
    '  .solar360-sheet-controls > button {',
    '    padding: 8px !important;',
    '    max-width: 40px !important;',
    '  }',
    '  .solar360-sheet-controls > button span { display: none !important; }',
    '  html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .overflow-auto {',
    '    padding-top: 5.5rem !important;',
    '  }',
    '  html.solar360-sheet-view section.relative > .absolute.inset-0.z-10 .absolute.right-3.top-3 > button {',
    '    padding-left: 0.5rem !important;',
    '    padding-right: 0.5rem !important;',
    '    font-size: 11px !important;',
    '  }',
    '}'
  ].join('\\n');
  document.head.appendChild(style);

  /* Nudge Leaflet / 3D after layout settles. Avoid React-mutation loops. */
  function bumpResize() {
    try { window.dispatchEvent(new Event('resize')); } catch (e) {}
    try {
      if (window.visualViewport) {
        window.visualViewport.dispatchEvent(new Event('resize'));
      }
    } catch (e) {}
  }
  setTimeout(bumpResize, 400);
  setTimeout(bumpResize, 1200);

  var FS_EXPAND_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 3H5a2 2 0 0 0-2 2v3"/><path d="M21 8V5a2 2 0 0 0-2-2h-3"/><path d="M3 16v3a2 2 0 0 0 2 2h3"/><path d="M16 21h3a2 2 0 0 0 2-2v-3"/></svg>';
  var FS_COLLAPSE_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M8 3v3a2 2 0 0 1-2 2H3"/><path d="M21 8h-3a2 2 0 0 1-2-2V3"/><path d="M3 16h3a2 2 0 0 1 2 2v3"/><path d="M16 21v-3a2 2 0 0 1 2-2h3"/></svg>';
  var ZOOM_OUT_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/><path d="M8 11h6"/></svg>';
  var ALIGN_ICON = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 6h16"/><path d="M4 12h10"/><path d="M4 18h14"/><path d="M15 10l4 2-4 2"/></svg>';
  if (typeof window.__solar360SheetZoom !== 'number') window.__solar360SheetZoom = 1;

  function isMapFullscreen() {
    return document.documentElement.classList.contains('solar360-map-fs');
  }

  function setMapFullscreen(on) {
    document.documentElement.classList.toggle('solar360-map-fs', !!on);
    var buttons = document.querySelectorAll('[data-solar360="fs-btn"]');
    for (var i = 0; i < buttons.length; i++) {
      var btn = buttons[i];
      btn.setAttribute('aria-pressed', on ? 'true' : 'false');
      btn.setAttribute('aria-label', on ? 'Exit full screen' : 'View full screen');
      btn.innerHTML = (on ? FS_COLLAPSE_ICON + '<span>Exit Full Screen</span>'
        : FS_EXPAND_ICON + '<span>View Full Screen</span>');
    }
    setTimeout(bumpResize, 50);
    setTimeout(bumpResize, 300);
  }

  function findMapSection(root) {
    var scope = root && root.querySelectorAll ? root : document;
    return scope.querySelector('section.relative.isolate')
      || scope.querySelector('.fixed.inset-0.z-40 section.relative')
      || document.querySelector('section.relative.isolate')
      || document.querySelector('.fixed.inset-0.z-40 section.relative');
  }

  /** Selected header view tab label (Map / 3D / Plan / SLD), or ''. */
  function selectedViewLabel() {
    var buttons = document.querySelectorAll('header button');
    for (var i = 0; i < buttons.length; i++) {
      var b = buttons[i];
      var label = (b.textContent || '').replace(/\\s+/g, ' ').trim();
      var selected = /\\bbg-white\\b/.test(b.className || '') && /shadow/.test(b.className || '');
      if (!selected) continue;
      if (label === 'Map' || label.indexOf('Map') === 0) return 'Map';
      if (label === '3D' || label.indexOf('3D') === 0) return '3D';
      if (label === 'Plan' || label.indexOf('Plan') === 0) return 'Plan';
      if (label === 'SLD' || label.indexOf('SLD') === 0) return 'SLD';
    }
    return '';
  }

  /** True only for Plan / SLD — Map & 3D also use absolute inset-0 overlays. */
  function isPlanOrSldView() {
    if (document.querySelector('svg[aria-label="Site plan"]')) return true;
    var tab = selectedViewLabel();
    if (tab === 'Plan' || tab === 'SLD') return true;
    var overlays = document.querySelectorAll('section.relative > .absolute.inset-0.z-10');
    for (var j = 0; j < overlays.length; j++) {
      var t = (overlays[j].textContent || '');
      if (t.indexOf('SITE PLAN') !== -1) return true;
      if (t.indexOf('Professional SLD') !== -1) return true;
      if (t.indexOf('Generate engineering SLD') !== -1) return true;
      if (t.indexOf('SINGLE LINE DIAGRAM') !== -1) return true;
      if (t.indexOf('Regenerate') !== -1 && t.indexOf('Drawing') !== -1) return true;
    }
    return false;
  }

  /** 3D view — Sun Date/Time card is present; host controls must sit top-right. */
  function is3dView() {
    if (isPlanOrSldView()) return false;
    if (selectedViewLabel() === '3D') return true;
    var overlays = document.querySelectorAll('section.relative > .absolute.inset-0.z-10');
    for (var i = 0; i < overlays.length; i++) {
      var el = overlays[i];
      var style = window.getComputedStyle ? window.getComputedStyle(el) : null;
      if (style && (style.display === 'none' || style.visibility === 'hidden')) continue;
      var t = el.textContent || '';
      if (t.indexOf('Sun path') !== -1) return true;
      if (t.indexOf('JUN 21') !== -1 || t.indexOf('DEC 21') !== -1) return true;
      if (el.querySelector('canvas') && t.indexOf('Panel info') !== -1) return true;
    }
    return false;
  }

  function zoomOutView() {
    // Map: Leaflet zoom-out on the visible map pane
    var mapPane = document.querySelector('section.relative .leaflet-container');
    if (mapPane) {
      var parent = mapPane.parentElement;
      var hidden = parent && (/\\binvisible\\b/.test(parent.className || '')
        || /pointer-events-none/.test(parent.className || ''));
      if (!hidden) {
        var zo = mapPane.querySelector('.leaflet-control-zoom-out');
        if (zo) { zo.click(); return; }
      }
    }

    // 3D: wheel zoom-out on the WebGL canvas
    var canvas = document.querySelector('section.relative canvas');
    if (!canvas) return;
    var rect = canvas.getBoundingClientRect();
    var opts = {
      bubbles: true,
      cancelable: true,
      clientX: rect.left + rect.width / 2,
      clientY: rect.top + rect.height / 2,
      deltaX: 0,
      deltaY: 180,
      deltaMode: 0
    };
    try {
      canvas.dispatchEvent(new WheelEvent('wheel', opts));
    } catch (e1) {
      try {
        var ev = document.createEvent('Event');
        ev.initEvent('wheel', true, true);
        ev.deltaY = 180;
        canvas.dispatchEvent(ev);
      } catch (e2) {}
    }
  }

  function findActiveSheetRoot() {
    var overlays = document.querySelectorAll('section.relative > .absolute.inset-0.z-10');
    for (var i = 0; i < overlays.length; i++) {
      var el = overlays[i];
      var style = window.getComputedStyle ? window.getComputedStyle(el) : null;
      if (style && (style.display === 'none' || style.visibility === 'hidden')) continue;
      var t = el.textContent || '';
      if (el.querySelector('svg[aria-label="Site plan"]')) return el;
      if (t.indexOf('SITE PLAN') !== -1) return el;
      if (t.indexOf('Professional SLD') !== -1) return el;
      if (t.indexOf('Generate engineering SLD') !== -1) return el;
      if (t.indexOf('SINGLE LINE DIAGRAM') !== -1) return el;
      if (t.indexOf('Regenerate') !== -1) return el;
      if (t.indexOf('Drawing') !== -1 && t.indexOf('Blocks') !== -1) return el;
    }
    return overlays.length ? overlays[overlays.length - 1] : null;
  }

  function findSheetZoomTarget(sheetRoot) {
    if (!sheetRoot) return null;
    var existing = sheetRoot.querySelector('[data-solar360-zoom-target="1"]');
    if (existing) return existing;
    var scroller = sheetRoot.querySelector('.overflow-auto');
    if (!scroller) return null;
    var inner = scroller.firstElementChild;
    if (!inner) return null;
    inner.setAttribute('data-solar360-zoom-target', '1');
    return inner;
  }

  function applySheetZoom() {
    var z = window.__solar360SheetZoom;
    if (typeof z !== 'number' || !(z > 0)) z = 1;
    z = Math.max(0.5, Math.min(2.5, z));
    window.__solar360SheetZoom = z;
    var root = findActiveSheetRoot();
    var target = findSheetZoomTarget(root);
    if (!target) return;
    target.style.transform = z === 1 ? '' : 'scale(' + z + ')';
    // Never touch margins: the Plan sheet wrapper uses `my-auto` to stay
    // vertically centered, and a fixed margin-bottom pushed it to the bottom.
    // Scaled content already extends the scrollable area right/down, so
    // top-left origin gives equal left/right panning when zoomed in; when
    // zoomed out (<1) scale around the centre so the sheet stays centred.
    target.style.marginTop = '';
    target.style.marginBottom = '';
    target.style.marginLeft = '';
    target.style.marginRight = '';
    target.style.setProperty(
      'transform-origin',
      z < 1 ? 'center center' : 'top left',
      'important'
    );
  }

  function bumpSheetZoom(delta) {
    var cur = typeof window.__solar360SheetZoom === 'number' ? window.__solar360SheetZoom : 1;
    window.__solar360SheetZoom = Math.round((cur + delta) * 100) / 100;
    applySheetZoom();
  }

  function pinchDistance(t0, t1) {
    var dx = t0.clientX - t1.clientX;
    var dy = t0.clientY - t1.clientY;
    return Math.sqrt(dx * dx + dy * dy);
  }

  /** Pinch (and ctrl+wheel on desktop WebView) zoom for Plan / SLD sheets. */
  function wireSheetPinchZoom(sheetRoot) {
    if (!sheetRoot || sheetRoot.getAttribute('data-solar360-pinch') === '1') return;
    var scroller = sheetRoot.querySelector('.overflow-auto');
    if (!scroller) return;
    sheetRoot.setAttribute('data-solar360-pinch', '1');

    var startDist = 0;
    var startZoom = 1;

    scroller.addEventListener('touchstart', function (ev) {
      if (!ev.touches || ev.touches.length !== 2) return;
      startDist = pinchDistance(ev.touches[0], ev.touches[1]);
      startZoom = typeof window.__solar360SheetZoom === 'number' ? window.__solar360SheetZoom : 1;
      var target = findSheetZoomTarget(sheetRoot);
      if (target) target.setAttribute('data-solar360-pinching', '1');
    }, { passive: true });

    scroller.addEventListener('touchmove', function (ev) {
      if (!ev.touches || ev.touches.length !== 2 || !(startDist > 0)) return;
      try { ev.preventDefault(); } catch (e) {}
      var dist = pinchDistance(ev.touches[0], ev.touches[1]);
      var next = startZoom * (dist / startDist);
      window.__solar360SheetZoom = Math.max(0.5, Math.min(2.5, next));
      applySheetZoom();
    }, { passive: false });

    function endPinch() {
      startDist = 0;
      var target = findSheetZoomTarget(sheetRoot);
      if (target) target.removeAttribute('data-solar360-pinching');
      applySheetZoom();
    }
    scroller.addEventListener('touchend', endPinch, { passive: true });
    scroller.addEventListener('touchcancel', endPinch, { passive: true });

    scroller.addEventListener('wheel', function (ev) {
      if (!(ev.ctrlKey || ev.metaKey)) return;
      try { ev.preventDefault(); } catch (e) {}
      var delta = ev.deltaY > 0 ? -0.12 : 0.12;
      bumpSheetZoom(delta);
    }, { passive: false });
  }

  function ensureSheetHostControls(root) {
    var sheetRoot = findActiveSheetRoot();
    if (!sheetRoot) return;

    // Remove old Zoom In/Out buttons if a previous build injected them
    var oldStack = sheetRoot.querySelector('[data-solar360="sheet-controls"]');
    if (oldStack) {
      var staleIn = oldStack.querySelector('[data-solar360="sheet-zoom-in"]');
      var staleOut = oldStack.querySelector('[data-solar360="sheet-zoom-out"]');
      if (staleIn) staleIn.remove();
      if (staleOut) staleOut.remove();
    }

    var stack = sheetRoot.querySelector('[data-solar360="sheet-controls"]');
    if (!stack) {
      stack = document.createElement('div');
      stack.setAttribute('data-solar360', 'sheet-controls');
      stack.className = 'solar360-sheet-controls';
      sheetRoot.appendChild(stack);
    }

    if (!stack.querySelector('[data-solar360="fs-btn"]')) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.setAttribute('data-solar360', 'fs-btn');
      btn.className = 'solar360-fs-btn';
      btn.setAttribute('aria-pressed', isMapFullscreen() ? 'true' : 'false');
      btn.setAttribute('aria-label', isMapFullscreen() ? 'Exit full screen' : 'View full screen');
      btn.innerHTML = isMapFullscreen()
        ? FS_COLLAPSE_ICON + '<span>Exit Full Screen</span>'
        : FS_EXPAND_ICON + '<span>View Full Screen</span>';
      btn.addEventListener('click', function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        setMapFullscreen(!isMapFullscreen());
      }, true);
      stack.appendChild(btn);
    }

    wireSheetPinchZoom(sheetRoot);
    applySheetZoom();
  }

  function ensureMapHostControls(root) {
    var section = findMapSection(root);
    if (!section) return;

    var stack = section.querySelector('[data-solar360="map-controls"]');
    if (!stack) {
      stack = document.createElement('div');
      stack.setAttribute('data-solar360', 'map-controls');
      stack.className = 'solar360-map-controls';
      section.appendChild(stack);
    }

    if (!stack.querySelector('[data-solar360="fs-btn"]')) {
      var btn = document.createElement('button');
      btn.type = 'button';
      btn.setAttribute('data-solar360', 'fs-btn');
      btn.className = 'solar360-fs-btn';
      btn.setAttribute('aria-pressed', isMapFullscreen() ? 'true' : 'false');
      btn.setAttribute('aria-label', isMapFullscreen() ? 'Exit full screen' : 'View full screen');
      btn.innerHTML = isMapFullscreen()
        ? FS_COLLAPSE_ICON + '<span>Exit Full Screen</span>'
        : FS_EXPAND_ICON + '<span>View Full Screen</span>';
      btn.addEventListener('click', function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        setMapFullscreen(!isMapFullscreen());
      }, true);
      stack.appendChild(btn);
    }

    if (!stack.querySelector('[data-solar360="zoom-out"]')) {
      var zoomBtn = document.createElement('button');
      zoomBtn.type = 'button';
      zoomBtn.setAttribute('data-solar360', 'zoom-out');
      zoomBtn.className = 'solar360-zoom-btn';
      zoomBtn.setAttribute('aria-label', 'Zoom out');
      zoomBtn.innerHTML = ZOOM_OUT_ICON + '<span>Zoom Out</span>';
      zoomBtn.addEventListener('click', function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        zoomOutView();
      }, true);
      stack.appendChild(zoomBtn);
    }

    // Close accidental panel gaps when drag is blocked by "Overlaps another panel".
    if (!stack.querySelector('[data-solar360="align-panels"]')) {
      var alignBtn = document.createElement('button');
      alignBtn.type = 'button';
      alignBtn.setAttribute('data-solar360', 'align-panels');
      alignBtn.className = 'solar360-zoom-btn';
      alignBtn.setAttribute('aria-label', 'Align panels');
      alignBtn.setAttribute('title', 'Close gaps between panels on this roof');
      alignBtn.innerHTML = ALIGN_ICON + '<span>Align panels</span>';
      alignBtn.addEventListener('click', function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        try { Solar360Host.postMessage('align-panels'); } catch (e) {}
      }, true);
      stack.appendChild(alignBtn);
    }
  }

  /** When web toast says panels overlap, tip the user toward Align panels. */
  (function watchOverlapToasts() {
    if (window.__solar360OverlapWatch) return;
    window.__solar360OverlapWatch = true;
    var lastAt = 0;
    try {
      var mo = new MutationObserver(function () {
        var nodes = document.querySelectorAll('[role="status"], [class*="toast"], [class*="Toast"]');
        for (var i = 0; i < nodes.length; i++) {
          var t = (nodes[i].textContent || '');
          if (t.indexOf('Overlaps another panel') === -1) continue;
          var now = Date.now();
          if (now - lastAt < 2500) return;
          lastAt = now;
          try { Solar360Host.postMessage('overlap-hint'); } catch (e) {}
          return;
        }
      });
      mo.observe(document.body || document.documentElement, { childList: true, subtree: true });
    } catch (e) {}
  })();

  function notifyClose() {
    try { Solar360Host.postMessage('close'); } catch (e) {}
  }

  /** Share dialog "Open preview" uses target=_blank — WebView often drops that.
   *  Capture /p/<code> clicks and hand them to Flutter's preview screen. */
  function wirePreviewLinks(root) {
    var scope = root && root.querySelectorAll ? root : document;
    var anchors = scope.querySelectorAll
      ? scope.querySelectorAll('a[href]')
      : [];
    for (var i = 0; i < anchors.length; i++) {
      var a = anchors[i];
      if (a.dataset.solar360Preview) continue;
      var href = a.getAttribute('href') || '';
      var abs = '';
      try { abs = a.href || href; } catch (e) { abs = href; }
      if (!/\\/p\\/[A-Za-z0-9_-]{6,}/.test(abs) && !/\\/p\\/[A-Za-z0-9_-]{6,}/.test(href)) {
        continue;
      }
      a.dataset.solar360Preview = '1';
      a.addEventListener('click', function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        var link = '';
        try { link = this.href || this.getAttribute('href') || ''; } catch (err) {}
        if (!link) return;
        try { Solar360Host.postMessage('preview:' + link); } catch (err2) {}
      }, true);
    }
  }

  function wireBack(root) {
    var scope = root || document;
    var anchors = scope.querySelectorAll('a[href]');
    for (var i = 0; i < anchors.length; i++) {
      var a = anchors[i];
      if (a.dataset.solar360Back) continue;
      var href = a.getAttribute('href') || '';
      var isLeadBack = /\\/solar\\/leads(\\/|\$)/.test(href)
        && href.indexOf('/solar/designs/') === -1;
      if (!isLeadBack) continue;
      a.dataset.solar360Back = '1';
      a.addEventListener('click', function (ev) {
        ev.preventDefault();
        ev.stopPropagation();
        notifyClose();
      }, true);
    }
  }

  /**
   * Panels must stay a uniform solar-blue in the app. The web "Sun access" heat map
   * paints each panel red→yellow→green from analysis; after analysis the designer
   * also auto-enables that toggle. Turn it off (and keep it off) so every panel
   * uses the same material colour. Heat map remains available on the web designer.
   */
  function ensureUniformPanelColors() {
    try {
      var buttons = document.querySelectorAll('button');
      for (var i = 0; i < buttons.length; i++) {
        var b = buttons[i];
        var text = (b.textContent || '').replace(/\\s+/g, ' ');
        if (text.indexOf('Sun access') === -1) continue;
        b.setAttribute('data-solar360-hide-heat', '1');
        b.style.setProperty('display', 'none', 'important');
        var on = /bg-teal-600/.test(b.className || '');
        if (on && !b.disabled) {
          try { b.click(); } catch (err) {}
        }
      }
      var nodes = document.querySelectorAll('div');
      for (var j = 0; j < nodes.length; j++) {
        var el = nodes[j];
        if (el.getAttribute('data-solar360-heat-legend') === '1') continue;
        var t = (el.textContent || '').replace(/\\s+/g, ' ').trim();
        if (t.indexOf('Sun access') !== 0) continue;
        if (!el.querySelector('[style*="linear-gradient"]')) continue;
        el.setAttribute('data-solar360-heat-legend', '1');
        el.style.setProperty('display', 'none', 'important');
      }
    } catch (e) {}
  }

  /** Hide the web "SVG" download button on Plan / SLD (app only). */
  function hideSheetSvgButtons() {
    var root = findActiveSheetRoot();
    if (!root) return;
    var btns = root.querySelectorAll('button');
    for (var i = 0; i < btns.length; i++) {
      var b = btns[i];
      if (b.getAttribute('data-solar360')) continue;
      var t = (b.textContent || '').replace(/\\s+/g, ' ').trim().toUpperCase();
      if (t === 'SVG') b.style.setProperty('display', 'none', 'important');
    }
  }

  /** Toggle sheet/3D classes; keep host controls placed for the active view. */
  function syncSheetViewMode() {
    try {
      var sheet = isPlanOrSldView();
      var is3d = is3dView();
      var tab = selectedViewLabel();
      var wasSheet = document.documentElement.classList.contains('solar360-sheet-view');
      var prevTab = window.__solar360SheetTab || '';
      document.documentElement.classList.toggle('solar360-sheet-view', !!sheet);
      document.documentElement.classList.toggle('solar360-3d-view', !!is3d && !sheet);
      // Pinch-zoom from Plan was carrying into SLD and leaving the diagram skewed.
      if (sheet && (tab === 'Plan' || tab === 'SLD') && prevTab !== tab) {
        window.__solar360SheetZoom = 1;
        window.__solar360SheetTab = tab;
        try { applySheetZoom(); } catch (eZoom) {}
      } else if (!sheet) {
        window.__solar360SheetTab = tab || '';
      }
      if (sheet) {
        ensureSheetHostControls(document);
        hideSheetSvgButtons();
      } else {
        ensureMapHostControls(document);
        // Reset sheet zoom when leaving Plan/SLD so next open starts at 1x
        if (wasSheet) {
          window.__solar360SheetZoom = 1;
          window.__solar360SheetTab = '';
        }
      }
    } catch (e) {}
  }

  function onDomAdded(root) {
    wireBack(root);
    wirePreviewLinks(root);
    ensureMapHostControls(root);
    ensureSheetHostControls(root);
    ensureUniformPanelColors();
    syncSheetViewMode();
  }

  onDomAdded(document);
  // Analysis finishes async and flips heat map on — poll lightly to keep panels uniform.
  setInterval(ensureUniformPanelColors, 1200);
  setInterval(syncSheetViewMode, 900);
  var mo = new MutationObserver(function (mutations) {
    for (var i = 0; i < mutations.length; i++) {
      var nodes = mutations[i].addedNodes;
      for (var j = 0; j < nodes.length; j++) {
        if (nodes[j].nodeType === 1) onDomAdded(nodes[j]);
      }
    }
  });
  mo.observe(document.documentElement, { childList: true, subtree: true });

  window.addEventListener('popstate', function () {
    if (!/\\/solar\\/designs\\//.test(location.pathname)) notifyClose();
  });

  document.addEventListener('keydown', function (ev) {
    if (ev.key === 'Escape' && isMapFullscreen()) {
      setMapFullscreen(false);
    }
  }, true);
})();
''');
  }

  bool _isLoginUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');
    return path.endsWith('/login') || path == '/login';
  }

  bool _isSameAppHost(Uri uri) {
    final host = uri.host.toLowerCase();
    final originHost = _webOrigin.host.toLowerCase();
    if (host.isEmpty || originHost.isEmpty) return false;
    return host == originHost;
  }

  bool _isExternalAppUrl(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'tel' ||
        scheme == 'mailto' ||
        scheme == 'whatsapp' ||
        scheme == 'intent') {
      return true;
    }
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'wa.me' ||
        host.endsWith('.whatsapp.com') ||
        host == 'api.whatsapp.com';
  }

  /// Public customer preview path: `/p/<share_code>` (optional trailing slash).
  bool _isPublicPreviewPath(String path) {
    final normalized = path.replaceAll(RegExp(r'/+$'), '');
    return RegExp(r'^/p/[A-Za-z0-9_-]{6,}$').hasMatch(normalized);
  }

  NavigationDecision _handleNavigation(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) return NavigationDecision.prevent;

    // Esri tiles / assets — never block.
    if (!request.isMainFrame) return NavigationDecision.navigate;

    if (uri.scheme == 'about' || uri.scheme == 'data') {
      return NavigationDecision.navigate;
    }
    // Report / Plan / SLD downloads use blob: URLs — navigating there shows
    // ERR_FILE_NOT_FOUND. Bytes go to Flutter via Solar360Host bridge.
    if (uri.scheme == 'blob') {
      return NavigationDecision.prevent;
    }

    if (_isExternalAppUrl(uri)) {
      _openExternal(uri);
      return NavigationDecision.prevent;
    }

    if (uri.scheme == 'http' || uri.scheme == 'https') {
      if (_isSameAppHost(uri)) {
        final path = uri.path;
        // Share → "Open preview" must open the in-app 3D preview, not leave.
        if (_isPublicPreviewPath(path)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _openPublicPreview(request.url);
          });
          return NavigationDecision.prevent;
        }
        // Leaving the designer via full navigation → close Flutter screen.
        if (!path.contains('/solar/designs/') &&
            !path.contains('/login') &&
            path.isNotEmpty &&
            path != '/') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).maybePop();
          });
          return NavigationDecision.prevent;
        }
        return NavigationDecision.navigate;
      }
      return NavigationDecision.navigate;
    }

    return NavigationDecision.navigate;
  }

  /// Snaps panel centres onto each roof's grid and reloads the designer.
  /// Work-around when WebView drag rejects gap-closing with "Overlaps another panel".
  Future<void> _alignPanelsAndReload() async {
    if (_aligningPanels || !mounted) return;
    _aligningPanels = true;
    showAppSnackBar(context, 'Aligning panels…');
    try {
      final api = ref.read(solarDesignApiProvider);
      final detail = await api.getById(widget.designId);
      final lat = detail.centerLat;
      final lng = detail.centerLng;
      if (lat == null || lng == null) {
        if (mounted) {
          showAppSnackBar(context, 'Design has no map location', isError: true);
        }
        return;
      }
      final before = detail.design;
      final aligned = PanelGapAligner.align(
        Map<String, dynamic>.from(before),
        centerLat: lat,
        centerLng: lng,
      );
      final beforePanels = before['panels'];
      final afterPanels = aligned['panels'];
      final unchanged = identical(aligned, before) ||
          (beforePanels is List &&
              afterPanels is List &&
              beforePanels.length == afterPanels.length &&
              _panelListsEqual(beforePanels, afterPanels));
      if (unchanged) {
        if (mounted) {
          showAppSnackBar(context, 'Panels already aligned');
        }
        return;
      }
      await api.save(
        id: widget.designId,
        body: {
          'name': detail.name,
          'center_lat': lat,
          'center_lng': lng,
          'map_zoom': detail.mapZoom,
          'design': aligned,
        },
      );
      if (!mounted) return;
      showAppSnackBar(context, 'Panels aligned');
      final controller = _controller;
      if (controller != null) {
        await controller.reload();
      }
    } catch (e) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not align panels',
          isError: true,
        );
      }
    } finally {
      _aligningPanels = false;
    }
  }

  bool _panelListsEqual(List before, List after) {
    for (var i = 0; i < before.length; i++) {
      final a = before[i];
      final b = after[i];
      if (a is! Map || b is! Map) return false;
      if ('${a['lat']}' != '${b['lat']}' || '${a['lng']}' != '${b['lng']}') {
        return false;
      }
    }
    return true;
  }

  /// Web Report / Plan PNG·SVG / SLD PDF·SVG → `<a download href="blob:…">`.
  /// Bridge into app Downloads (same files as desktop Chrome).
  Future<void> _saveDownloadFromWebDesigner(String payload) async {
    if (_savingDownload || !mounted) return;
    final nl = payload.indexOf('\n');
    if (nl <= 0 || nl >= payload.length - 1) {
      showAppSnackBar(context, 'Could not save the download', isError: true);
      return;
    }
    final rawName = payload.substring(0, nl).trim();
    final dataUrl = payload.substring(nl + 1).trim();
    // SVG blobs use `data:image/svg+xml;charset=utf-8;base64,…` — allow
    // optional mime parameters between type and `base64`.
    final match = RegExp(
      r'^data:([^;,]+)(?:;[^;]*?)*;base64,(.+)$',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(dataUrl);
    if (match == null) {
      showAppSnackBar(context, 'Could not save the download', isError: true);
      return;
    }
    _savingDownload = true;
    try {
      final mime = (match.group(1) ?? '').toLowerCase();
      final bytes = Uint8List.fromList(base64Decode(match.group(2)!));
      final filename = _designerExportFilename(rawName, mime);
      // Many Android devices have no SVG viewer; opening after a successful
      // MediaStore write throws and falsely shows "Could not save…".
      final isSvg =
          filename.toLowerCase().endsWith('.svg') || mime.contains('svg');
      try {
        await saveBytesAsDownload(
          bytes: bytes,
          fileName: filename,
          openAfterSave: !isSvg,
        );
      } catch (_) {
        // Fallback when MediaStore / Downloads channel is unavailable.
        if (isSvg) {
          try {
            await PdfHelper.saveAndOpenBytes(bytes, filename: filename);
          } catch (_) {
            // Temp write may succeed while open fails — file is still saved.
          }
        } else {
          await PdfHelper.saveAndOpenBytes(bytes, filename: filename);
        }
      }
      _downloadSucceededAt = DateTime.now();
      if (mounted) {
        showAppSnackBar(context, _designerExportSuccessMessage(filename));
      }
    } catch (e) {
      if (mounted) {
        showAppSnackBar(
          context,
          'Could not save the download',
          isError: true,
        );
      }
    } finally {
      _savingDownload = false;
    }
  }

  String _designerExportFilename(String rawName, String mime) {
    final safe = rawName
        .replaceAll(RegExp(r'[^\w.-]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final lower = safe.toLowerCase();
    if (lower.endsWith('.pdf') ||
        lower.endsWith('.png') ||
        lower.endsWith('.svg') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg')) {
      return safe.isEmpty ? 'Solar-Design-export.pdf' : safe;
    }
    final base = safe.isEmpty ? 'Solar-Design-export' : safe;
    if (mime.contains('png')) return '$base.png';
    if (mime.contains('svg')) return '$base.svg';
    if (mime.contains('jpeg') || mime.contains('jpg')) return '$base.jpg';
    return '$base.pdf';
  }

  String _designerExportSuccessMessage(String filename) {
    final lower = filename.toLowerCase();
    if (lower.endsWith('-plan.png') || lower.endsWith('-plan.svg')) {
      return 'Site plan downloaded';
    }
    if (lower.contains('-sld.') || lower.endsWith('-sld.pdf') || lower.endsWith('-sld.svg')) {
      return 'SLD downloaded';
    }
    if (lower.endsWith('.png')) return 'PNG downloaded';
    if (lower.endsWith('.svg')) return 'SVG downloaded';
    if (lower.contains('report')) return 'PDF report downloaded';
    return 'Downloaded $filename';
  }

  Future<void> _openPublicPreview(String url) async {
    if (!mounted || _openingPreview) return;
    var resolved = url.trim();
    if (resolved.isEmpty) return;
    // Relative /p/… from the WebView
    if (resolved.startsWith('/')) {
      final base = ApiConstants.webAppBaseUrl.replaceAll(RegExp(r'/+$'), '');
      resolved = '$base$resolved';
    }
    final uri = Uri.tryParse(resolved);
    if (uri == null || !_isPublicPreviewPath(uri.path)) return;

    _openingPreview = true;
    try {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SolarDesignPreviewScreen(
            url: resolved,
            title: '3D preview',
          ),
        ),
      );
    } finally {
      _openingPreview = false;
    }
  }

  Future<void> _openExternal(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
      _hostScriptInjected = false;
    });
    final controller = _controller;
    if (controller == null) {
      await _bootstrap();
      return;
    }
    await _loadBootstrapHtml(controller);
  }

  Future<void> _onClose() async {
    if (mounted) await Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    final media = MediaQuery.of(context);
    // Use viewPadding: with edge-to-edge, padding.top is often 0 while the
    // status bar still covers the WebView (company name under the clock).
    // Bottom inset stays in injected CSS so the tools panel can scroll fully.
    final safePadding = EdgeInsets.only(
      top: media.viewPadding.top,
      left: media.viewPadding.left,
      right: media.viewPadding.right,
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.white,
        statusBarIconBrightness: Brightness.dark,
        systemStatusBarContrastEnforced: true,
      ),
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        backgroundColor: Colors.white,
        body: Padding(
          padding: safePadding,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (_error != null)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.view_in_ar_outlined, size: 40),
                        const SizedBox(height: 12),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _reload,
                          child: const Text('Retry'),
                        ),
                        TextButton(
                          onPressed: _onClose,
                          child: const Text('Close'),
                        ),
                      ],
                    ),
                  ),
                )
              else if (controller != null)
                WebViewWidget(controller: controller)
              else
                const SizedBox.expand(),
              if (_loading)
                const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: LinearProgressIndicator(minHeight: 2),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
