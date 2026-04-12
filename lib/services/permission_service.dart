import 'package:shared_preferences/shared_preferences.dart';

class PermissionService {
  static final PermissionService _instance = PermissionService._internal();
  factory PermissionService() => _instance;
  PermissionService._internal();

  static String? _userRole;
  static bool _isAdminLoggedIn = false;

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _userRole = prefs.getString('user_role')?.toUpperCase().trim();
    _isAdminLoggedIn = prefs.getBool('is_admin_logged_in') ?? false;
  }

  // Common check for any staff/admin access
  static bool get isAnyAdmin => _isAdminLoggedIn;

  // Role names
  static const String ROLE_MASTER = 'MASTER';
  static const String ROLE_PARTNER = 'PARTNER';
  static const String ROLE_MANAGER = 'MANAGER';
  static const String ROLE_RECORDER = 'RECORDER';
  static const String ROLE_OBSERVER = 'VIEWER'; // Maps to 'viewer' in database

  // 1. [OBSERVER] - No rights (Read-Only). No Add/Edit/Delete/Import.
  static bool get isReadOnly => !_isAdminLoggedIn && _userRole == ROLE_OBSERVER;

  // 2. [RECORDER] - Can Add Only. Can Create Party. Cannot Edit/Delete.
  static bool get canAddTransaction =>
      _isAdminLoggedIn ||
      _userRole == ROLE_MASTER ||
      _userRole == ROLE_PARTNER ||
      _userRole == ROLE_MANAGER ||
      _userRole == ROLE_RECORDER;

  static bool get canManageParties =>
      _isAdminLoggedIn ||
      _userRole == ROLE_MASTER ||
      _userRole == ROLE_PARTNER ||
      _userRole == ROLE_MANAGER ||
      _userRole == ROLE_RECORDER; // Recorder can create parties

  // 3. [MANAGER] - Full rights in ledger. No Admin Control.
  static bool get canEditTransaction =>
      _isAdminLoggedIn ||
      _userRole == ROLE_MASTER ||
      _userRole == ROLE_PARTNER ||
      _userRole == ROLE_MANAGER; // Recorder cannot edit

  static bool get canDeleteData =>
      _isAdminLoggedIn ||
      _userRole == ROLE_MASTER ||
      _userRole == ROLE_PARTNER ||
      _userRole == ROLE_MANAGER; // Recorder cannot delete

  // 4. [PARTNER] - Has Admin Control, but limited to Adding members.
  static bool get canAccessAdminControl =>
      _isAdminLoggedIn || _userRole == ROLE_MASTER || _userRole == ROLE_PARTNER;

  static bool get canEditExistingMembers =>
      _isAdminLoggedIn ||
      _userRole == ROLE_MASTER; // Partners can only Add, not Edit

  static bool get canAccessBin =>
      _isAdminLoggedIn ||
      _userRole == ROLE_MASTER ||
      _userRole == ROLE_PARTNER ||
      _userRole == ROLE_MANAGER;

  // Master only for master authority logic
  static bool get isMaster => _isAdminLoggedIn || _userRole == ROLE_MASTER;

  // Helper to re-init if role changes (e.g. after login)
  static Future<void> refresh() async => init();
}
