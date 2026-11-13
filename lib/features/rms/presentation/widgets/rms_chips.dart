import 'package:flutter/material.dart';

import 'package:solar_sales/core/theme/app_design.dart';

const _onlineGreen = Color(0xFF059669);
const _offlineRose = Color(0xFFE11D48);
const _unknownGrey = Color(0xFF64748B);
const _lowAmber = Color(0xFFD97706);

class RmsStatusChip extends StatelessWidget {
  const RmsStatusChip({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final s = status.toLowerCase();
    late Color color;
    late String label;
    if (s == 'online') {
      color = _onlineGreen;
      label = 'Online';
    } else if (s == 'offline') {
      color = _offlineRose;
      label = 'Offline';
    } else {
      color = _unknownGrey;
      label = 'Unknown';
    }
    return _Chip(label: label, color: color);
  }
}

class RmsOemChip extends StatelessWidget {
  const RmsOemChip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = label.trim().isEmpty ? 'OEM' : label.trim();
    return _Chip(label: text, color: scheme.primary);
  }
}

class RmsLowGenChip extends StatelessWidget {
  const RmsLowGenChip({super.key});

  @override
  Widget build(BuildContext context) {
    return const _Chip(label: 'Low gen', color: _lowAmber);
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
      ),
    );
  }
}
