import 'dart:async';
import 'dart:ui';
import 'package:digital_accounts/marquee_widget.dart';
import 'package:digital_accounts/party_details_page.dart';
import 'package:digital_accounts/reports_page.dart';
import 'package:digital_accounts/settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'package:intl/intl.dart';
import 'add_transaction_page.dart';
import 'bin_page.dart';
import 'database_helper.dart';
import 'excel_import_page.dart';
import 'filtered_parties_page.dart';
import 'pending_transactions_page.dart';
import 'day_book_page.dart';
import 'utils/adaptive_layout.dart';
import 'number_formatting.dart';
import 'global_refresh_notifier.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SortOption { az, za, newest, oldest }

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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
      home: const DashboardPage(),
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> with TickerProviderStateMixin {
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
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    _refreshParties();
    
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
    _spacerAnimation = CurvedAnimation(parent: _spacerController, curve: Curves.easeOutQuint); // Smoother Fluid Reveal
    
    // Summary Animation (starts visible)
    _summaryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      value: 1.0, 
    );
    _summaryFadeAnimation = CurvedAnimation(parent: _summaryController, curve: Curves.easeOut);
    _summarySizeAnimation = CurvedAnimation(parent: _summaryController, curve: Curves.easeInOut);

    // Animation Setup
    _headerAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
      value: 1.0, // Start fully visible
    );

    const curve = Curves.easeOutQuart;

    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _headerAnimController, curve: curve),
    );
    
    _slideAnimation = Tween<Offset>(begin: const Offset(0, -0.2), end: Offset.zero).animate(
      CurvedAnimation(parent: _headerAnimController, curve: curve),
    );

    _sizeAnimation = CurvedAnimation(parent: _headerAnimController, curve: curve);

    _scaleAnimation = Tween<double>(begin: 0.95, end: 1.0).animate(
      CurvedAnimation(parent: _headerAnimController, curve: curve),
    );

    _searchFocusNode.addListener(() {
      if (_searchFocusNode.hasFocus || _searchQuery.isNotEmpty) {
        _headerAnimController.reverse();
      } else {
        _headerAnimController.forward();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    GlobalRefreshNotifier.instance.removeListener(_onGlobalRefresh);
    for (var timer in _deleteTimers.values) {
      timer.cancel();
    }
    _searchController.dispose();
    _searchFocusNode.dispose();
    _searchFocusNode.dispose();
    _headerAnimController.dispose();
    _spacerController.dispose();
    _summaryController.dispose();
    super.dispose();
  }
  
  void _onGlobalRefresh() {
    if (mounted) {
      _refreshParties();
    }
  }

  void _refreshParties() {
    setState(() {
      _partiesStream = dbHelper.getPartiesWithBalanceStream();
    });
  }

  Future<void> _showEditPartyDialog(Map<String, dynamic> party) async {
    final editController = TextEditingController(text: party['name']);
    final newName = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Edit Party Name'),
          content: TextField(
            controller: editController,
            autofocus: true,
            decoration: const InputDecoration(hintText: 'Enter new name'),
            textCapitalization: TextCapitalization.characters,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                if (editController.text.trim().isNotEmpty) {
                  Navigator.pop(context, editController.text.trim());
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );

    if (newName != null && newName.isNotEmpty) {
      await dbHelper.updatePartyName(party['id'] as int, newName);
    }
  }

  void _enterSelectionMode(int firstId) {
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
    setState(() {
      _pendingDeletions.add(id);
    });

    if (showSnackBar) {
      _showUndoSnackBar({id});
    }

    _deleteTimers[id] = Timer(const Duration(seconds: 5), () async {
      try {
        final db = await dbHelper.database;
        final parties = await db.query('parties', where: 'id = ?', whereArgs: [id]);
        if (parties.isNotEmpty) {
           await dbHelper.addToBin(
             itemType: 'deleted_party',
             description: 'Deleted party ${parties.first['name']}',
             partyName: parties.first['name'] as String?,
             oldData: parties.first,
           );
        }
      } catch (e) {
        debugPrint('Error backing up party to bin: $e');
      }

      await dbHelper.deleteParty(id);
      if (mounted) {
        setState(() {
          _pendingDeletions.remove(id);
          _deleteTimers.remove(id);
        });
      }
    });
  }

  void _deleteMultipleParties(Set<int> ids) {
    if (ids.isEmpty) return;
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
    final label = ids.length == 1 ? 'Party Deleted' : '${ids.length} Parties Deleted';
    
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 5),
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
                color: Colors.black.withValues(alpha: 0.7),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Row(
            children: [
              const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                    const Text('You have 5 seconds to restore.', style: TextStyle(color: Colors.white70, fontSize: 11)),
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
                  backgroundColor: Colors.white.withValues(alpha: 0.15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                ),
                child: const Text('UNDO', style: TextStyle(color: Colors.amber, fontWeight: FontWeight.w900)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _toggleSelectAll() {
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
      title: Text('SELECTED: ${_selectedIds.length}',
        style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.0, fontSize: 18),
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
              _selectedIds.containsAll(_currentParties.map((p) => p['id'] as int))
                  ? Icons.deselect_rounded
                  : Icons.select_all_rounded,
              color: Colors.white,
              size: 20,
            ),
            label: Text(
              _selectedIds.containsAll(_currentParties.map((p) => p['id'] as int))
                  ? 'DESELECT'
                  : 'SELECT ALL',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
            ),
            style: TextButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.1),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
          onPressed: () => _showDeleteConfirmationDialog(_selectedIds.toList()),
          tooltip: 'Delete Selected',
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  Future<void> _showDeleteConfirmationDialog(List<int> ids) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        int countdown = 3;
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
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              title: const Text('DELETE CONFIRMATION', 
                style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.0, fontSize: 16),
              ),
              content: Text(
                'Are you sure you want to delete ${ids.length} party sheets? This action cannot be undone.',
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('CANCEL', style: TextStyle(color: Colors.grey.shade600, fontWeight: FontWeight.w900)),
                ),
                ElevatedButton(
                  onPressed: canDelete ? () async {
                  // Pre-check: Check if any party has transactions
                  List<String> blockers = [];
                  for (int id in ids) {
                    if (await dbHelper.hasTransactions(id)) {
                      final allP = await dbHelper.getPartiesWithBalance();
                      final p = allP.firstWhere((element) => element['id'] == id, orElse: () => {});
                      if (p.isNotEmpty) blockers.add(p['name']);
                    }
                  }

                  if (blockers.isNotEmpty) {
                    if (!context.mounted) return;
                    Navigator.pop(context);
                    showDialog(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('CANNOT DELETE', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
                        content: Text('The following parties have linked transactions:\n\n${blockers.join(", ")}\n\nPlease delete all transactions first.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK')),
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
                } : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.red.shade100,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
                    color: Colors.grey.withValues(alpha: 0.3),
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
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 22),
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
                _buildBottomSheetTile(
                  icon: Icons.delete_forever_rounded,
                  title: 'DELETE SHEET',
                  subtitle: 'Remove party and all transaction\n• Single press to delete\n• Long press to select multiple',
                  color: Colors.red.shade700,
                  isDangerous: true,
                  onTap: () {
                    Navigator.pop(context);
                    _showDeleteConfirmationDialog([party['id']]);
                  },
                  onLongPress: () {
                    Navigator.pop(context);
                    _enterSelectionMode(party['id']);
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
              Icon(Icons.arrow_forward_ios_rounded, color: Colors.grey.shade300, size: 14),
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
        if (_isSearchSticky || _searchFocusNode.hasFocus || _searchQuery.isNotEmpty) {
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
        drawer: _isSelectionMode ? null : Drawer(
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              DrawerHeader(
                decoration: BoxDecoration(
                  color: Theme.of(context).primaryColor,
                ),
                child: const Text(
                  'More Options',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.pending_actions_rounded, color: Colors.amber),
                title: const Text('Pending Transactions', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.amber)),
                onTap: () async {
                  Navigator.pop(context);
                  final result = await Navigator.push(context, MaterialPageRoute(builder: (context) => const PendingTransactionsPage()));
                  if (result == true && mounted) {
                    _refreshParties(); // Refresh if something changed
                  }
                },
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.menu_book_rounded, color: Color(0xFF1A237E)),
                title: const Text('Day Book & Reports', style: TextStyle(fontWeight: FontWeight.bold)),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const DayBookPage()));
                },
              ),
              ListTile(
                leading: const Icon(Icons.analytics_rounded),
                title: const Text('Reports & Analytics'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const ReportsPage()));
                },
              ),

              ListTile(
                leading: const Icon(Icons.delete_sweep_rounded),
                title: const Text('Recycle Bin'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const BinPage()));
                },
              ),
              ListTile(
                leading: const Icon(Icons.backup),
                title: const Text('Backup Data'),
                onTap: () {
                  // TODO: Handle backup
                  Navigator.pop(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.restore),
                title: const Text('Restore Data'),
                onTap: () {
                  // TODO: Handle restore
                  Navigator.pop(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.settings),
                title: const Text('Settings'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const SettingsPage()));
                },
              ),
            ],
          ),
        ),
        appBar: _isSelectionMode ? _buildSelectionAppBar() : AppBar(
          title: const Text('DASHBOARD', 
            style: TextStyle(
              fontWeight: FontWeight.w900, 
              letterSpacing: 2.0,
              fontSize: 20,
            )
          ),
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
                if (!_isSearchSticky && notification.metrics.pixels < -_searchThreshold) {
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
                    .where((party) => !_pendingDeletions.contains(party['id']))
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

          final totalBalance = allParties.fold(0.0, (sum, p) => sum + (p['balance'] ?? 0.0));
          final filteredParties = _searchQuery.isEmpty
              ? allParties
              : allParties.where((party) {
                  final partyName = party['name'].toString();
                  return partyName.contains(_searchQuery.toUpperCase());
                }).toList();
          
          return ListView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            padding: AdaptiveLayout.getAdaptivePadding(context, portraitH: 16, landscapeH: 4, portraitV: 16, landscapeV: 8, bottomBreath: AdaptiveLayout.kBottomPadding),
            children: [
              // Spacer for Sticky Search Bar
              SizeTransition(
                sizeFactor: _spacerAnimation,
                axisAlignment: -1.0,
                child: const SizedBox(height: 100), // Matches search bar height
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
                              _buildSummaryCard(totalBalance, allParties),
                              const SizedBox(height: 24),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('All Parties', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                  PopupMenuButton<SortOption>(
                                    icon: const Icon(Icons.sort, color: Colors.black54),
                                    onSelected: (SortOption result) {
                                      setState(() {
                                        _currentSort = result;
                                        _refreshParties();
                                      });
                                    },
                                    itemBuilder: (BuildContext context) => <PopupMenuEntry<SortOption>>[
                                      const PopupMenuItem<SortOption>(value: SortOption.az, child: Text('A-Z')),
                                      const PopupMenuItem<SortOption>(value: SortOption.za, child: Text('Z-A')),
                                      const PopupMenuItem<SortOption>(value: SortOption.newest, child: Text('Newest First')),
                                      const PopupMenuItem<SortOption>(value: SortOption.oldest, child: Text('Oldest First')),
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
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildQuickActionButton(
                        context, 
                        'DAY BOOK', 
                        Icons.menu_book_rounded, 
                        const Color(0xFF1A237E), 
                        () => Navigator.push(context, MaterialPageRoute(builder: (context) => const DayBookPage()))
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildQuickActionButton(
                        context, 
                        'REPORTS', 
                        Icons.analytics_rounded, 
                        Colors.teal, 
                        () => Navigator.push(context, MaterialPageRoute(builder: (context) => const ReportsPage()))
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
                           final result = await Navigator.push(context, MaterialPageRoute(builder: (context) => const PendingTransactionsPage()));
                           if (result == true && mounted) _refreshParties();
                        }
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
      floatingActionButton: SpeedDial(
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
                MaterialPageRoute(builder: (context) => const AddTransactionPage()),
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
    ));
  }

  Widget _buildSummaryCard(double totalBalance, List<Map<String, dynamic>> parties) {
    final double toCollect = parties.where((p) => (p['balance'] ?? 0.0) > 0).fold(0.0, (sum, p) => sum + p['balance']);
    final double toPay = parties.where((p) => (p['balance'] ?? 0.0) < 0).fold(0.0, (sum, p) => sum + p['balance']).abs();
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
                  Text('TOTAL NET BALANCE', 
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.6), 
                      fontSize: 12, 
                      fontWeight: FontWeight.w900, 
                      letterSpacing: 2.0
                    )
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
                          shadows: [Shadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 4))]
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
                      border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        GestureDetector(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const FilteredPartiesPage(title: 'Debtors', type: 'debtors'),
                              ),
                            );
                            if (mounted) _refreshParties();
                          },
                          child: _buildBalanceDetail('TO COLLECT', '₹ ${formatAmountDisplay(toCollect)}', Icons.arrow_upward_rounded, Colors.greenAccent),
                        ),
                        Container(width: 1, height: 30, color: Colors.white10),
                        GestureDetector(
                          onTap: () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const FilteredPartiesPage(title: 'Creditors', type: 'creditors'),
                              ),
                            );
                            if (mounted) _refreshParties();
                          },
                          child: _buildBalanceDetail('TO PAY', '₹ ${formatAmountDisplay(toPay)}', Icons.arrow_downward_rounded, Colors.redAccent),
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

  Widget _buildBalanceDetail(String title, String amount, IconData icon, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, color: color, size: 22),
        const SizedBox(height: 4),
        Text(title, 
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.5), 
            fontSize: 10, 
            fontWeight: FontWeight.w900, 
            letterSpacing: 1.0
          )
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
                  letterSpacing: 0.5
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBar() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: TextField(
        focusNode: _searchFocusNode,
        controller: _searchController,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        decoration: InputDecoration(
          hintText: 'Search parties...',
          hintStyle: TextStyle(color: Colors.grey.withValues(alpha: 0.5), fontWeight: FontWeight.normal),
          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF1A237E)),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        ),
        textCapitalization: TextCapitalization.characters,
      ),
    );
  }

  Widget _buildQuickActionButton(BuildContext context, String label, IconData icon, Color color, VoidCallback onTap) {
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
    final filtered = parties.where((p) => !_pendingDeletions.contains(p['id'])).toList();
    _currentParties = filtered;
    
    if (filtered.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 40.0),
          child: Text('No matching parties found.', textAlign: TextAlign.center, style: TextStyle(fontSize: 16, color: Colors.grey)),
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
        final amount = (party['balance'] as num?)?.toDouble() ?? 0.0;
        final isNegative = amount < 0;
        
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFFE0F2FE) : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: isSelected ? const Color(0xFF1A237E).withValues(alpha: 0.5) : Colors.transparent, 
              width: 1.5
            ),
            boxShadow: [
              BoxShadow(
                color: isSelected ? const Color(0xFF1A237E).withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.02),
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
                    MaterialPageRoute(builder: (context) => PartyDetailsPage(partyName: party['name'])),
                  );
                }
              },
              onLongPress: () {
                if (_isSelectionMode) {
                  _toggleSelection(id);
                } else {
                  _showPartyOptions(party);
                }
              },
              child: Padding(
                padding: AdaptiveLayout.getAdaptivePadding(context, portraitH: 16, landscapeH: 12, portraitV: 16, landscapeV: 12),
                child: Row(
                  children: [
                    if (_isSelectionMode)
                      Padding(
                        padding: const EdgeInsets.only(right: 12.0),
                        child: Icon(
                          isSelected ? Icons.check_circle_rounded : Icons.circle_outlined,
                          color: isSelected ? const Color(0xFF1A237E) : Colors.grey,
                          size: 24,
                        ),
                      ),
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            isSelected ? const Color(0xFF1A237E) : const Color(0xFF1A237E).withValues(alpha: 0.1),
                            isSelected ? const Color(0xFF0A192F) : const Color(0xFF0A192F).withValues(alpha: 0.05),
                          ],
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: isSelected && !_isSelectionMode // Small check icon if selected but not in mode? (Not possible)
                          ? const Icon(Icons.check_rounded, color: Colors.white, size: 28)
                          : Text(
                              (party['name'] as String)[0].toUpperCase(),
                              style: TextStyle(
                                color: isSelected ? Colors.white : const Color(0xFF1A237E),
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
                          Text(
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
                          const SizedBox(height: 4),
                          SizedBox(
                            width: double.infinity,
                            child: MarqueeWidget(
                              animationDuration: const Duration(milliseconds: 6000),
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
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: isNegative ? Colors.red.withValues(alpha: 0.1) : Colors.green.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              isNegative ? 'TO PAY' : 'COLLECT',
                              style: TextStyle(
                                color: isNegative ? Colors.red.shade700 : Colors.green.shade700,
                                fontWeight: FontWeight.w900,
                                fontSize: 10,
                                letterSpacing: 0.5,
                              ),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Icon(
                            isNegative ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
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
    final double rawProgress = (_pullDistance / _searchThreshold).clamp(0.0, 1.0);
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
                 filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10), // Reduced blur for performance
                 child: Container(
                   decoration: BoxDecoration(
                     color: Colors.white.withValues(alpha: 0.9), // Slightly more opaque
                     borderRadius: BorderRadius.circular(30),
                     boxShadow: [
                       BoxShadow(
                         color: const Color(0xFF1A237E).withValues(alpha: 0.15),
                         blurRadius: 15,
                         offset: const Offset(0, 5),
                       ),
                     ],
                     border: Border.all(
                       color: Colors.white,
                       width: 1.5,
                     ),
                   ),
                   child: TextField(
                     controller: _searchController,
                     focusNode: _searchFocusNode,
                     style: const TextStyle(color: Color(0xFF0A192F), fontWeight: FontWeight.bold, fontSize: 16),
                     decoration: InputDecoration(
                       hintText: 'Search parties...',
                       hintStyle: TextStyle(color: Colors.grey.shade500, fontWeight: FontWeight.w500),
                       prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF1A237E)),
                       border: InputBorder.none,
                       contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text('EXIT APP', 
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.0, fontSize: 16, color: Color(0xFF0A192F)),
        ),
        content: const Text(
          'Are you sure you want to close the app?',
          style: TextStyle(fontWeight: FontWeight.w500, color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('CANCEL', style: TextStyle(color: Colors.grey.shade600, fontWeight: FontWeight.w900)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A237E),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
            child: const Text('EXIT', style: TextStyle(fontWeight: FontWeight.w900)),
          ),
        ],
      ),
    ) ?? false;
  }

  Future<void> _showImportChoicePopup() async {
    final drafts = await dbHelper.getExcelDrafts();
    final hasDraft = drafts.isNotEmpty;

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
        child: AlertDialog(
          backgroundColor: Colors.white.withOpacity(0.9),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          title: const Text('EXCEL IMPORT', 
            style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1.5, fontSize: 18, color: Color(0xFF0A192F)),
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
                      color: hasDraft ? const Color(0xFF1E3A8A) : Colors.grey.shade400,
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
                        Navigator.push(context, MaterialPageRoute(
                          builder: (context) => const ExcelImportPage(initialAction: ImportAction.newFile)
                        ));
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
              child: Text('CANCEL', style: TextStyle(color: Colors.grey.shade600, fontWeight: FontWeight.w900, letterSpacing: 1.0)),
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
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            title: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('RESUME DRAFT', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
                if (initialDrafts.isNotEmpty)
                  _buildStatusChip('${initialDrafts.length} Saved', const Color(0xFF1E3A8A), true),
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
                          Icon(Icons.folder_open_outlined, size: 48, color: Colors.grey),
                          SizedBox(height: 16),
                          Text('No drafts found', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold)),
                        ],
                      ),
                    )
                  else ...[
                    const Text('Select a saved progress to continue:', style: TextStyle(fontSize: 13, color: Colors.grey)),
                    const SizedBox(height: 16),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          children: initialDrafts.map((d) {
                            final int id = d['id'];
                            final String party = d['party_name'] ?? 'Unknown Party';
                            final String date = d['import_date'] ?? 'No Date';
                            final int? rowCount = d['row_count'];
                            
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E3A8A).withOpacity(0.05),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: const Color(0xFF1E3A8A).withOpacity(0.1)),
                              ),
                              child: ListTile(
                                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                                leading: const CircleAvatar(
                                  backgroundColor: Color(0xFF1E3A8A),
                                  radius: 18,
                                  child: Icon(Icons.description_outlined, color: Colors.white, size: 20),
                                ),
                                title: Text(party.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13), overflow: TextOverflow.ellipsis),
                                subtitle: Text('Imported $date • ${rowCount ?? 0} Rows', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                                  onPressed: () async {
                                    final bool? confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text('DELETE DRAFT?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                        content: const Text('This will permanently remove your progress. Are you sure?'),
                                        actions: [
                                          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
                                          TextButton(
                                            onPressed: () => Navigator.pop(context, true), 
                                            child: const Text('DELETE', style: TextStyle(color: Colors.red))
                                          ),
                                        ],
                                      ),
                                    );

                                    if (confirm == true) {
                                      await dbHelper.deleteExcelDraft(id);
                                      final updated = await dbHelper.getExcelDrafts();
                                      setDialogState(() {
                                        initialDrafts.clear();
                                        initialDrafts.addAll(updated);
                                      });
                                    }
                                  },
                                ),
                                onTap: () {
                                  Navigator.pop(context);
                                  Navigator.push(context, MaterialPageRoute(
                                    builder: (context) => ExcelImportPage(initialAction: ImportAction.resume, draftId: id)
                                  ));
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
                child: Text('BACK', style: TextStyle(color: Colors.grey.shade600, fontWeight: FontWeight.w900)),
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
          color: isEnabled ? color.withOpacity(0.05) : Colors.grey.withOpacity(0.05),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: isEnabled ? color.withOpacity(0.2) : Colors.grey.withOpacity(0.2)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isEnabled ? color : Colors.grey.shade300,
                shape: BoxShape.circle,
                boxShadow: isEnabled ? [
                  BoxShadow(color: color.withOpacity(0.3), blurRadius: 4, offset: const Offset(0, 2))
                ] : null,
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 12),
            Text(label, 
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 11, color: isEnabled ? color : Colors.grey.shade500, letterSpacing: 0.5)
            ),
            const SizedBox(height: 2),
            Text(subtitle, 
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 9, color: isEnabled ? Colors.grey.shade600 : Colors.grey.shade400)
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
      child: Text(label, style: TextStyle(color: color, fontSize: compact ? 10 : 12, fontWeight: FontWeight.bold)),
    );
  }
}
