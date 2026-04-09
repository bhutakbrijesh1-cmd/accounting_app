import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_helper.dart';
import 'main.dart'; // Import DashboardPage for Admin
import 'party_dashboard_page.dart';
// Import PartyDetailsPage for Party Login
import 'services/cloud_sync_service.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'services/call_provider.dart';
import 'services/notification_service.dart';
import 'services/permission_service.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage>
    with SingleTickerProviderStateMixin {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _isLoading = false;

  late AnimationController _animController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeIn,
    );
    _slideAnimation =
        Tween<Offset>(begin: const Offset(0, 0.2), end: Offset.zero).animate(
          CurvedAnimation(parent: _animController, curve: Curves.easeOutBack),
        );

    _animController.forward();
    _checkLoginStatus();
  }

  Future<void> _checkLoginStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final isAdmin = prefs.getBool('is_admin_logged_in') ?? false;
    final isParty = prefs.getBool('is_party_logged_in') ?? false;

    if (isAdmin && mounted) {
      // Initialize Call Provider for Incoming Calls
      final callProvider = Provider.of<CallProvider>(context, listen: false);
      callProvider.init(context, 'ADMIN', userName: 'ADMIN');
      NotificationService.updateToken('admin');
      CloudSyncService.startGlobalSync();

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const DashboardPage()),
      );
    } else if (isParty && mounted) {
      final name = prefs.getString('logged_in_party_name') ?? '';
      final id = prefs.getInt('logged_in_party_id');
      final serverId = prefs.getString('logged_in_party_server_id');

      if (name.isNotEmpty) {
        // Initialize Call Provider for Incoming Calls
        if (id != null) {
          final callProvider = Provider.of<CallProvider>(
            context,
            listen: false,
          );
          final userId = serverId ?? 'party_$id';
          callProvider.init(context, userId, userName: name);
          NotificationService.updateToken(userId);
          if (serverId != null) {
            CloudSyncService.startSyncingParty(id, serverId);
          }
        }

        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) =>
                PartyDashboardPage(partyName: name, partyId: id!),
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _animController.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    final username = _usernameController.text.trim();
    final password = _passwordController.text.trim();

    if (username.isEmpty || password.isEmpty) {
      _showError('Ganda kaam mat karo, Username aur Password dalo!');
      return;
    }

    setState(() => _isLoading = true);

    try {
      final db = await DatabaseHelper.instance.database;

      // 1. Check for Admin Login (Strictly Master Credentials only)
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();

      // Sync from Supabase Cloud Authority (Replaced Firestore for Quota)
      try {
        final supabase = Supabase.instance.client;
        final masterDoc = await supabase
            .from('system_config')
            .select()
            .eq('id', 'master_auth')
            .maybeSingle()
            .timeout(const Duration(seconds: 10));

        if (masterDoc != null) {
          final data = masterDoc;
          await prefs.setString('master_email', data['email'] ?? '');
          await prefs.setString('master_mobile', data['mobile'] ?? '');
          await prefs.setString('master_login_pin', data['login_pin'] ?? '');
          await prefs.setString('master_action_pin', data['action_pin'] ?? '');
        }
      } catch (e) {
        debugPrint(
          '[AUTH] Supabase Master Sync failed, using local/fallback: $e',
        );
      }

      final String masterEmail =
          prefs.getString('master_email') ?? 'brijesh.n.b08@gmail.com';
      final String masterMobile =
          prefs.getString('master_mobile') ?? '8657137787';
      final String masterPin =
          prefs.getString('master_login_pin') ??
          prefs.getString('master_pin') ??
          '1234';

      debugPrint('[AUTH] Checking Master Access for: $username');
      debugPrint('[AUTH] Expected Master: $masterEmail / $masterMobile');
      debugPrint('[AUTH] Expected PIN: $masterPin');

      final String cleanUser = username.trim().toLowerCase();
      final bool isMaster =
          (cleanUser == masterEmail.toLowerCase() || cleanUser == masterMobile);

      if (isMaster && password == masterPin) {
        await prefs.setBool('is_admin_logged_in', true);
        await prefs.setString('logged_in_user', 'MASTER');
        await prefs.setString('user_role', 'MASTER');
        await prefs.setString('admin_email', masterEmail);
        await prefs.setString('admin_mobile', masterMobile);
        await PermissionService.refresh();

        if (mounted) {
          final callProvider = Provider.of<CallProvider>(
            context,
            listen: false,
          );
          callProvider.init(context, 'admin', userName: 'ADMIN');

          // Run background tasks without blocking the UI
          Future.microtask(() async {
            try {
              await NotificationService.updateToken(
                'admin',
              ).timeout(const Duration(seconds: 30));
              CloudSyncService.startGlobalSync();
            } catch (e) {
              debugPrint('[AUTH] Background Sync/FCM Error: $e');
            }
          });

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const DashboardPage()),
          );
        }
        return;
      }

      // 2. Try Admin Member (Staff Level Access)
      Map<String, dynamic>? memberData;
      final lowerUser = cleanUser.toLowerCase();
      try {
        final supabase = Supabase.instance.client;
        memberData = await supabase
            .from('admin_members')
            .select()
            .or('email.ilike.$lowerUser,mobile.eq.$cleanUser')
            .eq('local_pin', password)
            .eq('is_active', true)
            .maybeSingle()
            .timeout(const Duration(seconds: 5));
      } catch (e) {
        debugPrint(
          '[AUTH] Supabase Member Check failed/timeout: $e. Try Local Offline.',
        );
        // OFFLINE SECURE APP LOCK AUTORESOLVE
        final List<Map<String, dynamic>> localStaff = await db.query(
          'admin_members',
          where:
              '(email = ? OR mobile = ?) AND local_pin = ? AND is_active = 1',
          whereArgs: [lowerUser, cleanUser, password],
        );
        if (localStaff.isNotEmpty) {
          memberData = localStaff.first;
          debugPrint(
            '[AUTH] Offline Staff Login Successful for ${memberData['name']}!',
          );
        }
      }

      if (memberData != null) {
        final String role = memberData['role'].toString().toUpperCase().trim();
        await prefs.setBool(
          'is_admin_logged_in',
          true,
        ); // Staff also see the admin dashboards
        await prefs.setString('logged_in_user', memberData['name']);
        await prefs.setString('user_role', role);
        await PermissionService.refresh();

        // Attempt to log the activity
        try {
          final supabase = Supabase.instance.client;
          await supabase.from('member_logs').insert({
            'member_id': memberData['id'],
            'member_name': memberData['name'],
            'action': 'LOGIN',
            'details': 'Logged in successfully via mobile app',
          });
        } catch (e) {
          debugPrint('Log failed (offline or table missing?): $e');
        }

        if (mounted) {
          final callProvider = Provider.of<CallProvider>(
            context,
            listen: false,
          );
          callProvider.init(
            context,
            'admin_staff',
            userName: memberData['name'],
          );

          // Register FCM Token for staff to receive real-time role updates
          Future.microtask(
            () => NotificationService.updateToken(
              memberData?['name'] ?? '',
            ).timeout(const Duration(seconds: 30)),
          );

          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const DashboardPage()),
          );
        }
        return;
      }

      // 3. Try Cloud Auth first for Party / Customer Login
      final authResult =
          await CloudSyncService.authenticatePartyFromCloud(
            cleanUser,
            password,
          ).timeout(
            const Duration(seconds: 10),
            onTimeout: () => {'auth_status': 'timeout'},
          );

      final String status = authResult?['auth_status'] ?? 'error';

      if (status == 'success') {
        await _performPartyLogin(
          authResult!['id'] as int,
          authResult['name'] as String,
          authResult['server_id'] as String?,
          email: authResult['email'] as String?,
          mobile: authResult['mobile'] as String?,
        );
      } else if (status == 'invalid') {
        _showError(
          'Invalid Credentials. Account might be renamed or deleted by Admin.',
        );
      } else if (status == 'timeout') {
        // ONLY timeout allows offline login
        final List<Map<String, dynamic>> parties = await db.query(
          'parties',
          where: '(email = ? OR mobile = ?) AND password = ?',
          whereArgs: [username.toLowerCase(), username, password],
        );

        if (parties.isNotEmpty) {
          final party = parties.first;
          await _performPartyLogin(
            party['id'] as int,
            party['name'] as String,
            party['server_id'] as String?,
            email: party['email'] as String?,
            mobile: party['mobile'] as String?,
          );
        } else {
          _showError('Invalid Credentials. Check Name & Password.');
        }
      } else {
        _showError('Connection Error ($status). Please try again.');
      }
    } catch (e) {
      _showError('Database error: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _performPartyLogin(
    int id,
    String name,
    String? serverId, {
    String? email,
    String? mobile,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_party_logged_in', true);
    await prefs.setInt('logged_in_party_id', id);
    await prefs.setString('logged_in_party_name', name);
    if (email != null) await prefs.setString('logged_in_party_email', email);
    if (mobile != null) await prefs.setString('logged_in_party_mobile', mobile);
    if (serverId != null) {
      await prefs.setString('logged_in_party_server_id', serverId);
    }

    if (mounted) {
      // Initialize Call Provider for Incoming Calls
      final callProvider = Provider.of<CallProvider>(context, listen: false);
      callProvider.init(context, serverId ?? 'party_$id', userName: name);

      // Start Sync for this party
      if (serverId != null) {
        await NotificationService.updateToken(serverId);
        CloudSyncService.startSyncingParty(id, serverId);
      }

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) =>
              PartyDashboardPage(partyName: name, partyId: id),
        ),
      );
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.redAccent,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Stack(
        children: [
          Positioned(
            top: -100,
            right: -100,
            child: Container(
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.blueAccent.withOpacity(0.1),
              ),
            ),
          ),

          Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: FadeTransition(
                opacity: _fadeAnimation,
                child: SlideTransition(
                  position: _slideAnimation,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 90,
                        height: 90,
                        decoration: BoxDecoration(
                          color: Colors.blueAccent.withOpacity(0.2),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: Colors.blueAccent,
                            width: 2,
                          ),
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_rounded,
                          size: 48,
                          color: Colors.blueAccent,
                        ),
                      ),
                      const SizedBox(height: 32),
                      const Text(
                        'HISAB KITAB',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Secure Accounting Portal',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.6),
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 48),

                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.05),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withOpacity(0.1),
                          ),
                        ),
                        child: Column(
                          children: [
                            const SizedBox(height: 12),
                            _buildTextField(
                              controller: _usernameController,
                              label: 'Mobile Number / Email ID',
                              icon: Icons.person_outline_rounded,
                            ),
                            const SizedBox(height: 20),
                            _buildTextField(
                              controller: _passwordController,
                              label: 'PIN',
                              icon: Icons.lock_outline_rounded,
                              isPassword: true,
                              keyboardType: TextInputType.number,
                              maxLength: 4,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                            ),
                            const SizedBox(height: 32),
                            SizedBox(
                              width: double.infinity,
                              height: 56,
                              child: ElevatedButton(
                                onPressed: _isLoading ? null : _handleLogin,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.blueAccent.shade700,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  elevation: 0,
                                ),
                                child: _isLoading
                                    ? const SizedBox(
                                        height: 24,
                                        width: 24,
                                        child: CircularProgressIndicator(
                                          color: Colors.white,
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text(
                                        'SECURE LOGIN',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 1.0,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 20),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                onPressed: _showRegistrationDialog,
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(
                                    color: Colors.white.withOpacity(0.1),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 16,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                ),
                                child: Text(
                                  'REQUEST ACCESS / REGISTRATION',
                                  style: TextStyle(
                                    color: Colors.blueAccent.shade100,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool isPassword = false,
    TextInputType? keyboardType,
    int? maxLength,
    List<TextInputFormatter>? inputFormatters,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label.toUpperCase(),
          style: TextStyle(
            color: Colors.white.withOpacity(0.5),
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          obscureText: isPassword && _obscurePassword,
          keyboardType: keyboardType,
          maxLength: maxLength,
          inputFormatters: inputFormatters,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
          textCapitalization: TextCapitalization.none,
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: Colors.black.withOpacity(0.2),
            prefixIcon: Icon(icon, color: Colors.blueAccent.shade200, size: 20),
            suffixIcon: isPassword
                ? IconButton(
                    icon: Icon(
                      _obscurePassword
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      color: Colors.white38,
                      size: 20,
                    ),
                    onPressed: () =>
                        setState(() => _obscurePassword = !_obscurePassword),
                  )
                : null,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.white.withOpacity(0.1)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Colors.blueAccent, width: 2),
            ),
            hintText: 'Enter $label',
            hintStyle: TextStyle(
              color: Colors.white.withOpacity(0.2),
              fontSize: 13,
            ),
            contentPadding: const EdgeInsets.symmetric(vertical: 16),
          ),
        ),
      ],
    );
  }

  void _showRegistrationDialog() {
    final companyNameController = TextEditingController();
    final shippingMarkController = TextEditingController();
    final mobileController = TextEditingController();
    final emailController = TextEditingController();
    final pinController = TextEditingController();
    final confirmPinController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text(
          'Portal Access Request',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Provide business & contact details to register.',
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 20),
              _buildDialogField(
                companyNameController,
                'Company Name',
                Icons.business_rounded,
              ),
              const SizedBox(height: 12),
              _buildDialogField(
                shippingMarkController,
                'Shipping Mark (Optional)',
                Icons.local_shipping_rounded,
              ),
              const SizedBox(height: 12),
              _buildDialogField(
                mobileController,
                'Mobile Number',
                Icons.phone_android_rounded,
                digitOnly: true,
                limit: 10,
              ),
              const SizedBox(height: 12),
              _buildDialogField(
                emailController,
                'Email Address',
                Icons.alternate_email_rounded,
              ),
              const SizedBox(height: 12),
              _buildDialogField(
                pinController,
                'Registration PIN',
                Icons.lock_outline_rounded,
                digitOnly: true,
                limit: 4,
              ),
              const SizedBox(height: 12),
              _buildDialogField(
                confirmPinController,
                'Re-confirm PIN',
                Icons.security_rounded,
                digitOnly: true,
                limit: 4,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'CANCEL',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
            onPressed: () async {
              final String companyName = companyNameController.text.trim();
              final String shippingMark = shippingMarkController.text.trim();
              final String mobile = mobileController.text.trim();
              final String email = emailController.text.trim();
              final String pin = pinController.text.trim();
              final String confirmPin = confirmPinController.text.trim();

              if (companyName.isEmpty ||
                  mobile.length != 10 ||
                  pin.length != 4) {
                _showError('Please fill all required details correctly.');
                return;
              }

              if (pin != confirmPin) {
                _showError('PIN and Confirmation PIN do not match!');
                return;
              }

              try {
                final supabase = Supabase.instance.client;
                await supabase
                    .from('registration_requests')
                    .insert({
                      'name': companyName
                          .toLowerCase(), // Normalized to lowercase
                      'company_name': companyName.toLowerCase(),
                      'shipping_mark': shippingMark.toLowerCase(),
                      'mobile': mobile,
                      'email': email.toLowerCase(),
                      'pin': pin,
                      'status': 'pending',
                      'timestamp': DateTime.now().toIso8601String(),
                    })
                    .timeout(const Duration(seconds: 15));

                if (mounted) {
                  Navigator.pop(context);
                  _showSuccess('Request sent! Wait for Admin approval.');
                }
              } catch (e) {
                _showError('Failed to send request: $e');
              }
            },
            child: const Text('SUBMIT REQUEST'),
          ),
        ],
      ),
    );
  }

  void _showSuccess(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: Colors.green.shade700,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Widget _buildDialogField(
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
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(
          color: Colors.white.withOpacity(0.5),
          fontSize: 12,
        ),
        prefixIcon: Icon(icon, color: Colors.blueAccent, size: 20),
        filled: true,
        fillColor: Colors.black26,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(15),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}
