import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'services/cloud_sync_service.dart';
import 'manage_members_page.dart';

class AdminControlPage extends StatefulWidget {
  const AdminControlPage({super.key});

  @override
  State<AdminControlPage> createState() => _AdminControlPageState();
}

class _AdminControlPageState extends State<AdminControlPage> {
  final _supabase = Supabase.instance.client;
  String _userRole = 'ADMIN';
  String _adminEmail = '';
  String _adminMobile = '';

  // Separate PINs
  String _loginPin = '1234';
  String _actionPin = '1234';

  @override
  void initState() {
    super.initState();
    _loadAdminInfo();
  }

  Future<void> _loadAdminInfo() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();

    // Sync from Supabase Cloud Authority
    try {
      debugPrint('📡 [SUPABASE] Pulling Master Authority credentials...');
      final response = await _supabase
          .from('system_config')
          .select()
          .eq('id', 'master_auth')
          .maybeSingle()
          .timeout(const Duration(seconds: 15));

      if (response != null) {
        final data = response;
        await prefs.setString('master_email', data['email'] ?? '');
        await prefs.setString('master_mobile', data['mobile'] ?? '');
        await prefs.setString('master_login_pin', data['login_pin'] ?? '');
        await prefs.setString('master_action_pin', data['action_pin'] ?? '');
        debugPrint('✅ [SUPABASE] Cloud Auth credentials mirrored locally.');
      }
    } catch (e) {
      debugPrint('[SUPABASE] Sync Error on Load: $e');
    }

