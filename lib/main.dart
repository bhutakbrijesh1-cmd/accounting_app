import 'dart:async';
import 'package:digital_accounts/utils/type_utils.dart';
import 'dart:ui';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:digital_accounts/marquee_widget.dart';
import 'package:digital_accounts/party_details_page.dart';
import 'package:digital_accounts/reports_page.dart';
import 'package:digital_accounts/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'package:digital_accounts/master_aging_report_screen.dart';
import 'package:intl/intl.dart';
import 'dart:io' show Platform;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'add_transaction_page.dart';
import 'bin_page.dart';
import 'database_helper.dart';
import 'excel_import_page.dart';
import 'pending_transactions_page.dart';
import 'day_book_page.dart';
import 'party_portal_page.dart';
import 'admin_control_page.dart';
import 'pending_requests_page.dart';
import 'utils/adaptive_layout.dart';
import 'number_formatting.dart';
import 'global_refresh_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'services/permission_service.dart';
import 'services/notification_service.dart';
import 'services/cloud_sync_service.dart';
import 'login_page.dart';
import 'services/call_provider.dart';
import 'sync_report_page.dart';

enum SortOption { az, za, newest, oldest }

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PermissionService.init();

  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }

  await Supabase.initialize(
    url: 'https://lxydkkwyuzcukmtpsgmp.supabase.co',
    anonKey: 'sb_publishable_m0a5I8m9aXi4-BbuGDPmjw_MBdu2VDN',
  );

  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: SystemUiOverlay.values,
  );

  // App start hote hi purana bin data saaf karein (deep clean)
  await runSystemMaintenance();

  // 🚨 QA STRESS TEST: Disabled for production usage to prevent UI locks.
  // Future.delayed(const Duration(seconds: 40), () {
  //    StressTestManager.runFullQA();
  // });

  runApp(
    ChangeNotifierProvider(create: (_) => CallProvider(), child: const MyApp()),
  );
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      title: 'Hisab Kitab',
      theme: ThemeData(
        fontFamily: 'Inter',
        primaryColor: const Color(0xFF1A237E),
        scaffoldBackgroundColor: const Color(0xFFF8F9FE),
        brightness: Brightness.light,
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0A192F),
          foregroundColor: Colors.white,
          elevation: 0,
          centerTitle: true,
        ),
      ),
      themeMode: ThemeMode.light,
      home: const LoginPage(),
      builder: (context, child) {
        return Stack(
          children: [
            Positioned.fill(child: child ?? const SizedBox.shrink()),
            const DraggableSyncWrapper(
              child: Material(
                type: MaterialType.transparency,
                child: GlobalSyncIndicator(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class DraggableSyncWrapper extends StatefulWidget {
  final Widget child;
  const DraggableSyncWrapper({super.key, required this.child});

  @override
  State<DraggableSyncWrapper> createState() => _DraggableSyncWrapperState();
}

class _DraggableSyncWrapperState extends State<DraggableSyncWrapper> {
  Offset position = const Offset(0, 40);
  bool _isInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_isInit) {
      final size = MediaQuery.of(context).size;
      // Start slightly pushed left so it normally sits at the top right, but not off screen
      position = Offset(size.width - 120, 40);
      _isInit = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: position.dx,
      top: position.dy,
      child: GestureDetector(
        onPanUpdate: (details) {
          setState(() {
            position += details.delta;
          });
        },
        child: widget.child,
      ),
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  final dbHelper = DatabaseHelper.instance;
  late Stream<List<Map<String, dynamic>>> _partiesStream;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  SortOption _currentSort = SortOption.az;
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};
  final Map<int, Timer> _deleteTimers = {};
  final Set<int> _pendingDeletions = {};
  List<Map<String, dynamic>> _currentParties = [];
  final FocusNode _searchFocusNode = FocusNode();
  late AnimationController _headerAnimController;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _sizeAnimation;
  late Animation<double> _scaleAnimation;

  // Anti-Gravity Search State
  double _pullDistance = 0.0;
  final double _searchThreshold = 80.0; // Distance to fully reveal
  bool _isSearchSticky = false;
  late AnimationController _spacerController;
  late Animation<double> _spacerAnimation;

  // Summary/Header Animation
  late AnimationController _summaryController;
  late Animation<double> _summarySizeAnimation;
  late Animation<double> _summaryFadeAnimation;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _partiesStream = dbHelper.getPartiesWithBalanceStream();
    CloudSyncService.startGlobalSync();

    // Update FCM Token for the logged in user
    _updateFcmToken();

    // Secondary Real-time: Listen via Supabase for immediate role changes
    _listenForRealtimeRoleChanges();

    // Listen for global refresh events
    GlobalRefreshNotifier.instance.addListener(_onGlobalRefresh);

    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text;
      });
    });

    // Spacer Animation (for list push down)
    _spacerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _spacerAnimation = CurvedAnimation(
      parent: _spacerController,
      curve: Curves.easeOutQuint,
    ); // Smoother Fluid Reveal

    // Summary Animation (starts visible)
    _summaryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: 1.0,
    );
    _summaryFadeAnimation = CurvedAnimation(
      parent: _summaryController,
      curve: Curves.easeOut,
    );
    _summarySizeAnimation = CurvedAnimation(
      parent: _summaryController,
      curve: Curves.easeInOut,
    );

    // Animation Setup
    _headerAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
      value: 1.0, // Start fully visible
    );

    const curve = Curves.easeOutQuart;

    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _headerAnimController, curve: curve));

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -0.2),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _headerAnimController, curve: curve));

    _sizeAnimation = CurvedAnimation(
      parent: _headerAnimController,
      curve: curve,
    );

    _scaleAnimation = Tween<double>(
      begin: 0.95,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _headerAnimController, curve: curve));

    _searchFocusNode.addListener(() {
      if (_searchFocusNode.hasFocus || _searchQuery.isNotEmpty) {
        _headerAnimController.reverse();
      } else {
        _headerAnimController.forward();
      }
      setState(() {});
    });

    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      debugPrint('🟢 App Resumed: Triggering sync check...');
      CloudSyncService.uploadUnsynced();
    }
  }

  Future<void> _updateFcmToken() async {
    final prefs = await SharedPreferences.getInstance();
    final String? loggedInUser = prefs.getString('logged_in_user');

    // We prioritize the logged_in_user name as the key for FCM targeting
    String? userId =
        loggedInUser ??
        (prefs.getBool('is_admin_logged_in') == true ? 'admin' : null);

    if (userId == null) {
      final partyId = prefs.getInt('current_party_id');
      if (partyId != null) userId = 'party_$partyId';
    }

    if (userId != null) {
      try {
        await NotificationService.updateToken(
          userId,
        ).timeout(const Duration(seconds: 30));
      } catch (e) {
        debugPrint('[FCM] Initial token update timed out. Retrying once...');
        try {
          // One single retry after a short delay
          await Future.delayed(const Duration(seconds: 5));
          await NotificationService.updateToken(
            userId,
          ).timeout(const Duration(seconds: 30));
        } catch (e2) {
          debugPrint('[FCM] Token update failed on retry: $e2');
        }
      }
    }
  }

  StreamSubscription? _roleSubscription;

  void _listenForRealtimeRoleChanges() async {
    final prefs = await SharedPreferences.getInstance();
    final String? name = prefs.getString('logged_in_user');
    if (name == null || name == 'MASTER') return;

    debugPrint('👂 [Realtime] Initializing role listener for: $name');
    debugPrint(
      '👂 [Realtime] Listening for role change for $name',
    ); // Added log
    try {
      _roleSubscription = Supabase.instance.client
          .from('admin_members')
          .stream(primaryKey: ['id'])
          .listen((data) async {
            if (data.isEmpty) return;

            // Filter record matching our name (case-insensitive and trimmed)
            final String cleanName = name.trim().toLowerCase();
            final myRecord = data.firstWhere(
              (m) => m['name'].toString().trim().toLowerCase() == cleanName,
              orElse: () => {},
            );
            if (myRecord.isEmpty) return;

            final String newRole = myRecord['role']
                .toString()
                .trim()
                .toUpperCase();
            final String? currentRole = prefs
                .getString('user_role')
                ?.toUpperCase();

            if (newRole != currentRole) {
              debugPrint(
                '🔄 [Realtime] Role Changed for $cleanName: $currentRole -> $newRole',
              );
              await prefs.setString('user_role', newRole);
              await PermissionService.refresh();
              GlobalRefreshNotifier.instance.notifyRoleChange(newRole);
            }
          });
    } catch (e) {
      debugPrint('❌ [Realtime] Role listener error: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _roleSubscription?.cancel();
    GlobalRefreshNotifier.instance.removeListener(_onGlobalRefresh);
    for (var timer in _deleteTimers.values) {
      timer.cancel();
    }
    _searchController.dispose();
    _searchFocusNode.dispose();
    _headerAnimController.dispose();
    _spacerController.dispose();
    _summaryController.dispose();
    super.dispose();
  }

  void _onGlobalRefresh() {
    // Check for real-time role changes
    if (GlobalRefreshNotifier.instance.newRoleMessage != null) {
      final role = GlobalRefreshNotifier.instance.newRoleMessage!;
      GlobalRefreshNotifier.instance.clearRoleMessage();
      _showRoleChangeDialog(role);
    }

    if (mounted) {
      _refreshParties();
    }
  }

  void _showRoleChangeDialog(String newRole) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Row(
          children: [
            Icon(Icons.security_rounded, color: Colors.blueAccent),
            SizedBox(width: 10),
            Text(
              'Permissions Updated',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ],
        ),
        content: Text(
          'Your access role has been changed to ${newRole.toUpperCase()} by the administrator. Your permissions have been updated automatically.',
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              setState(() {}); // Force rebuild of UI (drawer, buttons, etc)
            },
            child: const Text(
              'OK',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                color: Colors.blueAccent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _refreshParties() {
    // Redundant now that _partiesStream is persistent
    // Leave for backward compatibility if needed, but remove the stream reset
  }

  Future<void> _showEditPartyDialog(Map<String, dynamic> party) async {
    if (!PermissionService.canEditTransaction) return;
    final nameController = TextEditingController(text: party['name']);
    final mobileController = TextEditingController(
      text: party['mobile']?.toString() ?? '',
    );
    final emailController = TextEditingController(
      text: party['email']?.toString() ?? '',
    );
    final passwordController = TextEditingController(
      text: party['password']?.toString() ?? '',
    );
    final formKey = GlobalKey<FormState>();

    final bool? saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            'Edit Party Info',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              color: Color(0xFF0A192F),
            ),
          ),
          content: SingleChildScrollView(
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: nameController,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Party Name',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.person_outline),
                    ),
                    textCapitalization: TextCapitalization.characters,
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Required'
                        : null,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: mobileController,
                    decoration: const InputDecoration(
                      labelText: 'Mobile Number',
                      hintText: '10 digit number',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.phone_android),
                    ),
                    keyboardType: TextInputType.phone,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(10),
                    ],
                    validator: (value) {
                      if (value != null &&
                          value.trim().isNotEmpty &&
                          value.trim().length != 10) {
                        return 'Must be exactly 10 digits';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: emailController,
                    decoration: const InputDecoration(
                      labelText: 'Email Address',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.email_outlined),
                    ),
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: passwordController,
                    decoration: const InputDecoration(
                      labelText: 'Party PIN',
                      hintText: '4 digit PIN',
                      border: OutlineInputBorder(),
                      prefixIcon: Icon(Icons.lock_outline),
                      helperText: 'Party will use this PIN to log in',
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(4),
                    ],
                    validator: (value) {
                      if (value != null &&
                          value.trim().isNotEmpty &&
                          value.trim().length != 4) {
                        return 'PIN must be exactly 4 digits';
                      }
                      return null;
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                'Cancel',
                style: TextStyle(color: Colors.grey.shade600),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(context, true);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1A237E),
                foregroundColor: Colors.white,
              ),
              child: const Text('Save Changes'),
            ),
          ],
        );
      },
    );

    if (saved == true) {
      final newName = nameController.text.trim();
      final newMobile = mobileController.text.trim();
      final newEmail = emailController.text.trim();
      final newPassword = passwordController.text.trim();

      if (newName.isNotEmpty) {
        await dbHelper.updatePartyInfo(
          party['id'] as int,
          name: newName,
          mobile: newMobile,
          email: newEmail,
          password: newPassword,
        );
      }

      _refreshParties();
    }
  }

  void _enterSelectionMode(int firstId) {
    if (!PermissionService.canDeleteData) return;
    setState(() {
      _isSelectionMode = true;
      _selectedIds.clear();
      _selectedIds.add(firstId);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelection(int id) {
    if (!PermissionService.canDeleteData) return;
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
        if (_selectedIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _deleteParty(int id, {bool showSnackBar = true}) {
    if (!PermissionService.canDeleteData) return;
    setState(() {
      _pendingDeletions.add(id);
    });

    if (showSnackBar) {
      _showUndoSnackBar({id});
    }

    _deleteTimers[id] = Timer(const Duration(seconds: 1), () async {
      try {
        await dbHelper.deleteParty(id);
        if (mounted) {
          setState(() {
            _pendingDeletions.remove(id);
            _deleteTimers.remove(id);
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _pendingDeletions.remove(id);
            _deleteTimers.remove(id);
          });
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e.toString().replaceAll('Exception: ', '')),
              backgroundColor: Colors.redAccent,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    });
  }

  void _deleteMultipleParties(Set<int> ids) {
    if (!PermissionService.canDeleteData || ids.isEmpty) return;
    setState(() {
      _pendingDeletions.addAll(ids);
    });
    for (final id in ids) {
      _deleteParty(id, showSnackBar: false);
    }
    _showUndoSnackBar(ids);
  }

  void _showUndoSnackBar(Set<int> ids) {
    if (ids.isEmpty) return;
    final label = ids.length == 1
        ? 'Party Deleted'
        : '${ids.length} Parties Deleted';

    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        backgroundColor: Colors.transparent,
        elevation: 0,
        content: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0A192F), Color(0xFF1A337E)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.7),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(color: Colors.white.withOpacity(0.1)),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.delete_sweep_rounded,
                color: Colors.redAccent,
                size: 24,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const Text(
                      'You have 1 second to restore.',
                      style: TextStyle(color: Colors.white70, fontSize: 11),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () {
                  for (final id in ids) {
                    if (_deleteTimers.containsKey(id)) {
                      _deleteTimers[id]?.cancel();
                      _deleteTimers.remove(id);
                      setState(() {
                        _pendingDeletions.remove(id);
                      });
                    }
                  }
                  ScaffoldMessenger.of(context).hideCurrentSnackBar();
                },
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white.withOpacity(0.15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text(
                  'UNDO',
                  style: TextStyle(
                    color: Colors.amber,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleSelectAll() {
    if (!PermissionService.canDeleteData) return;
    setState(() {
      final allIds = _currentParties.map((p) => p['id'] as int).toSet();
      if (_selectedIds.containsAll(allIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(allIds);
        _isSelectionMode = true;
      }
    });
  }

  PreferredSizeWidget _buildSelectionAppBar() {
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close_rounded, color: Colors.white),
        onPressed: _exitSelectionMode,
      ),
      title: Text(
        'SELECTED: ${_selectedIds.length}',
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 1.0,
          fontSize: 18,
        ),
      ),
      elevation: 0,
      flexibleSpace: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF0A192F), Color(0xFF1A337E)],
          ),
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: TextButton.icon(
            onPressed: _toggleSelectAll,
            icon: Icon(
              _selectedIds.containsAll(
                    _currentParties.map((p) => p['id'] as int),
                  )
                  ? Icons.deselect_rounded
                  : Icons.select_all_rounded,
              color: Colors.white,
              size: 20,
            ),
            label: Text(
              _selectedIds.containsAll(
                    _currentParties.map((p) => p['id'] as int),
                  )
                  ? 'DESELECT'
                  : 'SELECT ALL',
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 12,
              ),
            ),
            style: TextButton.styleFrom(
              backgroundColor: Colors.white.withOpacity(0.1),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (PermissionService.canDeleteData)
          IconButton(
            icon: const Icon(
              Icons.delete_sweep_rounded,
              color: Colors.redAccent,
            ),
            onPressed: () =>
                _showDeleteConfirmationDialog(_selectedIds.toList()),
            tooltip: 'Delete Selected',
          ),
        const SizedBox(width: 8),
      ],
    );
  }

  Future<void> _showDeleteConfirmationDialog(List<int> ids) async {
    if (!PermissionService.canDeleteData) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        int countdown = 1;
        bool canDelete = false;
        Timer? timer;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            timer ??= Timer.periodic(const Duration(seconds: 1), (t) {
              if (countdown > 0) {
                if (context.mounted) {
                  setDialogState(() {
                    countdown--;
                  });
                }
              } else {
                if (context.mounted) {
                  setDialogState(() {
                    canDelete = true;
                  });
                }
                t.cancel();
              }
            });

            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              title: const Text(
                'DELETE CONFIRMATION',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                  fontSize: 16,
                ),
              ),
              content: Text(
                'Are you sure you want to delete ${ids.length} party sheets? This action cannot be undone.',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    'CANCEL',
                    style: TextStyle(
                      color: Colors.grey.shade600,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                ElevatedButton(
                  onPressed: canDelete
                      ? () async {
                          // Pre-check: Check if any party has transactions
                          final List<String> blockers = [];
                          for (int id in ids) {
                            if (await dbHelper.hasTransactions(id)) {
                              final allP = await dbHelper
                                  .getPartiesWithBalance();
                              final p = allP.firstWhere(
                                (element) => element['id'] == id,
                                orElse: () => {},
                              );
                              if (p.isNotEmpty) blockers.add(p['name']);
                            }
                          }

                          if (blockers.isNotEmpty) {
                            if (!context.mounted) return;
                            Navigator.pop(context);
                            showDialog(
                              context: context,
                              builder: (context) => AlertDialog(
                                title: const Text(
                                  'CANNOT DELETE',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: Colors.red,
                                  ),
                                ),
                                content: Text(
                                  'The following parties have linked transactions:\n\n${blockers.join(", ")}\n\nPlease delete all transactions first.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(context),
                                    child: const Text('OK'),
                                  ),
                                ],
                              ),
                            );
                            return;
                          }

                          if (!context.mounted) return;
                          Navigator.pop(context);
                          _deleteMultipleParties(ids.toSet());
                          _exitSelectionMode();
                          _refreshParties();
                        }
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.red.shade100,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 0,
                  ),
                  child: Text(
                    canDelete ? 'CONFIRM DELETE' : 'DELETE ($countdown)',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showPartyOptions(Map<String, dynamic> party) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(32),
              topRight: Radius.circular(32),
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 24),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Row(
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(0xFF1A237E), Color(0xFF0A192F)],
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: Center(
                          child: Text(
                            party['name'][0],
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 22,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              party['name'].toString().toUpperCase(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 18,
                                letterSpacing: 0.5,
                                color: Color(0xFF0A192F),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              'PARTY OPTIONS',
                              style: TextStyle(
                                color: Colors.grey.shade500,
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                const Divider(height: 1),
                const SizedBox(height: 8),
                if (PermissionService.canEditTransaction)
                  _buildBottomSheetTile(
                    icon: Icons.edit_note_rounded,
                    title: 'EDIT PARTY NAME',
                    subtitle: 'Update account name',
                    color: const Color(0xFF1A237E),
                    onTap: () {
                      Navigator.pop(context);
                      _showEditPartyDialog(party);
                    },
                  ),
                if (PermissionService.canEditTransaction)
                  _buildBottomSheetTile(
                    icon: Icons.money_off_csred_rounded,
                    title: 'NILL BALANCE',
                    subtitle: 'Clear all outstanding amounts',
                    color: Colors.amber.shade800,
                    onTap: () async {
                      Navigator.pop(context);
                      await dbHelper.nillPartyBalance(party['id']);
                      _refreshParties();
                    },
                  ),
                if (PermissionService.canDeleteData)
                  _buildBottomSheetTile(
                    icon: Icons.delete_forever_rounded,
                    title: 'DELETE SHEET',
                    subtitle:
                        'Remove party and all transaction\n• Single press to delete\n• Long press to select multiple',
                    color: Colors.red.shade700,
                    isDangerous: true,
                    onTap: () {
                      Navigator.pop(context);
                      _showDeleteConfirmationDialog([party['id']]);
                    },
                    onLongPress: () {
                      if (PermissionService.canDeleteData) {
                        Navigator.pop(context); // Close the bottom sheet
                        if (!_isSelectionMode) {
                          _enterSelectionMode(party['id']);
                        }
                      }
                    },
                  ),
                const SizedBox(height: 32),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBottomSheetTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    bool isDangerous = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, color: color, size: 24),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 14,
                        letterSpacing: 0.5,
                        color: isDangerous ? color : const Color(0xFF0A192F),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: Colors.grey.shade500,
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_ios_rounded,
                color: Colors.grey.shade300,
                size: 14,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        // 1. Handle Search Dismissal
        if (_isSearchSticky ||
            _searchFocusNode.hasFocus ||
            _searchQuery.isNotEmpty) {
          setState(() {
            _isSearchSticky = false;
            _pullDistance = 0.0;
          });
          _spacerController.reverse();
          _summaryController.forward();
          _searchFocusNode.unfocus();
          _searchController.clear();
          return;
        }

        // 2. Show Exit Confirmation
        final shouldExit = await _showExitConfirmationDialog();
        if (shouldExit && context.mounted) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        drawer: _isSelectionMode
            ? null
            : Drawer(
                backgroundColor: Colors.white,
                shape: const RoundedRectangleBorder(
                  borderRadius: BorderRadius.horizontal(
                    right: Radius.circular(30),
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 32,
                        ),
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
                          border: Border(
                            bottom: BorderSide(color: Colors.grey.shade200),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              width: 64,
                              height: 64,
                              decoration: BoxDecoration(
                                color: Colors.blueAccent.withOpacity(0.1),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.account_balance_wallet_rounded,
                                color: Colors.blueAccent,
                                size: 32,
                              ),
                            ),
                            const SizedBox(height: 16),
                            const Text(
                              'Digital Accounts',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Business Management',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.blueGrey,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 10),
                            // ── Logged-in user + role badge ──
                            FutureBuilder<SharedPreferences>(
                              future: SharedPreferences.getInstance(),
                              builder: (context, snap) {
                                if (!snap.hasData) {
                                  return const SizedBox.shrink();
                                }
                                final prefs = snap.data!;
                                final bool isAdmin =
                                    prefs.getBool('is_admin_logged_in') ??
                                    false;
                                final String name = isAdmin
                                    ? (prefs.getString('logged_in_user_name') ??
                                          prefs.getString('logged_in_user') ??
                                          'Admin')
                                    : (prefs.getString('logged_in_user') ??
                                          'Unknown');
                                final String role = isAdmin
                                    ? (prefs.getString('user_role') ?? 'ADMIN')
                                          .toUpperCase()
                                    : 'PARTY USER';

                                // pick badge color by role
                                Color roleColor;
                                switch (role) {
                                  case 'MASTER':
                                    roleColor = Colors.deepPurple;
                                    break;
                                  case 'PARTNER':
                                    roleColor = Colors.indigo;
                                    break;
                                  case 'MANAGER':
                                    roleColor = Colors.teal;
                                    break;
                                  case 'RECORDER':
                                    roleColor = Colors.orange;
                                    break;
                                  case 'VIEWER':
                                    roleColor = Colors.grey;
                                    break;
                                  case 'PARTY USER':
                                    roleColor = Colors.redAccent;
                                    break;
                                  default:
                                    roleColor = Colors.blueAccent;
                                }

                                return Row(
                                  children: [
                                    Icon(
                                      isAdmin
                                          ? Icons.admin_panel_settings_outlined
                                          : Icons.person_outline,
                                      size: 14,
                                      color: Colors.blueGrey,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        name.toUpperCase(),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF334155),
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: roleColor.withOpacity(0.12),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: roleColor.withOpacity(0.4),
                                          width: 0.8,
                                        ),
                                      ),
                                      child: Text(
                                        role,
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w900,
                                          color: roleColor,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          children: [
                            _buildDrawerItem(
                              icon: Icons.pending_actions_rounded,
                              title: 'Pending Transactions',
                              color: Colors.amber,
                              isBold: true,
                              onTap: () async {
                                Navigator.pop(context);
                                final result = await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) =>
                                        const PendingTransactionsPage(),
                                  ),
                                );
                                if (result == true && mounted) {
                                  _refreshParties();
                                }
                              },
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Divider(
                                height: 1,
                                color: Color(0xFFF1F5F9),
                              ),
                            ),
                            _buildDrawerItem(
                              icon: Icons.menu_book_rounded,
                              title: 'Day Book & Reports',
                              color: const Color(0xFF1A237E),
                              onTap: () {
                                Navigator.pop(context);
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => const DayBookPage(),
                                  ),
                                );
                              },
                            ),
                            _buildDrawerItem(
                              icon: Icons.analytics_rounded,
                              title: 'Reports & Analytics',
                              color: Colors.blue,
                              onTap: () {
                                Navigator.pop(context);
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => const ReportsPage(),
                                  ),
                                );
                              },
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Divider(
                                height: 1,
                                color: Color(0xFFF1F5F9),
                              ),
                            ),
                            Theme(
                              data: Theme.of(
                                context,
                              ).copyWith(dividerColor: Colors.transparent),
                              child: ExpansionTile(
                                tilePadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 4,
                                ),
                                leading: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.blueGrey.withOpacity(0.1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: const Icon(
                                    Icons.login_rounded,
                                    color: Colors.blueGrey,
                                    size: 20,
                                  ),
                                ),
                                title: const Text(
                                  'Login Portal',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    color: Color(0xFF1E293B),
                                    fontSize: 13,
                                  ),
                                ),
                                childrenPadding: const EdgeInsets.only(
                                  left: 24,
                                  bottom: 8,
                                ),
                                children: [
                                  if (PermissionService.canAccessAdminControl)
                                    _buildDrawerItem(
                                      icon: Icons.admin_panel_settings_rounded,
                                      title: 'Admin Control',
                                      color: Colors.indigo,
                                      onTap: () {
                                        Navigator.pop(context);
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) =>
                                                const AdminControlPage(),
                                          ),
                                        );
                                      },
                                    ),
                                  _buildDrawerItem(
                                    icon: Icons.people_alt_rounded,
                                    title: 'Party Portal',
                                    color: Colors.teal,
                                    onTap: () {
                                      Navigator.pop(context);
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (context) =>
                                              const PartyPortalPage(),
                                        ),
                                      );
                                    },
                                  ),
                                  if (PermissionService.canEditTransaction)
                                    _buildDrawerItem(
                                      icon: Icons.pending_actions_rounded,
                                      title: 'Pending Request',
                                      color: Colors.orange,
                                      onTap: () {
                                        Navigator.pop(context);
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (context) =>
                                                const PendingRequestsPage(),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Divider(
                                height: 1,
                                color: Color(0xFFF1F5F9),
                              ),
                            ),
                            if (PermissionService.canAccessBin)
                              _buildDrawerItem(
                                icon: Icons.delete_sweep_rounded,
                                title: 'Recycle Bin',
                                color: Colors.deepOrange,
                                onTap: () {
                                  Navigator.pop(context);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => const BinPage(),
                                    ),
                                  );
                                },
                              ),
                            _buildDrawerItem(
                              icon: Icons.settings_rounded,
                              title: 'Settings',
                              color: Colors.grey.shade700,
                              onTap: () {
                                Navigator.pop(context);
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => const SettingsPage(),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(24),
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.redAccent,
                            side: const BorderSide(
                              color: Colors.redAccent,
                              width: 2,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            minimumSize: const Size(double.infinity, 50),
                          ),
                          icon: const Icon(Icons.logout_rounded, size: 20),
                          label: const Text(
                            'LOGOUT SECURELY',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1,
                              fontSize: 12,
                            ),
                          ),
                          onPressed: () async {
                            CloudSyncService.logMemberActivity(
                              'LOGOUT',
                              'User signed out manually from dashboard',
                            );
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.clear();
                            if (mounted) {
                              Navigator.pushAndRemoveUntil(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => const LoginPage(),
                                ),
                                (route) => false,
                              );
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        appBar: _isSelectionMode
            ? _buildSelectionAppBar()
            : AppBar(
                title: const Text(
                  'DASHBOARD',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2.0,
                    fontSize: 20,
                  ),
                ),
                actions: const [],
                elevation: 0,
                flexibleSpace: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF0A192F), Color(0xFF1A237E)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                ),
              ),
        body: SafeArea(
          left: false,
          right: false,
          child: Stack(
            children: [
              // Layer 1: Anti-Gravity Search Bar (Behind the list)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: _buildAntiGravitySearchBar(),
              ),

              // Layer 2: Main Content (Scrollable)
              NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is ScrollUpdateNotification) {
                    // 1. Sticky Trigger
                    if (!_isSearchSticky &&
                        notification.metrics.pixels < -_searchThreshold) {
                      setState(() {
                        _isSearchSticky = true;
                      });
                      _spacerController.forward();
                      _summaryController.reverse(); // Hide summary
                      _searchFocusNode.requestFocus(); // Auto-Focus
                    }

                    // 2. Dismiss Logic
                    // FIX: User requested NO auto-close on scroll.
                    // We keep the search bar active even if they scroll down.
                    // The user can close it via Back button.
                    /*
                if (_isSearchSticky && notification.metrics.pixels > 20 && _searchController.text.isEmpty) {
                   setState(() {
                     _isSearchSticky = false;
                     // Collapse search bar visuals
                     _pullDistance = 0.0;
                   });
                   _spacerController.reverse();
                   _summaryController.forward(); // Show summary
                   _searchFocusNode.unfocus();
                   _searchController.clear(); 
                }
                */

                    // 3. Visual Pull Update (Only if not sticky)
                    if (!_isSearchSticky) {
                      if (notification.metrics.pixels < 0) {
                        setState(() {
                          _pullDistance = notification.metrics.pixels.abs();
                        });
                      } else if (_pullDistance > 0) {
                        setState(() {
                          _pullDistance = 0.0;
                        });
                      }
                    }
                  }
                  return false;
                },
                child: StreamBuilder<List<Map<String, dynamic>>>(
                  stream: _partiesStream,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    final allParties = (snapshot.data ?? [])
                        .where(
                          (party) => !_pendingDeletions.contains(party['id']),
                        )
                        .toList();

                    allParties.sort((a, b) {
                      switch (_currentSort) {
                        case SortOption.az:
                          return a['name'].compareTo(b['name']);
                        case SortOption.za:
                          return b['name'].compareTo(a['name']);
                        case SortOption.newest:
                          final dateA = a['last_transaction_date'] ?? '';
                          final dateB = b['last_transaction_date'] ?? '';
                          return dateB.compareTo(dateA);
                        case SortOption.oldest:
                          final dateA = a['last_transaction_date'] ?? '';
                          final dateB = b['last_transaction_date'] ?? '';
                          return dateA.compareTo(dateB);
                      }
                    });

                    final totalBalance = allParties.fold(
                      0.0,
                      (sum, p) => sum + (p['balance'] ?? 0.0),
                    );
                    final filteredParties = _searchQuery.isEmpty
                        ? allParties
                        : allParties.where((party) {
                            final partyName = party['name'].toString();
                            return partyName.contains(
                              _searchQuery.toUpperCase(),
                            );
                          }).toList();

                    return ListView(
                      physics: const BouncingScrollPhysics(
                        parent: AlwaysScrollableScrollPhysics(),
                      ),
                      padding: AdaptiveLayout.getAdaptivePadding(
                        context,
                        portraitH: 16,
                        landscapeH: 4,
                        portraitV: 16,
                        landscapeV: 8,
                        bottomBreath: AdaptiveLayout.kBottomPadding,
                      ),
                      children: [
                        // Spacer for Sticky Search Bar
                        SizeTransition(
                          sizeFactor: _spacerAnimation,
                          axisAlignment: -1.0,
                          child: const SizedBox(
                            height: 100,
                          ), // Matches search bar height
                        ),

                        SizeTransition(
                          sizeFactor: _sizeAnimation,
                          axisAlignment: -1.0,
                          child: FadeTransition(
                            opacity: _fadeAnimation,
                            child: ScaleTransition(
                              scale: _scaleAnimation,
                              child: SlideTransition(
                                position: _slideAnimation,
                                child: SizeTransition(
                                  sizeFactor: _summarySizeAnimation,
                                  axisAlignment: -1.0,
                                  child: FadeTransition(
                                    opacity: _summaryFadeAnimation,
                                    child: Column(
                                      children: [
                                        _buildSummaryCard(
                                          totalBalance,
                                          allParties,
                                        ),
                                        const SizedBox(height: 24),
                                        Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            const Text(
                                              'All Parties',
                                              style: TextStyle(
                                                fontSize: 18,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            PopupMenuButton<SortOption>(
                                              icon: const Icon(
                                                Icons.sort,
                                                color: Colors.black54,
                                              ),
                                              onSelected: (SortOption result) {
                                                setState(() {
                                                  _currentSort = result;
                                                  _refreshParties();
                                                });
                                              },
                                              itemBuilder:
                                                  (BuildContext context) =>
                                                      <
                                                        PopupMenuEntry<
                                                          SortOption
                                                        >
                                                      >[
                                                        const PopupMenuItem<
                                                          SortOption
                                                        >(
                                                          value: SortOption.az,
                                                          child: Text('A-Z'),
                                                        ),
                                                        const PopupMenuItem<
                                                          SortOption
                                                        >(
                                                          value: SortOption.za,
                                                          child: Text('Z-A'),
                                                        ),
                                                        const PopupMenuItem<
                                                          SortOption
                                                        >(
                                                          value:
                                                              SortOption.newest,
                                                          child: Text(
                                                            'Newest First',
                                                          ),
                                                        ),
                                                        const PopupMenuItem<
                                                          SortOption
                                                        >(
                                                          value:
                                                              SortOption.oldest,
                                                          child: Text(
                                                            'Oldest First',
                                                          ),
                                                        ),
                                                      ],
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 16),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),

                        // Quick Actions
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: _buildQuickActionButton(
                                  context,
                                  'DAY BOOK',
                                  Icons.menu_book_rounded,
                                  const Color(0xFF1A237E),
                                  () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => const DayBookPage(),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _buildQuickActionButton(
                                  context,
                                  'REPORTS',
                                  Icons.analytics_rounded,
                                  Colors.teal,
                                  () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => const ReportsPage(),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: _buildQuickActionButton(
                                  context,
                                  'PENDING',
                                  Icons.pending_actions_rounded,
                                  Colors.amber.shade800,
                                  () async {
                                    final result = await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) =>
                                            const PendingTransactionsPage(),
                                      ),
                                    );
                                    if (result == true && mounted) {
                                      _refreshParties();
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),

                        _buildPartiesList(filteredParties),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        floatingActionButton: _isSelectionMode
            ? null
            : PermissionService.isReadOnly
            ? null
            : SpeedDial(
                icon: Icons.add,
                activeIcon: Icons.close,
                backgroundColor: Theme.of(context).primaryColor,
                foregroundColor: Colors.white,
                buttonSize: const Size(56.0, 56.0),
                childrenButtonSize: const Size(56.0, 56.0),
                curve: Curves.bounceIn,
                overlayColor: Colors.black,
                overlayOpacity: 0.5,
                children: [
                  SpeedDialChild(
                    child: const Icon(Icons.add_circle_outline),
                    label: 'Add New Transaction',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const AddTransactionPage(),
                        ),
                      );
                    },
                  ),
                  SpeedDialChild(
                    child: const Icon(Icons.file_upload_outlined),
                    label: 'Import From Excel',
                    backgroundColor: Colors.white,
                    foregroundColor: Colors.black,
                    onTap: () async {
                      _showImportChoicePopup();
                    },
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildDrawerItem({
    required IconData icon,
    required String title,
    required Color color,
    required VoidCallback onTap,
    bool isBold = false,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: isBold ? FontWeight.w900 : FontWeight.bold,
          color: isBold ? color : const Color(0xFF1E293B),
          fontSize: 13,
        ),
      ),
      onTap: onTap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    );
  }

  Widget _buildSummaryCard(
    double totalBalance,
    List<Map<String, dynamic>> parties,
  ) {
    final double toCollect = parties
        .where((p) => (p['balance'] ?? 0.0) > 0)
        .fold(0.0, (sum, p) => sum + p['balance']);
    final double toPay = parties
        .where((p) => (p['balance'] ?? 0.0) < 0)
        .fold(0.0, (sum, p) => sum + p['balance'])
        .abs();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          colors: [Color(0xFF0A192F), Color(0xFF1A237E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF1A237E).withValues(alpha: 0.3),
            blurRadius: 15,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            Positioned(
              right: -50,
              top: -50,
              child: CircleAvatar(
                radius: 80,
                backgroundColor: Colors.white.withValues(alpha: 0.05),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Text(
                    'TOTAL NET BALANCE',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6),
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 2.0,
                    ),
                  ),
                  const SizedBox(height: 12),
                  MarqueeWidget(
                    animationDuration: const Duration(milliseconds: 6000),
                    pauseDuration: const Duration(milliseconds: 2000),
                    child: Center(
                      child: Text(
                        '₹ ${formatAmountDisplay(totalBalance)}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 38,
                          fontWeight: FontWeight.w900,
                          shadows: [
                            Shadow(
                              color: Colors.black26,
                              blurRadius: 10,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.1),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        GestureDetector(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    const MasterAgingReportScreen(
                                      filter: 'debtors',
                                    ),
                              ),
                            );
                            if (mounted) _refreshParties();
                          },
                          child: _buildBalanceDetail(
                            'TO COLLECT',
                            '₹ ${formatAmountDisplay(toCollect)}',
                            Icons.arrow_upward_rounded,
                            Colors.greenAccent,
                          ),
                        ),
                        Container(width: 1, height: 30, color: Colors.white10),
                        GestureDetector(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) =>
                                    const MasterAgingReportScreen(
                                      filter: 'creditors',
                                    ),
                              ),
                            );
                            if (mounted) _refreshParties();
                          },
                          child: _buildBalanceDetail(
                            'TO PAY',
                            '₹ ${formatAmountDisplay(toPay)}',
                            Icons.arrow_downward_rounded,
                            Colors.redAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBalanceDetail(
    String title,
    String amount,
    IconData icon,
    Color color,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(height: 4),
        Text(
          title,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.5),
            fontSize: 10,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 4),
        SizedBox(
          width: 100,
          child: Center(
            child: MarqueeWidget(
              animationDuration: const Duration(milliseconds: 6000),
              pauseDuration: const Duration(milliseconds: 2000),
              child: Text(
                amount,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w900,
                  fontSize: 16,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildQuickActionButton(
    BuildContext context,
    String label,
    IconData icon,
    Color color,
    VoidCallback onTap,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 28),
                const SizedBox(height: 8),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w900,
                    fontSize: 10, // Small text
                    letterSpacing: 0.5,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPartiesList(List<Map<String, dynamic>> parties) {
    final filtered = parties
        .where((p) => !_pendingDeletions.contains(p['id']))
        .toList();
    _currentParties = filtered;

    if (filtered.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40.0),
          child: Text(
            'No matching parties found.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 16, color: Colors.grey),
          ),
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final party = filtered[index];
        final id = party['id'] as int;
        final isSelected = _selectedIds.contains(id);
        final amount = TypeUtils.tD(party['balance']);
        final isNegative = amount < 0;

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFFE0F2FE) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected
                  ? const Color(0xFF1A237E).withValues(alpha: 0.5)
                  : Colors.transparent,
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: isSelected
                    ? const Color(0xFF1A237E).withValues(alpha: 0.05)
                    : Colors.black.withValues(alpha: 0.02),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () {
                if (_isSelectionMode) {
                  _toggleSelection(id);
                } else {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) =>
                          PartyDetailsPage(partyName: party['name']),
                    ),
                  );
                }
              },
              onLongPress: () {
                if (_isSelectionMode) {
                  _toggleSelection(id);
                } else if (PermissionService.canEditTransaction ||
                    PermissionService.canDeleteData) {
                  _showPartyOptions(party);
                }
              },
              child: Padding(
                padding: AdaptiveLayout.getAdaptivePadding(
                  context,
                  portraitH: 16,
                  landscapeH: 12,
                  portraitV: 16,
                  landscapeV: 12,
                ),
                child: Row(
                  children: [
                    if (_isSelectionMode)
                      Padding(
                        padding: const EdgeInsets.only(right: 12.0),
                        child: Icon(
                          isSelected
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          color: isSelected
                              ? const Color(0xFF1A237E)
                              : Colors.grey,
                          size: 24,
                        ),
                      ),
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            isSelected
                                ? const Color(0xFF1A237E)
                                : const Color(
                                    0xFF1A237E,
                                  ).withValues(alpha: 0.1),
                            isSelected
                                ? const Color(0xFF0A192F)
                                : const Color(
                                    0xFF0A192F,
                                  ).withValues(alpha: 0.05),
                          ],
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child:
                            isSelected &&
                                !_isSelectionMode // Small check icon if selected but not in mode? (Not possible)
                            ? const Icon(
                                Icons.check_rounded,
                                color: Colors.white,
                                size: 28,
                              )
                            : Text(
                                (party['name'] as String)[0].toUpperCase(),
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : const Color(0xFF1A237E),
                                  fontWeight: FontWeight.w900,
                                  fontSize: 20,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  party['name'].toString().toUpperCase(),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 15,
                                    letterSpacing: 0.5,
                                    color: Color(0xFF0A192F),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ValueListenableBuilder<Map<int, String>>(
                                valueListenable:
                                    CloudSyncService.partySyncLabels,
                                builder: (context, labels, _) {
                                  final statusLabel = labels[id] ?? '';
                                  final status = party['sync_status']
                                      ?.toString();

                                  // Logic to determine sync state
                                  final bool isSynced =
                                      status == 'SYNCED' || status == '1';
                                  final bool isSyncingNow =
                                      statusLabel.isNotEmpty;
                                  final bool isSyncing =
                                      !isSynced || isSyncingNow;

                                  return Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (isSyncingNow)
                                        Text(
                                          statusLabel,
                                          style: const TextStyle(
                                            color: Colors.blueAccent,
                                            fontSize: 9,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          left: 6.0,
                                        ),
                                        child: isSyncing
                                            ? TweenAnimationBuilder<double>(
                                                tween: Tween(
                                                  begin: 0.3,
                                                  end: 0.8,
                                                ),
                                                duration: const Duration(
                                                  seconds: 1,
                                                ),
                                                builder:
                                                    (context, value, child) =>
                                                        Opacity(
                                                          opacity: value,
                                                          child: child,
                                                        ),
                                                child: const Icon(
                                                  Icons.cloud_upload_outlined,
                                                  size: 18,
                                                  color: Colors.blue,
                                                ),
                                              )
                                            : const Icon(
                                                Icons.cloud_done_outlined,
                                                size: 18,
                                                color: Colors.green,
                                              ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: double.infinity,
                            child: MarqueeWidget(
                              animationDuration: const Duration(
                                milliseconds: 6000,
                              ),
                              pauseDuration: const Duration(milliseconds: 2000),
                              child: Text(
                                'BALANCE: ₹${formatAmountDisplay(amount.abs())}',
                                style: TextStyle(
                                  color: Colors.grey.shade600,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'LAST ACTIVITY: ${party['last_transaction_date'] != null ? DateFormat('dd MMM yyyy').format(DateTime.parse(party['last_transaction_date'])) : 'NO RECORD'}',
                            style: TextStyle(
                              color: Colors.grey.shade400,
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (!_isSelectionMode)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isNegative
                                  ? Colors.red.withValues(alpha: 0.1)
                                  : Colors.green.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              isNegative ? 'TO PAY' : 'COLLECT',
                              style: TextStyle(
                                color: isNegative
                                    ? Colors.red.shade700
                                    : Colors.green.shade700,
                                fontWeight: FontWeight.w900,
                                fontSize: 10,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Icon(
                            isNegative
                                ? Icons.arrow_downward_rounded
                                : Icons.arrow_upward_rounded,
                            color: isNegative ? Colors.red : Colors.green,
                            size: 20,
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildAntiGravitySearchBar() {
    // Physics Logic
    final double rawProgress = (_pullDistance / _searchThreshold).clamp(
      0.0,
      1.0,
    );
    final double progress = _isSearchSticky ? 1.0 : rawProgress;

    // "Pop" Effect: Scale from 0.9 to 1.0, Opacity 0 to 1
    final double scale = 0.9 + (0.1 * progress);
    final double opacity = progress.clamp(0.0, 1.0);

    // Tiny vertical drift for feel, but small enough to not break input connection
    final double translateY = -10 * (1.0 - progress);

    return Transform.translate(
      offset: Offset(0, translateY),
      child: Transform.scale(
        scale: scale,
        child: Opacity(
          opacity: opacity,
          child: Container(
            height: 100,
            padding: const EdgeInsets.fromLTRB(16, 40, 16, 8),
            alignment: Alignment.bottomCenter,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30),
              child: BackdropFilter(
                filter: ImageFilter.blur(
                  sigmaX: 10,
                  sigmaY: 10,
                ), // Reduced blur for performance
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(
                      alpha: 0.9,
                    ), // Slightly more opaque
                    borderRadius: BorderRadius.circular(30),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF1A237E).withValues(alpha: 0.15),
                        blurRadius: 15,
                        offset: const Offset(0, 5),
                      ),
                    ],
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    style: const TextStyle(
                      color: Color(0xFF0A192F),
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Search parties...',
                      hintStyle: TextStyle(
                        color: Colors.grey.shade500,
                        fontWeight: FontWeight.w500,
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        color: Color(0xFF1A237E),
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                    ),
                    onChanged: (val) {
                      setState(() {});
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<bool> _showExitConfirmationDialog() async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: const Text(
              'EXIT APP',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 1.0,
                fontSize: 16,
                color: Color(0xFF0A192F),
              ),
            ),
            content: const Text(
              'Are you sure you want to close the app?',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: Colors.black87,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(
                  'CANCEL',
                  style: TextStyle(
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A237E),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
                child: const Text(
                  'EXIT',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
            ],
          ),
        ) ??
        false;
  }

  Future<void> _showImportChoicePopup() async {
    if (PermissionService.isReadOnly) return;
    final drafts = await dbHelper.getExcelDrafts();
    final hasDraft = drafts.isNotEmpty;

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
        child: AlertDialog(
          backgroundColor: Colors.white.withOpacity(0.9),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
          title: const Text(
            'EXCEL IMPORT',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              letterSpacing: 1.5,
              fontSize: 18,
              color: Color(0xFF0A192F),
            ),
            textAlign: TextAlign.center,
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _buildChoiceButton(
                      icon: Icons.history_rounded,
                      label: 'RESUME',
                      subtitle: hasDraft ? '${drafts.length} Drafts' : 'None',
                      color: hasDraft
                          ? const Color(0xFF1E3A8A)
                          : Colors.grey.shade400,
                      isEnabled: hasDraft,
                      onTap: () {
                        Navigator.pop(context);
                        _showDraftSelectionDialog(drafts);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _buildChoiceButton(
                      icon: Icons.note_add_outlined,
                      label: 'NEW FILE',
                      subtitle: 'Fresh start',
                      color: const Color(0xFF0A192F),
                      isEnabled: true,
                      onTap: () async {
                        Navigator.pop(context);
                        // We no longer automatically clear drafts; new file adds to the list
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => const ExcelImportPage(
                              initialAction: ImportAction.newFile,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                'CANCEL',
                style: TextStyle(
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDraftSelectionDialog(List<Map<String, dynamic>> initialDrafts) {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'RESUME DRAFT',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                if (initialDrafts.isNotEmpty)
                  _buildStatusChip(
                    '${initialDrafts.length} Saved',
                    const Color(0xFF1E3A8A),
                    true,
                  ),
              ],
            ),
            content: SizedBox(
              width: double.maxFinite,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (initialDrafts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Column(
                        children: [
                          Icon(
                            Icons.folder_open_outlined,
                            size: 48,
                            color: Colors.grey,
                          ),
                          SizedBox(height: 16),
                          Text(
                            'No drafts found',
                            style: TextStyle(
                              color: Colors.grey,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    const Text(
                      'Select a saved progress to continue:',
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                    const SizedBox(height: 16),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          children: initialDrafts.map((d) {
                            final int id = d['id'];
                            final String party =
                                d['party_name'] ?? 'Unknown Party';
                            final String date = d['import_date'] ?? 'No Date';
                            final int? rowCount = d['row_count'];

                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: const Color(
                                  0xFF1E3A8A,
                                ).withOpacity(0.05),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: const Color(
                                    0xFF1E3A8A,
                                  ).withOpacity(0.1),
                                ),
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.only(
                                  left: 16,
                                  right: 8,
                                ),
                                leading: const CircleAvatar(
                                  backgroundColor: Color(0xFF1E3A8A),
                                  radius: 18,
                                  child: Icon(
                                    Icons.description_outlined,
                                    color: Colors.white,
                                    size: 20,
                                  ),
                                ),
                                title: Text(
                                  party.toUpperCase(),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 13,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  'Imported $date • ${rowCount ?? 0} Rows',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.grey.shade600,
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.delete_outline,
                                    color: Colors.redAccent,
                                    size: 20,
                                  ),
                                  onPressed: () async {
                                    final bool?
                                    confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text(
                                          'DELETE DRAFT?',
                                          style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 16,
                                          ),
                                        ),
                                        content: const Text(
                                          'This will permanently remove your progress. Are you sure?',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(context, false),
                                            child: const Text('CANCEL'),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(context, true),
                                            child: const Text(
                                              'DELETE',
                                              style: TextStyle(
                                                color: Colors.red,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );

                                    if (confirm == true) {
                                      await dbHelper.deleteExcelDraft(id);
                                      final updated = await dbHelper
                                          .getExcelDrafts();
                                      setDialogState(() {
                                        initialDrafts.clear();
                                        initialDrafts.addAll(updated);
                                      });
                                    }
                                  },
                                ),
                                onTap: () {
                                  Navigator.pop(context);
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (context) => ExcelImportPage(
                                        initialAction: ImportAction.resume,
                                        draftId: id,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(
                  'BACK',
                  style: TextStyle(
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildChoiceButton({
    required IconData icon,
    required String label,
    required String subtitle,
    required Color color,
    required bool isEnabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: isEnabled ? onTap : null,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        decoration: BoxDecoration(
          color: isEnabled
              ? color.withOpacity(0.05)
              : Colors.grey.withOpacity(0.05),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isEnabled
                ? color.withOpacity(0.2)
                : Colors.grey.withOpacity(0.2),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isEnabled ? color : Colors.grey.shade300,
                shape: BoxShape.circle,
                boxShadow: isEnabled
                    ? [
                        BoxShadow(
                          color: color.withOpacity(0.3),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 12),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 11,
                color: isEnabled ? color : Colors.grey.shade500,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 9,
                color: isEnabled ? Colors.grey.shade600 : Colors.grey.shade400,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip(String label, Color color, [bool compact = false]) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: compact ? 10 : 12,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

// ─── Main Shell (Persistent Bottom Nav like Kotak) ─────────────────────────
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _currentIndex = 0;

  // One GlobalKey per tab — each tab gets its own Navigator
  final List<GlobalKey<NavigatorState>> _navKeys = [
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
    GlobalKey<NavigatorState>(),
  ];

  final List<Widget> _pages = const [
    DashboardPage(),
    _FeaturesHubPage(),
    _AdminTabPage(),
    SyncReportPage(),
  ];

  Future<bool> _onWillPop() async {
    final nav = _navKeys[_currentIndex].currentState;
    if (nav != null && nav.canPop()) {
      nav.pop();
      return false;
    }
    if (_currentIndex != 0) {
      setState(() => _currentIndex = 0);
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    const activeColor = Color(0xFF1A237E);
    const inactiveColor = Color(0xFF78909C);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final nav = _navKeys[_currentIndex].currentState;
        if (nav != null && nav.canPop()) {
          nav.pop();
          return;
        }
        if (_currentIndex != 0) {
          setState(() => _currentIndex = 0);
          return;
        }
        // Let DashboardPage handle exit
      },
      child: Scaffold(
        body: IndexedStack(
          index: _currentIndex,
          children: _pages.asMap().entries.map((entry) {
            return Navigator(
              key: _navKeys[entry.key],
              onGenerateRoute: (settings) => MaterialPageRoute(
                builder: (_) => entry.value,
                settings: settings,
              ),
            );
          }).toList(),
        ),
        bottomNavigationBar: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Colors.grey.shade200)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.08),
                blurRadius: 10,
                offset: const Offset(0, -3),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 64,
              child: Row(
                children: [
                  _navItem(
                    0,
                    Icons.home_rounded,
                    Icons.home_outlined,
                    'Dashboard',
                    activeColor,
                    inactiveColor,
                  ),
                  _navItem(
                    1,
                    Icons.apps,
                    Icons.apps_outlined,
                    'Features',
                    activeColor,
                    inactiveColor,
                  ),
                  if (PermissionService.canAccessAdminControl)
                    _navItem(
                      2,
                      Icons.admin_panel_settings,
                      Icons.admin_panel_settings_outlined,
                      'Admin',
                      activeColor,
                      inactiveColor,
                    ),
                  _navItem(
                    3,
                    Icons.sync,
                    Icons.sync_outlined,
                    'Sync',
                    Colors.teal,
                    inactiveColor,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navItem(
    int index,
    IconData activeIcon,
    IconData icon,
    String label,
    Color activeColor,
    Color inactiveColor,
  ) {
    final isActive = _currentIndex == index;
    return Expanded(
      child: InkWell(
        onTap: () {
          if (_currentIndex == index) {
            // Double-tap: pop to root within this tab
            _navKeys[index].currentState?.popUntil((route) => route.isFirst);
          } else {
            setState(() => _currentIndex = index);
          }
        },
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: isActive
                    ? activeColor.withOpacity(0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                isActive ? activeIcon : icon,
                size: 22,
                color: isActive ? activeColor : inactiveColor,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 10,
                fontWeight: isActive ? FontWeight.bold : FontWeight.normal,
                color: isActive ? activeColor : inactiveColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Wrapper for Admin tab (handles permission check)
class _AdminTabPage extends StatelessWidget {
  const _AdminTabPage();

  @override
  Widget build(BuildContext context) {
    if (!PermissionService.canAccessAdminControl) {
      return const Scaffold(body: Center(child: Text('Access Denied')));
    }
    return const AdminControlPage();
  }
}

class GlobalSyncIndicator extends StatefulWidget {
  const GlobalSyncIndicator({super.key});
  @override
  State<GlobalSyncIndicator> createState() => _GlobalSyncIndicatorState();
}

class _GlobalSyncIndicatorState extends State<GlobalSyncIndicator>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 1),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.9, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: CloudSyncService.isUploading,
      builder: (context, uploading, _) {
        return ValueListenableBuilder<bool>(
          valueListenable: CloudSyncService.isDownloading,
          builder: (context, downloading, _) {
            final isAnySync = uploading || downloading;

            return ValueListenableBuilder<Set<int>>(
              valueListenable: CloudSyncService.activeSyncParties,
              builder: (context, activeParties, _) {
                if (!isAnySync && activeParties.isEmpty) {
                  return Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.4),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.cloud_done_outlined,
                      color: Colors.greenAccent,
                      size: 14,
                    ),
                  );
                }

                return ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                    child: ScaleTransition(
                      scale: _pulseAnimation,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.6),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color:
                                (uploading
                                        ? Colors.greenAccent
                                        : Colors.blueAccent)
                                    .withValues(alpha: 0.3),
                            width: 0.5,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            // IN Symbol (Download)
                            Icon(
                              Icons.arrow_circle_down_rounded,
                              color: downloading
                                  ? Colors.blueAccent
                                  : Colors.grey.withValues(alpha: 0.3),
                              size: 16,
                            ),
                            const SizedBox(width: 4),
                            // OUT Symbol (Upload)
                            Icon(
                              Icons.arrow_circle_up_rounded,
                              color: uploading
                                  ? Colors.greenAccent
                                  : Colors.grey.withValues(alpha: 0.3),
                              size: 16,
                            ),

                            if (activeParties.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Container(
                                constraints: const BoxConstraints(maxWidth: 80),
                                child: Text(
                                  activeParties.length == 1
                                      ? 'SYNCING...'
                                      : '${activeParties.length} ITEMS',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.5,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ] else if (isAnySync) ...[
                              const SizedBox(width: 6),
                              const Text(
                                'SYNCING',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 8,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

// ─── Features Hub Page ───────────────────────────────────────────
class _FeaturesHubPage extends StatelessWidget {
  const _FeaturesHubPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'FEATURES',
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2),
        ),
        flexibleSpace: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF0A192F), Color(0xFF1A237E)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
        ),
      ),
      backgroundColor: const Color(0xFFF8F9FE),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildSectionLabel('📊 Reports & Books'),
          const SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.4,
            children: [
              _buildFeatureCard(
                context,
                icon: Icons.menu_book_rounded,
                label: 'Day Book',
                subtitle: 'Daily transactions log',
                gradient: const [Color(0xFF1A237E), Color(0xFF283593)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const DayBookPage()),
                ),
              ),
              _buildFeatureCard(
                context,
                icon: Icons.analytics_rounded,
                label: 'Reports',
                subtitle: 'Analytics & summaries',
                gradient: const [Color(0xFF0D47A1), Color(0xFF1565C0)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ReportsPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildSectionLabel('⚙️ Operations'),
          const SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.4,
            children: [
              if (PermissionService.canEditTransaction)
                _buildFeatureCard(
                  context,
                  icon: Icons.pending_actions_rounded,
                  label: 'Pending TX',
                  subtitle: 'Uncleared transactions',
                  gradient: const [Color(0xFFE65100), Color(0xFFEF6C00)],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PendingTransactionsPage(),
                    ),
                  ),
                ),
              if (PermissionService.canAccessBin)
                _buildFeatureCard(
                  context,
                  icon: Icons.delete_sweep_rounded,
                  label: 'Recycle Bin',
                  subtitle: 'Deleted items (30 days)',
                  gradient: const [Color(0xFFB71C1C), Color(0xFFD32F2F)],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const BinPage()),
                  ),
                ),
              if (PermissionService.canManageParties)
                _buildFeatureCard(
                  context,
                  icon: Icons.file_upload_outlined,
                  label: 'Excel Import',
                  subtitle: 'Bulk upload from Excel',
                  gradient: const [Color(0xFF1B5E20), Color(0xFF2E7D32)],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ExcelImportPage()),
                  ),
                ),
              _buildFeatureCard(
                context,
                icon: Icons.settings_rounded,
                label: 'Settings',
                subtitle: 'App preferences',
                gradient: [Colors.grey.shade700, Colors.grey.shade800],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SettingsPage()),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildSectionLabel('👥 Admin & Portals'),
          const SizedBox(height: 10),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.4,
            children: [
              if (PermissionService.canAccessAdminControl)
                _buildFeatureCard(
                  context,
                  icon: Icons.admin_panel_settings_rounded,
                  label: 'Admin Control',
                  subtitle: 'Manage members & roles',
                  gradient: const [Color(0xFF4A148C), Color(0xFF6A1B9A)],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AdminControlPage()),
                  ),
                ),
              _buildFeatureCard(
                context,
                icon: Icons.people_alt_rounded,
                label: 'Party Portal',
                subtitle: 'Party login & access',
                gradient: const [Color(0xFF00695C), Color(0xFF00897B)],
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PartyPortalPage()),
                ),
              ),
              if (PermissionService.canEditTransaction)
                _buildFeatureCard(
                  context,
                  icon: Icons.pending_actions_rounded,
                  label: 'Pending Requests',
                  subtitle: 'Approval queue',
                  gradient: const [Color(0xFFBF360C), Color(0xFFE64A19)],
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const PendingRequestsPage(),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 80),
        ],
      ),
    );
  }

  Widget _buildSectionLabel(String title) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.bold,
        color: Color(0xFF1A237E),
        letterSpacing: 0.5,
      ),
    );
  }

  Widget _buildFeatureCard(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String subtitle,
    required List<Color> gradient,
    required VoidCallback onTap,
  }) {
    return Material(
      borderRadius: BorderRadius.circular(16),
      elevation: 2,
      shadowColor: gradient.first.withOpacity(0.3),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: gradient,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.75),
                      fontSize: 10,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
