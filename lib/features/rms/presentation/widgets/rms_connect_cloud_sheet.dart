import 'package:flutter/material.dart';

import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/shared/utils/app_snackbar.dart';

Future<Map<String, dynamic>?> showRmsConnectCloudSheet(
  BuildContext context, {
  required RmsStatus status,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _RmsConnectCloudSheet(status: status),
  );
}

class _RmsConnectCloudSheet extends StatefulWidget {
  const _RmsConnectCloudSheet({required this.status});

  final RmsStatus status;

  @override
  State<_RmsConnectCloudSheet> createState() => _RmsConnectCloudSheetState();
}

class _RmsConnectCloudSheetState extends State<_RmsConnectCloudSheet> {
  late String _oem;
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _appId = TextEditingController();
  final _appSecret = TextEditingController();
  bool _enabled = true;

  List<RmsBrand> get _brands {
    if (widget.status.brands.isNotEmpty) return widget.status.brands;
    return const [
      RmsBrand(id: 'utl', label: 'UTL / Fujiyama', short: 'UTL'),
      RmsBrand(id: 'growatt', label: 'Growatt', short: 'Growatt'),
      RmsBrand(
        id: 'solarman',
        label: 'Solarman (Deye / white-label)',
        short: 'Solarman',
        extraFields: ['app_id', 'app_secret'],
      ),
    ];
  }

  RmsBrand get _selected {
    return _brands.firstWhere(
      (b) => b.id == _oem,
      orElse: () => _brands.first,
    );
  }

  bool get _needsSolarmanExtras =>
      _selected.extraFields.contains('app_id') ||
      _selected.extraFields.contains('app_secret') ||
      _oem == 'solarman';

  @override
  void initState() {
    super.initState();
    _oem = _brands.first.id;
    _prefillOem(_oem);
  }

  void _prefillOem(String oem) {
    final existing = widget.status.oems.where((o) => o.id == oem);
    if (existing.isEmpty) {
      _email.clear();
      _appId.clear();
      return;
    }
    final o = existing.first;
    _email.text = o.email;
    _appId.text = o.appId ?? '';
    _enabled = o.enabled || o.configured;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _appId.dispose();
    _appSecret.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _email.text.trim();
    if (email.isEmpty) {
      showAppSnackBar(context, 'Email is required', isError: true);
      return;
    }
    final body = <String, dynamic>{
      'oem': _oem,
      'email': email,
      'enabled': _enabled,
    };
    final password = _password.text;
    if (password.isNotEmpty) body['password'] = password;
    if (_needsSolarmanExtras) {
      final appId = _appId.text.trim();
      if (appId.isNotEmpty) body['app_id'] = appId;
      final secret = _appSecret.text;
      if (secret.isNotEmpty) body['app_secret'] = secret;
    }
    Navigator.pop(context, body);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final scheme = Theme.of(context).colorScheme;

    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Connect cloud',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              'Company portal email and password. Live data is pulled for plants on that account.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              value: _oem,
              decoration: const InputDecoration(labelText: 'Brand'),
              items: [
                for (final b in _brands)
                  DropdownMenuItem(value: b.id, child: Text(b.label)),
              ],
              onChanged: (v) {
                if (v == null) return;
                setState(() {
                  _oem = v;
                  _prefillOem(v);
                });
              },
            ),
            if (_selected.loginHint.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                _selected.loginHint,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(labelText: 'Email'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password',
                helperText: 'Leave blank to keep the saved password',
              ),
            ),
            if (_needsSolarmanExtras) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _appId,
                decoration: const InputDecoration(labelText: 'App ID'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _appSecret,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'App Secret',
                  helperText:
                      'App ID and App Secret from the Solarman developer account. Leave blank to keep saved secret.',
                ),
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enabled'),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _submit,
              child: const Text('Save connection'),
            ),
          ],
        ),
      ),
    );
  }
}