    if (mounted) {
      setState(() {
        _userRole = prefs.getString('user_role') ?? 'ADMIN';
        _adminEmail =
            prefs.getString('master_email') ?? 'brijesh.n.b08@gmail.com';
        _adminMobile = prefs.getString('master_mobile') ?? '8657137787';
        _loginPin =
            prefs.getString('master_login_pin') ??
            prefs.getString('master_pin') ??
            '1234';
        _actionPin = prefs.getString('master_action_pin') ?? '1234';
      });
    }
  }

  // Action PIN for verification
  Future<void> _verifyAndUnlock() async {
    final pinController = TextEditingController();

    final bool? verified = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.lock_person_rounded, color: Colors.indigo),
            SizedBox(width: 12),
            Text('Verify PIN', style: TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Enter your 4-digit Master ACTION PIN to access configuration.',
              style: TextStyle(fontSize: 13, color: Colors.grey),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: pinController,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.bold,
                letterSpacing: 10,
              ),
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.grey.shade50,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                  borderSide: BorderSide.none,
                ),
                hintText: '****',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () {
              if (pinController.text == _actionPin) {
                Navigator.pop(context, true);
              } else {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Invalid PIN!')));
              }
            },
            child: const Text('UNLOCK'),
          ),
        ],
      ),
    );

    if (verified == true) {
      _showMasterManagementDialog();
    }
  }

  void _showMasterManagementDialog() {
    final emailController = TextEditingController(text: _adminEmail);
    final mobileController = TextEditingController(text: _adminMobile);
    final loginPinController = TextEditingController(text: _loginPin);
    final actionPinController = TextEditingController(text: _actionPin);

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Master Authority Control',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
            ),
            Text(
              'Strict Privilege Management',
              style: TextStyle(
                fontSize: 10,
                color: Colors.indigo,
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildInputField(
                emailController,
                'Master Email Address',
                Icons.alternate_email_rounded,
              ),
              const SizedBox(height: 16),
              _buildInputField(
                mobileController,
                'Master Mobile Number',
                Icons.phone_android_rounded,
                digitOnly: true,
                limit: 10,
              ),
              const Divider(height: 32),

              _buildInputField(
                loginPinController,
                'Update LOGIN PIN',
                Icons.login_rounded,
                digitOnly: true,
                limit: 4,
              ),
              const SizedBox(height: 10),
              const Text(
                'Used strictly for signing into the app dashboard.',
                style: TextStyle(fontSize: 9, color: Colors.blueGrey),
              ),

              const SizedBox(height: 20),
              _buildInputField(
                actionPinController,
                'Update ACTION PIN',
                Icons.shield_rounded,
                digitOnly: true,
                limit: 4,
              ),
              const SizedBox(height: 10),
              const Text(
                'PIN for sensitive Master identity settings.',
                style: TextStyle(fontSize: 9, color: Colors.redAccent),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.indigo.shade700,
              foregroundColor: Colors.white,
            ),
            onPressed: () async {
              final String newLoginPin = loginPinController.text.trim();
              final String newActionPin = actionPinController.text.trim();

              if (newLoginPin.length != 4 || newActionPin.length != 4) {
                _showToast('Both PINs must be exactly 4 digits', isError: true);
                return;
              }

              // 1. Update Local Storage
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString(
                'master_email',
                emailController.text.trim(),
              );
              await prefs.setString(
                'master_mobile',
                mobileController.text.trim(),
              );
              await prefs.setString('master_login_pin', newLoginPin);
              await prefs.setString('master_action_pin', newActionPin);
              await prefs.remove('master_pin');

              // 2. Sync to Supabase Cloud Authority
              _showToast('🔄 Syncing with Supabase Cloud...');
              try {
                await _supabase
                    .from('system_config')
                    .upsert({
                      'id': 'master_auth',
                      'email': emailController.text.trim(),
                      'mobile': mobileController.text.trim(),
                      'login_pin': newLoginPin,
                      'action_pin': newActionPin,
                      'last_updated': DateTime.now().toIso8601String(),
                    })
                    .timeout(const Duration(seconds: 15));

                debugPrint('[SUPABASE] Master Auth Update: Success');
                _showToast('✅ Supabase Authority Synced Successfully!');
              } catch (e) {
                _showToast(
                  '⚠️ Local Saved, but Supabase Sync Error: $e',
                  isError: true,
                );
                debugPrint('[SUPABASE] Master Update Error: $e');
              }

              await _loadAdminInfo();
              if (mounted) {
                Navigator.pop(context);
                _showToast('✅ Profile Updated! Logout to use new PIN.');
              }
            },
            child: const Text('SAVE & UPDATE'),
          ),
        ],
      ),
    );
  }

  Widget _buildInputField(
    TextEditingController controller,
    String label,
    IconData icon, {
    bool digitOnly = false,
    int? limit,
  }) {
    return TextField(
      controller: controller,
      keyboardType: digitOnly ? TextInputType.number : TextInputType.text,
      inputFormatters: [
        if (digitOnly) FilteringTextInputFormatter.digitsOnly,
        if (limit != null) LengthLimitingTextInputFormatter(limit),
      ],
      decoration: InputDecoration(
        labelText: label.toUpperCase(),
        labelStyle: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          letterSpacing: 0.5,
        ),
        prefixIcon: Icon(icon, size: 20, color: Colors.indigo),
        filled: true,
        fillColor: Colors.grey.shade50,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide(color: Colors.grey.shade200),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide(color: Colors.grey.shade100),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isMaster = _userRole == 'MASTER';

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.black,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Admin Control Center',
          style: TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w900,
            fontSize: 18,
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildAdminProfileCard(isMaster),
            const SizedBox(height: 32),

            const Text(
              'SYSTEM ACCESS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: Colors.grey,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 16),

            _buildControlTile(
              icon: Icons.cloud_sync_rounded,
              title: 'Global Cloud Sync',
              subtitle: 'Manually force mirror local data with Supabase',
              color: Colors.blueAccent,
              onTap: () async {
                _showToast('Starting Universal Cloud Sync...');
                try {
                  await CloudSyncService.startGlobalSync();
                  _showToast('✅ Cloud Data Refreshed Successfully!');
                } catch (e) {
                  _showError('Sync Failed: $e');
                }
              },
            ),

            _buildControlTile(
              icon: Icons.security_rounded,
              title: 'Admin Access Control',
              subtitle: 'Manage administrative team roles & permissions',
              color: Colors.indigo,
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ManageMembersPage()),
              ),
            ),

            _buildControlTile(
              icon: Icons.switch_account_rounded,
              title: 'Role Assignment',
              subtitle: 'Update user roles (Master/Admin/Staff)',
              color: Colors.teal,
              onTap: () => _showRoleAssignmentDialog(),
            ),

            const SizedBox(height: 32),
            const Text(
              'SECURITY SETTINGS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                color: Colors.grey,
                letterSpacing: 1.5,
              ),
            ),
            const SizedBox(height: 16),

            _buildControlTile(
              icon: Icons.history_rounded,
              title: 'Login History',
              subtitle: 'View recent security logs and login attempts',
              color: Colors.blueGrey,
              onTap: () => _showCloudHistoryDialog(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAdminProfileCard(bool isMaster) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isMaster
              ? [Colors.indigo.shade800, Colors.indigo.shade600]
              : [Colors.blueGrey.shade800, Colors.blueGrey.shade600],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: (isMaster ? Colors.indigo : Colors.blueGrey).withOpacity(
              0.3,
            ),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                padding: const EdgeInsets.all(12),
                child: const Icon(
                  Icons.admin_panel_settings_rounded,
                  color: Colors.white,
                  size: 32,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _userRole,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.0,
                          ),
                        ),
                        if (isMaster)
                          GestureDetector(
                            onTap: _verifyAndUnlock,
                            child: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Icon(
                                Icons.lock_rounded,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                          ),
                      ],
                    ),
                    Text(
                      isMaster
                          ? 'High Privilege System Administrator'
                          : 'Standard Administrative User',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.7),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const Divider(color: Colors.white24, height: 32),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildMiniInfo('EMAIL', _adminEmail),
              _buildMiniInfo('MOBILE', _adminMobile),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniInfo(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withOpacity(0.5),
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
          ),
        ),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildControlTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade100),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        leading: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: color.withOpacity(0.1),
            borderRadius: BorderRadius.circular(15),
          ),
          child: Icon(icon, color: color),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 12, color: Colors.blueGrey.shade400),
        ),
        trailing: const Icon(
          Icons.arrow_forward_ios_rounded,
          size: 14,
          color: Colors.grey,
        ),
        onTap: onTap,
      ),
    );
  }

  void _showRoleAssignmentDialog() {
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Role Assignment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('MASTER'),
              onTap: () => Navigator.pop(c),
            ),
            ListTile(title: const Text('ADMIN'), onTap: () => Navigator.pop(c)),
          ],
        ),
      ),
    );
  }

  void _showCloudHistoryDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Cloud Activity Logs'),
        content: StreamBuilder<List<Map<String, dynamic>>>(
          stream: _supabase
              .from('system_logs')
              .stream(primaryKey: ['id'])
              .order('timestamp', ascending: false)
              .limit(10),
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final logs = snapshot.data!;
            if (logs.isEmpty) {
              return const Text('No recent cloud activities logged.');
            }
            return SizedBox(
              width: double.infinity,
              height: 300,
              child: ListView.builder(
                itemCount: logs.length,
                itemBuilder: (context, i) {
                  final data = logs[i];
                  return ListTile(
                    dense: true,
                    title: Text(
                      data['action'] ?? 'Unknown Action',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    subtitle: Text(data['timestamp']?.toString() ?? 'No time'),
                  );
                },
              ),
            );
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CLOSE'),
          ),
        ],
      ),
    );
  }

  void _showError(String msg) => _showToast(msg, isError: true);

  void _showToast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.redAccent : null,
      ),
    );
  }
}
