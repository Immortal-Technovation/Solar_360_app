import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:solar_sales/features/rms/data/models/rms_models.dart';
import 'package:solar_sales/features/rms/presentation/providers/rms_providers.dart';
import 'package:solar_sales/shared/utils/app_snackbar.dart';
import 'package:solar_sales/shared/utils/formatters.dart';

Future<Map<String, dynamic>?> showRmsRegisterUserSheet(
  BuildContext context, {
  required RmsStatus status,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _RmsRegisterUserSheet(status: status),
  );
}

class _RmsRegisterUserSheet extends ConsumerStatefulWidget {
  const _RmsRegisterUserSheet({required this.status});

  final RmsStatus status;

  @override
  ConsumerState<_RmsRegisterUserSheet> createState() =>
      _RmsRegisterUserSheetState();
}

class _RmsRegisterUserSheetState extends ConsumerState<_RmsRegisterUserSheet> {
  late String _oem;
  final _loggerSn = TextEditingController();
  final _name = TextEditingController();
  final _mobile = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _leadSearch = TextEditingController();
  Timer? _debounce;
  List<RmsCandidate> _candidates = const [];
  RmsCandidate? _selectedLead;
  bool _searching = false;

  List<RmsBrand> get _brands {
    if (widget.status.brands.isNotEmpty) return widget.status.brands;
    return const [
      RmsBrand(id: 'utl', label: 'UTL / Fujiyama', short: 'UTL'),
      RmsBrand(id: 'growatt', label: 'Growatt', short: 'Growatt'),
      RmsBrand(id: 'solarman', label: 'Solarman', short: 'Solarman'),
    ];
  }

  @override
  void initState() {
    super.initState();
    _oem = _brands.first.id;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _loggerSn.dispose();
    _name.dispose();
    _mobile.dispose();
    _email.dispose();
    _password.dispose();
    _leadSearch.dispose();
    super.dispose();
  }

  void _onLeadQuery(String value) {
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
        final list =
            await ref.read(rmsApiServiceProvider).candidates(q: q);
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

  void _pickLead(RmsCandidate c) {
    setState(() {
      _selectedLead = c;
      _leadSearch.text = c.label;
      _candidates = const [];
      if (_name.text.trim().isEmpty) _name.text = c.fullName;
      if (_email.text.trim().isEmpty) _email.text = c.email;
      if (_mobile.text.trim().isEmpty) _mobile.text = c.mobile;
    });
  }

  void _submit() {
    final loggerSn = _loggerSn.text.trim();
    if (loggerSn.isEmpty) {
      showAppSnackBar(context, 'Logger SN is required', isError: true);
      return;
    }
    final body = <String, dynamic>{
      'oem': _oem,
      'logger_sn': loggerSn,
    };
    if (_selectedLead != null) {
      body['lead_id'] = _selectedLead!.leadId;
    }
    final name = _name.text.trim();
    final email = _email.text.trim();
    final mobile = _mobile.text.trim();
    final password = _password.text;
    if (name.isNotEmpty) body['name'] = name;
    if (email.isNotEmpty) body['email'] = email;
    if (mobile.isNotEmpty) body['mobile'] = mobile;
    if (password.isNotEmpty) body['password'] = password;

    if (_selectedLead == null) {
      if (name.isEmpty || email.isEmpty || mobile.isEmpty) {
        showAppSnackBar(
          context,
          'Name, email, and mobile are required without a lead',
          isError: true,
        );
        return;
      }
      if (password.isEmpty) {
        showAppSnackBar(
          context,
          'Portal password is required for a new customer',
          isError: true,
        );
        return;
      }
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
              'Register user',
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 6),
            Text(
              'Creates a customer portal login and links the logger SN.',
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
                setState(() => _oem = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _loggerSn,
              decoration: const InputDecoration(
                labelText: 'Logger SN',
                helperText: 'Wi-Fi stick / logger QR',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _leadSearch,
              decoration: InputDecoration(
                labelText: 'Link existing lead (optional)',
                suffixIcon: _searching
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : (_selectedLead != null
                        ? IconButton(
                            tooltip: 'Clear',
                            onPressed: () => setState(() {
                              _selectedLead = null;
                              _leadSearch.clear();
                            }),
                            icon: const Icon(Icons.clear),
                          )
                        : const Icon(Icons.search)),
              ),
              onChanged: _onLeadQuery,
            ),
            if (_candidates.isNotEmpty)
              ..._candidates.take(8).map(
                    (c) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(c.label),
                      subtitle: Text(
                        [
                          if (c.mobile.isNotEmpty) c.mobile,
                          if (c.email.isNotEmpty) c.email,
                        ].join(' · '),
                      ),
                      onTap: () => _pickLead(c),
                    ),
                  ),
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _mobile,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Mobile'),
            ),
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
                labelText: 'Portal password',
                helperText:
                    'Required unless linking a lead that already has a customer',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _submit,
              child: const Text('Register'),
            ),
          ],
        ),
      ),
    );
  }
}
