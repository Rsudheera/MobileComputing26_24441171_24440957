enum InstituteRole { ownerAdmin, adminStaff }

class InstituteContext {
  InstituteContext({
    required this.id,
    required this.code,
    required this.name,
    required this.timezone,
    required this.membershipId,
    required this.role,
    required Set<String> grants,
  }) : grants = Set.unmodifiable(grants);

  final String id, code, name, timezone, membershipId;
  final InstituteRole role;
  final Set<String> grants;

  static const staffPermissions = {
    'ENROLMENT_MANAGE', 'PAYMENT_RECORD', 'ATTENDANCE_RECORD',
    'REPORT_VIEW', 'REPORT_EXPORT', 'RECIPIENT_MANAGE',
    'NOTIFICATION_MANAGE',
  };
  static const ownerPermissions = {
    ...staffPermissions, 'STAFF_MANAGE', 'INSTITUTE_SETTINGS',
  };

  bool get isOwner => role == InstituteRole.ownerAdmin;
  String get roleLabel => isOwner ? 'Owner administrator' : 'Administrative staff';

  // UI capability only. Server RLS and RPC checks remain authoritative.
  bool hasPermission(String code) => isOwner
      ? ownerPermissions.contains(code)
      : staffPermissions.contains(code) && grants.contains(code);
}
