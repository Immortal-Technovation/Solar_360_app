import 'package:solar_sales/features/auth/presentation/providers/auth_state.dart';

/// Permission gates for RMS Monitoring — keep in sync with web Monitoring.
class RmsAccess {
  RmsAccess._();

  static const read = 'rms.read';
  static const update = 'rms.update';
  static const companySettingsUpdate = 'companySettings.update';

  /// Page / drawer / quick-action visibility.
  static bool canRead(AuthState auth) {
    if (auth.isCustomerSession) return false;
    return auth.hasAny(const [read, update, companySettingsUpdate]);
  }

  /// Connect cloud, register plant, link lead (or use API `can_update`).
  static bool canUpdate(AuthState auth) {
    if (auth.isCustomerSession) return false;
    return auth.hasAny(const [update, companySettingsUpdate]);
  }

  static bool canOpenLead(AuthState auth) {
    return auth.hasAny(const ['leads.read', 'lead.read']);
  }
}
