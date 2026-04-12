import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import 'package:digital_accounts/add_transaction_page.dart';
import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/marquee_widget.dart';
import 'package:digital_accounts/number_formatting.dart';
import 'package:digital_accounts/party_ledger_pdf_page.dart';
import 'package:digital_accounts/sticky_table_header_delegate.dart';
import 'package:digital_accounts/oem_report_pdf_page.dart';
import 'package:digital_accounts/party_notes_page.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:flutter/foundation.dart'; // For compute
import 'package:flutter/services.dart';
import 'package:digital_accounts/global_refresh_notifier.dart';
import 'package:digital_accounts/utils/adaptive_layout.dart';
import 'package:digital_accounts/utils/stream_debouncer.dart';
import 'package:digital_accounts/chat_page.dart';
import 'package:digital_accounts/login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_accounts/services/cloud_sync_service.dart';
import 'package:digital_accounts/services/permission_service.dart';

// Global type utilities for crash-safe data access
int tI(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

double tD(dynamic v) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? 0.0;
  return 0.0;
}

// Top-level function for Isolate
Map<String, dynamic> _processTransactions(Map<String, dynamic> input) {
  final List<Map<String, dynamic>> sortedTransactions =
      List<Map<String, dynamic>>.from(input['transactions']);

  // High-performance custom sort replicating SQLite ORDER BY logic without DB overhead
  sortedTransactions.sort((a, b) {
    // 1. Date comparison (Strictly sorting DD-MM-YYYY dates)
    final dateA = a['date'] as String? ?? '';
    final dateB = b['date'] as String? ?? '';

    // Robust date normalization for chronological sorting
    String sDate(String d) {
      if (d.isEmpty) return d;
      try {
        final dashParts = d.split('-');
        if (dashParts.length >= 3) {
          if (dashParts[0].length == 4) {
            // Case: YYYY-MM-DD
            return "${dashParts[0]}${dashParts[1].padLeft(2, '0')}${dashParts[2].substring(0, 2).padLeft(2, '0')}";
          } else {
            // Case: DD-MM-YYYY
            final year = dashParts[2].length > 4
                ? dashParts[2].substring(0, 4)
                : dashParts[2];
            return "$year${dashParts[1].padLeft(2, '0')}${dashParts[0].padLeft(2, '0')}";
          }
        }
        final slashParts = d.split('/');
        if (slashParts.length >= 3) {
          final year = slashParts[2].length > 4
              ? slashParts[2].substring(0, 4)
              : slashParts[2];
          return "$year${slashParts[1].padLeft(2, '0')}${slashParts[0].padLeft(2, '0')}";
        }
      } catch (_) {}
      return d;
    }

    int cmp = sDate(dateA).compareTo(sDate(dateB));
    if (cmp != 0) return cmp;

    // 2. (CASE WHEN credit > 0 THEN 1 ELSE 0 END) ASC -> Cargo (Debit) first, then Payments (Credit)
    final creditA = tD(a['credit']);
    final creditB = tD(b['credit']);
    final typeA = creditA > 0 ? 1 : 0;
    final typeB = creditB > 0 ? 1 : 0;
    cmp = typeA.compareTo(typeB);
    if (cmp != 0) return cmp;

    // 3. User-defined sort order within same date/type
    final sA = tI(a['sort_order']);
    final sB = tI(b['sort_order']);
    cmp = sA.compareTo(sB);
    if (cmp != 0) return cmp;

    // 4. server_id ASC (Deterministic across devices for synced data)
    final sidA = a['server_id']?.toString() ?? '';
    final sidB = b['server_id']?.toString() ?? '';
    if (sidA.isNotEmpty || sidB.isNotEmpty) {
      cmp = sidA.compareTo(sidB);
      if (cmp != 0) return cmp;
    }

    // 5. id ASC (Final fallback for local items)
    final idA = tI(a['id']);
    final idB = tI(b['id']);
    return idA.compareTo(idB);
  });

  final int partyId = tI(input['partyId']);
  final double openingBalance = tD(input['openingBalance']);

  double totalDebit = 0;
  double totalCredit = 0;
  double runningBalance = openingBalance;

  final transactionsWithBalance = sortedTransactions.map((tx) {
    final newTx = Map<String, dynamic>.from(tx);
    final debit = tD(tx['total_debit']);
    final credit = tD(tx['credit']);
    totalDebit += debit;
    totalCredit += credit;
    runningBalance += (debit - credit);
    newTx['running_balance'] = runningBalance;

    // Cache parsing locally so UI doesn't have to rebuild it
    if (newTx['cell_colors'] != null && newTx['cell_colors'] is String) {
      try {
        final decoded = jsonDecode(newTx['cell_colors']);
        if (decoded is Map) {
          final mapped = decoded.map(
            (k, v) => MapEntry(
              k.toString().toUpperCase(),
              v is int ? v : int.tryParse(v.toString()) ?? 0,
            ),
          );
          newTx['_parsed_cell_colors'] = mapped;
        }
      } catch (_) {}
    }

    if (newTx['highlighted_fields'] != null) {
      newTx['_parsed_highlighted_fields'] = newTx['highlighted_fields']
          .toString()
          .split(',')
          .map((e) => e.toUpperCase())
          .toList();
    }

    return newTx;
  }).toList();

  return {
    'id': partyId,
    'transactions': transactionsWithBalance,
    'total_debit': totalDebit,
    'total_credit': totalCredit,
    'balance': runningBalance,
    'openingBalance': openingBalance,
  };
}

class PartyDetailsPage extends StatefulWidget {
  final String? partyName;
  final int? partyId;
  final int? highlightTxId;
  final int? targetIndex;
  final bool startInFocusMode;

  const PartyDetailsPage({
    super.key,
    this.partyName,
    this.partyId,
    this.highlightTxId,
    this.targetIndex,
    this.startInFocusMode = false,
  });

  @override
  State<PartyDetailsPage> createState() => _PartyDetailsPageState();
}

class _PartyDetailsPageState extends State<PartyDetailsPage>
    with TickerProviderStateMixin {
  late AnimationController _rgbController;
  late Stream<Map<String, dynamic>> _partyDataStream;
  late String _currentPartyName;
  int? _expandedTxId;
  int? _selectedTxId;
  bool _isTableView = false;
  bool _isOemView = false;
  bool _hasChanges = false;
  bool _isFabTransparent = false;
  final ScrollController _scrollController = ScrollController();
  bool _isAppBarCollapsed = false;
  Orientation? _lastOrientation;
  bool _showPurpleBorder = false;
  Timer? _highlightTimer;
  final Map<int, Timer> _deleteTimers = {};
  final Set<int> _pendingDeletions = {};
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};
  List<Map<String, dynamic>> _currentTransactions = [];
  bool _isFocusMode = false;
  bool _isReorderMode = false;
  String? _reorderTargetDate;
  bool _initialScrollDone = false;
  bool _isOrientationChanging = false;
  bool _expansionJumpDone = false;

  final double _rowHeightCapture = 86.0;

  Timer? _orientationDebounceTimer;

  bool _isAdmin = true;
  bool _isReadyToShow = true;
  late AnimationController _blinkController;
  late Animation<double> _highlightOpacity;

  // Linked Scroll Controllers for Sync
  final ScrollController _headerScrollCtrl = ScrollController();
  final ScrollController _bodyScrollCtrl = ScrollController();

  final double _expandedHeight = 360.0; // Increased to prevent overflow
  final double _collapsedHeight = 100.0;

  // Live-refresh subscriptions (kept alive for page lifetime)
  StreamSubscription? _txChangeSub;
  StreamSubscription? _partyChangeSub;
  VoidCallback? _streamUpdate; // Points to stream's update() function

  // Filter State
  String? _sortColumn;
  bool _sortAscending = true;
  final Map<String, String> _columnSearchQueries = {};
  final Map<String, Set<String>> _columnSelectedValues = {};
  DateTime? _filterDateStart;
  DateTime? _filterDateEnd;
  // Complex numeric filters e.g. {'type': 'range', 'min': 10, 'max': 20} or {'type': '>=': 'val': 100}
  final Map<String, Map<String, dynamic>> _columnNumericFilters = {};
  List<Map<String, dynamic>> _filteredTransactions = []; // Cache for UI
  final GlobalKey _highlightKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _checkUserRole();
    Future.microtask(() => CloudSyncService.startGlobalSync());
    _currentPartyName = widget.partyName ?? '';
    _initPartyDetails();
    _isFocusMode = widget.startInFocusMode;

    if (_isFocusMode) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    }

    // Auto-select and expand highlighted transaction
    if (widget.highlightTxId != null) {
      _isReadyToShow = false;
      _selectedTxId = widget.highlightTxId;
      _expandedTxId = widget.highlightTxId;
      _showPurpleBorder = true;

      // Remove purple border after 5 seconds
      _highlightTimer = Timer(const Duration(seconds: 5), () {
        if (mounted) {
          setState(() => _showPurpleBorder = false);
        }
      });
    }

    // Auto-scroll to target index if provided
    if (widget.targetIndex != null && widget.highlightTxId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollToTargetIndex();
      });
    }

    _partyDataStream = _getPartyDataStream();
    _scrollController.addListener(_onScroll);

    // ⚡ LIVE REFRESH: Subscribe ONCE to DB streams — fires on any change (local or cloud realtime)
    // Routes through the stream's own debounced update() to prevent double fetches
    _txChangeSub = DatabaseHelper.instance.transactionsStream.listen((_) {
      debugPrint('🚨 [UI_STREAM] Transactions changed listener fired.');
      if (mounted) _streamUpdate?.call();
    });
    _partyChangeSub = DatabaseHelper.instance.partiesStream.listen((_) {
      debugPrint('🚨 [UI_STREAM] Parties changed listener fired.');
      if (mounted) _streamUpdate?.call();
    });

    // Link Scroll Controllers
    _headerScrollCtrl.addListener(() {
      if (_headerScrollCtrl.hasClients && _bodyScrollCtrl.hasClients) {
        if (_headerScrollCtrl.offset != _bodyScrollCtrl.offset) {
          _bodyScrollCtrl.jumpTo(_headerScrollCtrl.offset);
        }
      }
    });

    _bodyScrollCtrl.addListener(() {
      if (_bodyScrollCtrl.hasClients && _headerScrollCtrl.hasClients) {
        if (_bodyScrollCtrl.offset != _headerScrollCtrl.offset) {
          _headerScrollCtrl.jumpTo(_bodyScrollCtrl.offset);
        }
      }
    });

    _rgbController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    )..repeat();

    // Blinking Logic for High-Priority Highlight (800ms per blink cycle)
    _blinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);

    _highlightOpacity = Tween<double>(
      begin: 0.2,
      end: 0.7,
    ).animate(_blinkController);

    // Listen for global refresh events
    GlobalRefreshNotifier.instance.addListener(_onGlobalRefresh);
  }

  Future<void> _initPartyDetails() async {
    if (widget.partyId != null) {
      final party = await DatabaseHelper.instance.getPartyById(widget.partyId!);
      if (party != null && mounted) {
        setState(() {
          _currentPartyName = party['name'];
        });
      }
    } else if (_currentPartyName.isNotEmpty) {
      await DatabaseHelper.instance.findPartyByName(_currentPartyName);
    }
  }

  Future<void> _checkUserRole() async {
    final prefs = await SharedPreferences.getInstance();
    final isAdmin = prefs.getBool('is_admin_logged_in') ?? false;
    if (mounted) {
      setState(() {
        _isAdmin = isAdmin;
      });
    }
  }

  void _onGlobalRefresh() async {
    if (GlobalRefreshNotifier.instance.forceLogout) {
      GlobalRefreshNotifier.instance.forceLogout = false;
      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (context) => const LoginPage()),
          (route) => false,
        );
      }
      return;
    }

    // Role-based Update Logic
    if (GlobalRefreshNotifier.instance.newRoleMessage != null) {
      final newRole = GlobalRefreshNotifier.instance.newRoleMessage!;
      // NOTE: main.dart handles the actual persistent update and permissions refresh.
      // We just show UI feedback here if we are the active page.
      if (mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            title: const Row(
              children: [
                Icon(Icons.security_rounded, color: Colors.blueAccent),
                SizedBox(width: 10),
                Text(
                  'Role Changed',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
              ],
            ),
            content: Text(
              'Working session updated. Your role is now ${newRole.toUpperCase()}. Permissions have been adjusted.',
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  setState(() {}); // Rebuild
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
      // Note: We don't clear the message here because other pages (like Dashboard) might need to see it too.
      // Or we can rely on main.dart to clear it eventually.
      // Actually, if we clear it here, Dashboard won't show it.
      // Better: GlobalRefreshNotifier should manage the "shown" state.
    }

    // Removed the full setState rebuild.
    // The stream already listens to transactionsStream and partiesStream internally.
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final newOrientation = MediaQuery.of(context).orientation;

    // Orientation debouncing to prevent mid-rotation rebuilds
    if (_lastOrientation != null && _lastOrientation != newOrientation) {
      setState(() => _isOrientationChanging = true);
      _orientationDebounceTimer?.cancel();
      _orientationDebounceTimer = Timer(const Duration(milliseconds: 150), () {
        if (mounted) {
          setState(() {
            _isOrientationChanging = false;
            _lastOrientation = newOrientation;
            _isTableView = newOrientation == Orientation.landscape;

            // Auto-deactivate Focus Mode when switching to Portrait
            if (newOrientation == Orientation.portrait && _isFocusMode) {
              _isFocusMode = false;
              SystemChrome.setEnabledSystemUIMode(
                SystemUiMode.manual,
                overlays: SystemUiOverlay.values,
              );
            }
          });
        }
      });
    } else if (_lastOrientation == null) {
      _lastOrientation = newOrientation;
      _isTableView = newOrientation == Orientation.landscape;
    }
  }

  @override
  void dispose() {
    _txChangeSub?.cancel();
    _partyChangeSub?.cancel();
    _orientationDebounceTimer?.cancel();
    _highlightTimer?.cancel();
    GlobalRefreshNotifier.instance.removeListener(_onGlobalRefresh);
    for (var timer in _deleteTimers.values) {
      timer.cancel();
    }
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _headerScrollCtrl.dispose();
    _bodyScrollCtrl.dispose();
    _rgbController.dispose();
    _blinkController.dispose();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    super.dispose();
  }

  void _onScroll() {
    final bool isCollapsed =
        _scrollController.hasClients &&
        _scrollController.offset > (_expandedHeight - _collapsedHeight);
    if (isCollapsed != _isAppBarCollapsed) {
      setState(() {
        _isAppBarCollapsed = isCollapsed;
      });
    }
  }

  void _toggleFocusMode() {
    setState(() {
      _isFocusMode = !_isFocusMode;
      SystemChrome.setEnabledSystemUIMode(
        _isFocusMode ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      if (!_isFocusMode) {
        // RESET Logic: Clear all filters when exiting Focus Mode
        _columnSearchQueries.clear();
        _columnSelectedValues.clear();
        _columnNumericFilters.clear();
        _filterDateStart = null;
        _filterDateEnd = null;
        _sortColumn = null;
        _filteredTransactions = _getFilteredTransactions();
      }
    });
  }

  void _scrollToTargetIndex() {
    if (!_scrollController.hasClients) return;
    if (widget.targetIndex == null) return;

    const double estimatedRowHeight = 85.0;

    // Determine Header Height based on Orientation for accurate offset
    final orientation = MediaQuery.of(context).orientation;
    final double headerHeight = (orientation == Orientation.landscape)
        ? 90.0
        : 360.0; // Landscape Toolbar vs Portrait Expanded

    final double itemTop =
        headerHeight + (widget.targetIndex! * estimatedRowHeight);
    final double viewportHeight = _scrollController.position.viewportDimension;

    // Center the target
    final double centeredOffset =
        itemTop - (viewportHeight / 2) + (estimatedRowHeight / 2);

    // Clamp to valid scroll range
    final double clampedOffset = centeredOffset.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );

    _scrollController.jumpTo(clampedOffset);
    debugPrint(
      'AutoScroll: Jumped to index ${widget.targetIndex} centered at $clampedOffset',
    );
  }

  // --- Excel-Style Filtering Logic ---

  List<Map<String, dynamic>> _getFilteredTransactions() {
    List<Map<String, dynamic>> filtered = List.from(_currentTransactions);

    // EXCLUDE PENDING DELETIONS: Ensure immediate UI feedback
    if (_pendingDeletions.isNotEmpty) {
      filtered = filtered
          .where((tx) => !_pendingDeletions.contains(tx['id']))
          .toList();
    }

    // Focused Reorder Mode
    if (_isReorderMode && _reorderTargetDate != null) {
      filtered = filtered
          .where((tx) => tx['date'] == _reorderTargetDate)
          .toList();
      return filtered;
    }

    // 0. Date Range Filter
    if (_filterDateStart != null) {
      filtered = filtered.where((tx) {
        if (tx['date'] == null) return false;
        try {
          final dt = DateTime.parse(tx['date']);
          final start = _filterDateStart!;
          final end =
              _filterDateEnd
                  ?.add(const Duration(days: 1))
                  .subtract(const Duration(seconds: 1)) ??
              DateTime(2100);
          return dt.isAfter(start.subtract(const Duration(seconds: 1))) &&
              dt.isBefore(end);
        } catch (_) {
          return false;
        }
      }).toList();
    }

    // 1. Text Search & Range Filter
    _columnSearchQueries.forEach((key, query) {
      if (query.isNotEmpty) {
        // Check for Range Format "min-max" (e.g. "100-200" or "10.5-20.5")
        // Only if column is likely numeric
        bool isRangeQuery = false;
        double? minQ, maxQ;
        final rangeMatch = RegExp(
          r'^(\d+(\.\d+)?)\s*-\s*(\d+(\.\d+)?)$',
        ).firstMatch(query.trim());
        if (rangeMatch != null) {
          minQ = double.tryParse(rangeMatch.group(1)!);
          maxQ = double.tryParse(rangeMatch.group(3)!);
          if (minQ != null && maxQ != null) isRangeQuery = true;
        }

        filtered = filtered.where((tx) {
          final val = tx[key];

          if (isRangeQuery && val != null) {
            final numVal = double.tryParse(val.toString());
            if (numVal != null) {
              return numVal >= minQ! && numVal <= maxQ!;
            }
          }

          final valStr = val?.toString().toLowerCase() ?? '';
          return valStr.contains(query.toLowerCase());
        }).toList();
      }
    });

    // 1.5 Advanced Numeric Filters
    _columnNumericFilters.forEach((key, filter) {
      if (filter.isNotEmpty) {
        filtered = filtered.where((tx) {
          final val = double.tryParse(tx[key]?.toString() ?? '');
          if (val == null) return false;

          final type = filter['type'];
          if (type == 'equals') return val == (filter['val'] as num).toDouble();
          if (type == 'greater') return val > (filter['val'] as num).toDouble();
          if (type == 'greater_eq') {
            return val >= (filter['val'] as num).toDouble();
          }
          if (type == 'less') return val < (filter['val'] as num).toDouble();
          if (type == 'less_eq') {
            return val <= (filter['val'] as num).toDouble();
          }
          if (type == 'between') {
            final min = (filter['min'] as num).toDouble();
            final max = (filter['max'] as num).toDouble();
            return val >= min && val <= max;
          }
          return true;
        }).toList();
      }
    });

    // 2. Value Selection Filter
    _columnSelectedValues.forEach((key, selectedValues) {
      if (selectedValues.isNotEmpty) {
        filtered = filtered.where((tx) {
          final String valString = tx[key]?.toString() ?? '';
          return selectedValues.contains(valString);
        }).toList();
      }
    });

    // 3. Sorting
    if (_sortColumn != null && _sortColumn != 'date') {
      // Disable sort for date as requested? Or just hide option? "Remove Sort A-Z options for this column" implies sorting is disabled or hidden UI wise. Logic can stay if programmatic, but user can't trigger it.
      filtered.sort((a, b) {
        final valA = a[_sortColumn];
        final valB = b[_sortColumn];

        int cmp = 0;
        if (valA == null && valB == null) {
          cmp = 0;
        } else if (valA == null)
          cmp = -1;
        else if (valB == null)
          cmp = 1;
        else if (valA is num && valB is num) {
          cmp = valA.compareTo(valB);
        } else {
          cmp = valA.toString().compareTo(valB.toString());
        }

        return _sortAscending ? cmp : -cmp;
      });
    }

    return filtered;
  }

  Set<String> _getUniqueValuesForColumn(String key) {
    // Get ALL values from the FULL dataset (not just currently filtered)
    // so users can see all options even if some are hidden by other filters.
    // OR: Filter based on other columns? Excel typically filters based on current view.
    // Let's use _currentTransactions (full list) for now to keep it simple.
    return _currentTransactions.map((tx) => tx[key]?.toString() ?? '').toSet();
  }

  void _showFilterDialog(String columnKey, String columnLabel) {
    if (columnKey == 'date') {
      _showDateFilterDialog(columnKey, columnLabel);
      return;
    }

    final isNumeric = [
      'ctns',
      'amount',
      'rate',
      't_rate',
      'cbm_kg',
      'cbm_rate',
      'gst',
      'other_expenses',
      'total_debit',
      'credit',
      'running_balance',
    ].contains(columnKey);

    final uniqueValues = _getUniqueValuesForColumn(columnKey).toList()
      ..sort((a, b) {
        if (isNumeric) {
          final na = double.tryParse(a) ?? 0;
          final nb = double.tryParse(b) ?? 0;
          return na.compareTo(nb);
        }
        return a.compareTo(b);
      });

    final currentSearch = _columnSearchQueries[columnKey] ?? '';
    final currentSelected = _columnSelectedValues[columnKey] ?? <String>{};

    // Temp state for dialog
    final Set<String> tempSelected = Set.from(
      currentSelected.isEmpty ? uniqueValues : currentSelected,
    );
    String tempSearch = currentSearch;
    final TextEditingController searchCtrl = TextEditingController(
      text: tempSearch,
    );

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          final filteredOptions = uniqueValues
              .where(
                (val) => val.toLowerCase().contains(tempSearch.toLowerCase()),
              )
              .toList();
          final isAllSelected = filteredOptions.every(
            (val) => tempSelected.contains(val),
          );

          return Stack(
            children: [
              Align(
                alignment: Alignment.center,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 24,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).dialogBackgroundColor,
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black26,
                          blurRadius: 10,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    width: 380,
                    height: MediaQuery.of(context).size.height * 0.9,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                          child: Text(
                            'Filter: $columnLabel',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (columnKey != 'date') ...[
                                  // Sort Options
                                  ListTile(
                                    leading: const Icon(
                                      Icons.arrow_upward,
                                      size: 18,
                                    ),
                                    title: const Text(
                                      'Sort A to Z',
                                      style: TextStyle(fontSize: 14),
                                    ),
                                    onTap: () {
                                      setState(() {
                                        _sortColumn = columnKey;
                                        _sortAscending = true;
                                        _filteredTransactions =
                                            _getFilteredTransactions();
                                      });
                                      Navigator.pop(ctx);
                                    },
                                  ),
                                  ListTile(
                                    leading: const Icon(
                                      Icons.arrow_downward,
                                      size: 18,
                                    ),
                                    title: const Text(
                                      'Sort Z to A',
                                      style: TextStyle(fontSize: 14),
                                    ),
                                    onTap: () {
                                      setState(() {
                                        _sortColumn = columnKey;
                                        _sortAscending = false;
                                        _filteredTransactions =
                                            _getFilteredTransactions();
                                      });
                                      Navigator.pop(ctx);
                                    },
                                  ),
                                ],

                                if (isNumeric)
                                  ExpansionTile(
                                    leading: const Icon(
                                      Icons.calculate_outlined,
                                      size: 18,
                                    ),
                                    title: const Text(
                                      'Number Filters',
                                      style: TextStyle(fontSize: 14),
                                    ),
                                    children: [
                                      _buildNumericOpItem(
                                        ctx,
                                        columnKey,
                                        columnLabel,
                                        'equals',
                                        'Equals...',
                                      ),
                                      _buildNumericOpItem(
                                        ctx,
                                        columnKey,
                                        columnLabel,
                                        'greater_eq',
                                        'Greater than or Equal to...',
                                      ),
                                      _buildNumericOpItem(
                                        ctx,
                                        columnKey,
                                        columnLabel,
                                        'less_eq',
                                        'Less than or Equal to...',
                                      ),
                                      _buildNumericOpItem(
                                        ctx,
                                        columnKey,
                                        columnLabel,
                                        'between',
                                        'Between...',
                                      ),
                                    ],
                                  ),

                                const Divider(),
                                // Search Box & Value Dropdown
                                Row(
                                  children: [
                                    Expanded(
                                      child: TextField(
                                        controller: searchCtrl,
                                        decoration: InputDecoration(
                                          hintText: isNumeric
                                              ? 'Search (e.g. 10-20)...'
                                              : 'Search...',
                                          prefixIcon: const Icon(
                                            Icons.search,
                                            size: 18,
                                          ),
                                          isDense: true,
                                          border: const OutlineInputBorder(),
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                vertical: 8,
                                                horizontal: 8,
                                              ),
                                        ),
                                        onChanged: (val) {
                                          setStateDialog(() {
                                            tempSearch = val;
                                          });
                                        },
                                      ),
                                    ),
                                    if (columnKey == 'details')
                                      PopupMenuButton<String>(
                                        icon: const Icon(
                                          Icons.arrow_drop_down_circle_outlined,
                                          color: Colors.blue,
                                        ),
                                        onSelected: (val) {
                                          searchCtrl.text = val;
                                          setStateDialog(
                                            () => tempSearch = val,
                                          );
                                        },
                                        itemBuilder: (context) => uniqueValues
                                            .where((v) => v.isNotEmpty)
                                            .map(
                                              (v) => PopupMenuItem(
                                                value: v,
                                                child: Text(
                                                  v,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                  ),
                                                ),
                                              ),
                                            )
                                            .toList(),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                // Select All Checkbox
                                CheckboxListTile(
                                  value: isAllSelected,
                                  title: const Text(
                                    '(Select All)',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  dense: true,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                  onChanged: (val) {
                                    setStateDialog(() {
                                      if (val == true) {
                                        tempSelected.addAll(filteredOptions);
                                      } else {
                                        tempSelected.removeAll(filteredOptions);
                                      }
                                    });
                                  },
                                ),
                                const Divider(height: 1),
                                // Values List - Unified Scrolling
                                ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: filteredOptions.length,
                                  itemBuilder: (ctx, i) {
                                    final val = filteredOptions[i];
                                    return CheckboxListTile(
                                      value: tempSelected.contains(val),
                                      title: Text(
                                        val.isEmpty ? '(Blanks)' : val,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                      dense: true,
                                      controlAffinity:
                                          ListTileControlAffinity.leading,
                                      onChanged: (selected) {
                                        setStateDialog(() {
                                          if (selected == true) {
                                            tempSelected.add(val);
                                          } else {
                                            tempSelected.remove(val);
                                          }
                                        });
                                      },
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: const Text(
                                  'Clear',
                                  style: TextStyle(fontSize: 12),
                                ),
                                onPressed: () {
                                  setState(() {
                                    _columnSearchQueries.remove(columnKey);
                                    _columnSelectedValues.remove(columnKey);
                                    _columnNumericFilters.remove(columnKey);
                                    _filteredTransactions =
                                        _getFilteredTransactions();
                                  });
                                  Navigator.pop(ctx);
                                },
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                ),
                                child: const Text(
                                  'Apply',
                                  style: TextStyle(fontSize: 12),
                                ),
                                onPressed: () {
                                  setState(() {
                                    _columnSearchQueries[columnKey] =
                                        tempSearch;
                                    if (tempSelected.length ==
                                            uniqueValues.length &&
                                        tempSearch.isEmpty) {
                                      _columnSelectedValues.remove(columnKey);
                                    } else {
                                      _columnSelectedValues[columnKey] =
                                          tempSelected;
                                    }
                                    _filteredTransactions =
                                        _getFilteredTransactions();
                                  });
                                  Navigator.pop(ctx);
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (tempSearch.isNotEmpty)
                Positioned(
                  top: 50,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Material(
                      color: Colors.transparent,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black45,
                              blurRadius: 10,
                              offset: Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Text(
                          tempSearch,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNumericOpItem(
    BuildContext dialogCtx,
    String columnKey,
    String columnLabel,
    String type,
    String label,
  ) {
    return ListTile(
      title: Text(label, style: const TextStyle(fontSize: 13)),
      dense: true,
      onTap: () {
        Navigator.pop(dialogCtx); // Close main filter
        _showNumericOperatorDialog(columnKey, columnLabel, type);
      },
    );
  }

  void _showNumericOperatorDialog(
    String columnKey,
    String columnLabel,
    String type,
  ) {
    final TextEditingController val1 = TextEditingController();
    final TextEditingController val2 = TextEditingController();
    String activeValue = '';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          return Stack(
            children: [
              Align(
                alignment: Alignment.center,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    margin: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 24,
                    ),
                    decoration: BoxDecoration(
                      color: Theme.of(context).dialogBackgroundColor,
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: const [
                        BoxShadow(
                          color: Colors.black26,
                          blurRadius: 10,
                          offset: Offset(0, 4),
                        ),
                      ],
                    ),
                    width: 350,
                    height: 320,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                          child: Text(
                            '$columnLabel: $type',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.symmetric(horizontal: 24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(height: 10),
                                TextField(
                                  controller: val1,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                        signed: true,
                                      ),
                                  autofocus: true,
                                  decoration: InputDecoration(
                                    labelText: type == 'between'
                                        ? 'Minimum'
                                        : 'Value',
                                    border: const OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  onChanged: (v) =>
                                      setStateDialog(() => activeValue = v),
                                ),
                                if (type == 'between') ...[
                                  const SizedBox(height: 20),
                                  TextField(
                                    controller: val2,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                          signed: true,
                                        ),
                                    decoration: const InputDecoration(
                                      labelText: 'Maximum',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    onChanged: (v) =>
                                        setStateDialog(() => activeValue = v),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const Divider(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                child: const Text('Cancel'),
                                onPressed: () => Navigator.pop(ctx),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                child: const Text('Apply'),
                                onPressed: () {
                                  FocusScope.of(
                                    context,
                                  ).unfocus(); // Dismiss keyboard
                                  final v1 = double.tryParse(val1.text);
                                  final v2 = double.tryParse(val2.text);
                                  if (v1 != null) {
                                    setState(() {
                                      // Clear other filters for this column to avoid conflicts
                                      _columnSearchQueries.remove(columnKey);
                                      _columnSelectedValues.remove(columnKey);

                                      if (type == 'between' && v2 != null) {
                                        _columnNumericFilters[columnKey] = {
                                          'type': 'between',
                                          'min': v1,
                                          'max': v2,
                                        };
                                      } else {
                                        _columnNumericFilters[columnKey] = {
                                          'type': type,
                                          'val': v1,
                                        };
                                      }
                                      _filteredTransactions =
                                          _getFilteredTransactions();
                                    });
                                  }
                                  Navigator.pop(ctx);
                                },
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (activeValue.isNotEmpty)
                IgnorePointer(
                  child: Positioned(
                    top: 50,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: Material(
                        color: Colors.transparent,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2563EB),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black45,
                                blurRadius: 10,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Text(
                            activeValue,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  void _showDateFilterDialog(String columnKey, String columnLabel) {
    DateTime? tempStart = _filterDateStart;
    DateTime? tempEnd = _filterDateEnd;

    // Extract available dates from transactions
    final availableDates = _currentTransactions
        .map((tx) => tx['date']?.toString())
        .where((d) => d != null)
        .map((d) {
          try {
            return DateTime.parse(d!);
          } catch (_) {
            return null;
          }
        })
        .where((d) => d != null)
        .cast<DateTime>()
        .toList();

    if (availableDates.isEmpty) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Filter: Date Range'),
          content: const Text('No transactions found with valid dates.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    availableDates.sort((a, b) => a.compareTo(b));
    final firstTxDate = availableDates.first;
    final lastTxDate = availableDates.last;
    final availableDateStrings = availableDates
        .map((d) => DateFormat('yyyy-MM-dd').format(d))
        .toSet();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) => AlertDialog(
          title: Text('Filter: $columnLabel (Date Range)'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: const Text(
                    'Start Date (Mandatory)',
                    style: TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    tempStart == null
                        ? 'Not Selected'
                        : DateFormat('dd-MM-yyyy').format(tempStart!),
                  ),
                  trailing: const Icon(Icons.calendar_today, size: 18),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: tempStart ?? lastTxDate,
                      firstDate: firstTxDate,
                      lastDate: lastTxDate,
                      selectableDayPredicate: (day) => availableDateStrings
                          .contains(DateFormat('yyyy-MM-dd').format(day)),
                    );
                    if (date != null) setStateDialog(() => tempStart = date);
                  },
                ),
                ListTile(
                  title: const Text(
                    'End Date (Optional)',
                    style: TextStyle(fontSize: 13),
                  ),
                  subtitle: Text(
                    tempEnd == null
                        ? 'Not Selected'
                        : DateFormat('dd-MM-yyyy').format(tempEnd!),
                  ),
                  trailing: const Icon(Icons.calendar_today, size: 18),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: tempEnd ?? lastTxDate,
                      firstDate: firstTxDate,
                      lastDate: lastTxDate,
                      selectableDayPredicate: (day) => availableDateStrings
                          .contains(DateFormat('yyyy-MM-dd').format(day)),
                    );
                    if (date != null) setStateDialog(() => tempEnd = date);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              child: const Text('Clear'),
              onPressed: () {
                setState(() {
                  _filterDateStart = null;
                  _filterDateEnd = null;
                  _filteredTransactions = _getFilteredTransactions();
                });
                Navigator.pop(ctx);
              },
            ),
            ElevatedButton(
              child: const Text('Apply'),
              onPressed: () {
                if (tempStart != null) {
                  setState(() {
                    _filterDateStart = tempStart;
                    _filterDateEnd = tempEnd;
                    _filteredTransactions = _getFilteredTransactions();
                  });
                  Navigator.pop(ctx);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Start Date is mandatory')),
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<Map<String, dynamic>> _fetchPartyData({
    bool focusOnly = false,
    bool windowOnly = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    final dbHelper = DatabaseHelper.instance;
    final int? partyId =
        widget.partyId ?? await dbHelper.findPartyByName(_currentPartyName);

    if (partyId == null) {
      return {
        'id': null,
        'transactions': [],
        'total_debit': 0.0,
        'total_credit': 0.0,
        'balance': 0.0,
        'openingBalance': 0.0,
      };
    }

    List<Map<String, dynamic>> transactions;
    const double openingBalance = 0.0;

    final dbFetchStopwatch = Stopwatch()..start();
    if (focusOnly && widget.highlightTxId != null) {
      final tx = await dbHelper.getTransactionById(widget.highlightTxId!);
      transactions = tx != null ? [tx] : [];
    } else {
      transactions = await dbHelper.getTransactionsForParty(partyId);
    }
    dbFetchStopwatch.stop();

    final computeStopwatch = Stopwatch()..start();
    // Offload heavy processing to Isolate
    final result = await compute(_processTransactions, {
      'partyId': partyId,
      'transactions': transactions,
      'openingBalance': openingBalance,
    });
    computeStopwatch.stop();
    stopwatch.stop();

    debugPrint('\n=========================================');
    debugPrint('⌚ [PERFORMANCE] _fetchPartyData LOAD TIME');
    debugPrint('   - Full execution: ${stopwatch.elapsedMilliseconds} ms');
    debugPrint(
      '   - Database Query: ${dbFetchStopwatch.elapsedMilliseconds} ms',
    );
    debugPrint(
      '   - Isolate Parse:  ${computeStopwatch.elapsedMilliseconds} ms',
    );
    debugPrint('   - Processed Txs:  ${transactions.length} rows');
    debugPrint('=========================================\n');

    return result;
  }

  void _refreshData() {
    // DO NOT RECREATE STREAM: Request fresh data inside the existing stream.
    _streamUpdate?.call();

    // Safely update specific UI state flags if needed (don't break the list rendering structure!)
    if (mounted) {
      setState(() {
        // _expandedTxId = null; // optional: depending on user tracking pattern, we might want to preserve this instead.
        _initialScrollDone = false;
        _expansionJumpDone = false;
      });
    }
  }

  void _scrollToHighlightedTx(
    List<Map<String, dynamic>> transactions, {
    VoidCallback? onComplete,
  }) {
    if (_selectedTxId != null) {
      debugPrint(
        'ScrollToHighlight Silently: ID=$_selectedTxId, Txs=${transactions.length}',
      );
      const delay = 100; // Small delay to ensure build is complete

      Future.delayed(const Duration(milliseconds: delay), () {
        if (!mounted) {
          if (onComplete != null) onComplete();
          return;
        }
        final index = transactions.indexWhere(
          (tx) => int.tryParse(tx['id']?.toString() ?? '') == _selectedTxId,
        );
        if (index == -1) {
          if (onComplete != null) onComplete();
          return;
        }

        try {
          if (_scrollController.hasClients) {
            final double screenWidth = MediaQuery.of(context).size.width;
            final double tableWidth = _isSelectionMode ? 1113.0 : 1073.0;
            final double scale = screenWidth / tableWidth;

            final double rowHeight =
                (_rowHeightCapture > 0 && _rowHeightCapture != 86.0)
                ? _rowHeightCapture
                : (_isTableView ? (56.0 * scale) : 86.0); // FIXED scale

            final orientation = MediaQuery.of(context).orientation;
            final bool isLandscape = orientation == Orientation.landscape;

            double appBarOffset = 0;
            if (isLandscape) {
              appBarOffset = 90.0;
              if (_isTableView) appBarOffset += (80.0 * scale);
            } else {
              if (_isFocusMode) {
                appBarOffset = 0.0;
              } else {
                appBarOffset = _isAppBarCollapsed ? 100.0 : 360.0;
              }
            }

            final double target = appBarOffset + (index * rowHeight);
            final double viewportHeight =
                _scrollController.position.viewportDimension;
            final double centeredTarget =
                target - (viewportHeight / 2) + (rowHeight / 2);

            void aimAndScroll({int retries = 0}) {
              if (!mounted || !_scrollController.hasClients) {
                if (onComplete != null) onComplete();
                return;
              }

              final ctx = _highlightKey.currentContext;
              if (ctx != null) {
                Scrollable.ensureVisible(
                  ctx,
                  alignment: 0.5,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                );
                if (onComplete != null) onComplete();
                return;
              }

              if (retries < 20) {
                final currentPixels = _scrollController.position.pixels;
                // Break large jumps into chunks (max 8000 pixels) to avoid heavy frame drops
                final double jumpStep = (centeredTarget - currentPixels).clamp(
                  -8000.0,
                  8000.0,
                );

                double nextJump = currentPixels + jumpStep;
                // If we are extremely close but ctx is null, we might have under-estimated rowHeight.
                // Coax it further down gracefully.
                if (jumpStep.abs() < 50) {
                  nextJump += 200.0;
                }

                _scrollController.jumpTo(nextJump.clamp(0.0, 999999.0));

                WidgetsBinding.instance.addPostFrameCallback((_) {
                  aimAndScroll(retries: retries + 1);
                });
              } else {
                if (onComplete != null) onComplete();
              }
            }

            aimAndScroll();
          } else {
            if (onComplete != null) onComplete();
          }
        } catch (e) {
          debugPrint('ScrollToHighlight Error: $e');
          if (onComplete != null) onComplete();
        }
      });
    } else {
      if (onComplete != null) onComplete();
    }
  }

  Stream<Map<String, dynamic>> _getPartyDataStream() {
    final controller = StreamController<Map<String, dynamic>>();
    final debouncer = StreamDebouncer(milliseconds: 200);

    // Set UI to be visible immediately to avoid loading hangs
    _isReadyToShow = true;
    bool isInitialLoad = true;

    Future<void> update() async {
      Future<void> action() async {
        try {
          final data = await _fetchPartyData(
            focusOnly: false,
            windowOnly: false,
          );

          if (!controller.isClosed) {
            controller.add(data);
            if (data['transactions'] != null) {
              _currentTransactions = List<Map<String, dynamic>>.from(
                data['transactions'],
              );
            }

            if (widget.highlightTxId != null && !_initialScrollDone) {
              _initialScrollDone = true;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _scrollToHighlightedTx(_currentTransactions);
                }
              });
            }
          }
        } catch (e) {
          debugPrint('Error: $e');
        }
      }

      if (isInitialLoad) {
        isInitialLoad = false;
        action();
      } else {
        debouncer.run(action);
      }
    }

    // ⚡ Initial load only — stream updates are handled by initState subscriptions
    _streamUpdate = update;
    update();

    controller.onCancel = () {
      debouncer.dispose();
    };

    return controller.stream;
  }

  Future<void> _flagTransaction(int id) async {
    if (!_isAdmin) return;
    final dbHelper = DatabaseHelper.instance;
    // 2. Call new Options Dialog in Popup
    // This is just a note, actual call is below where PopupMenuButton is defined.
    // I need to search for PopupMenuButton in build method and update the value.

    // _partyDataFuture result might be unavailable if we don't await, but we have _partyData in State potentially?
    // Actually we can just query the DB for the single transaction to get latest 'highlighted_fields' & 'color'.
    // Or simpler: look in the current list `transactions` if available.
    // Let's query DB to be safe and persistent.

    final db = await dbHelper.database;
    if (!mounted) return;

    final List<Map<String, dynamic>> existingTxMap = await db.query(
      'transactions',
      columns: ['highlighted_fields', 'highlight_color'],
      where: 'id = ?',
      whereArgs: [id],
    );

    List<String> preSelectedFields = [];
    int? preSelectedColor;

    if (existingTxMap.isNotEmpty) {
      final row = existingTxMap.first;
      if (row['highlighted_fields'] != null &&
          row['highlighted_fields'].toString().isNotEmpty) {
        preSelectedFields = row['highlighted_fields'].toString().split(',');
      }
      preSelectedColor = row['highlight_color'] as int?;
    }

    final List<String> availableFields = [
      'Date',
      'Details',
      'CTNS',
      'Amount',
      'Rate',
      'CBM/KG',
      'CBM/KG Rate',
      'Invoice No.',
      'GST',
      'Other Expenses',
      'T.Rate',
    ];
    final Set<String> selectedFields = Set.from(preSelectedFields);

    // Default to Amber (Tint) if null
    int selectedColor = preSelectedColor ?? 0xFFFEFCE8;

    // Defined Colors: Tinted (Backgrounds) and Normal (More Visible)
    final List<Map<String, dynamic>> colorPalette = [
      // Tints (Subtle)
      {'color': const Color(0xFFFEFCE8), 'label': 'Yellow (Tint)'},
      {'color': const Color(0xFFFEF2F2), 'label': 'Red (Tint)'},
      {'color': const Color(0xFFF0FDF4), 'label': 'Green (Tint)'},
      {'color': const Color(0xFFEFF6FF), 'label': 'Blue (Tint)'},
      {'color': const Color(0xFFFAF5FF), 'label': 'Purple (Tint)'},
      // Normal (Solid/Pastel)
      {'color': Colors.amber.shade200, 'label': 'Yellow (Solid)'},
      {'color': Colors.red.shade200, 'label': 'Red (Solid)'},
      {'color': Colors.green.shade200, 'label': 'Green (Solid)'},
      {'color': Colors.blue.shade200, 'label': 'Blue (Solid)'},
      {'color': Colors.purple.shade200, 'label': 'Purple (Solid)'},
    ];

    if (!mounted) return;

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Highlight Transaction'),
          content: Container(
            width: double.maxFinite,
            constraints: const BoxConstraints(
              maxHeight: 400,
            ), // Constraint for landscape
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Select specific fields to flag:',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: availableFields.map((field) {
                      final isSelected = selectedFields.contains(field);
                      return FilterChip(
                        label: Text(field),
                        selected: isSelected,
                        onSelected: (bool selected) {
                          setState(() {
                            if (selected) {
                              selectedFields.add(field);
                            } else {
                              selectedFields.remove(field);
                            }
                          });
                        },
                        selectedColor: Color(
                          selectedColor,
                        ).withValues(alpha: 0.5),
                        checkmarkColor: Colors.black87,
                        labelStyle: TextStyle(
                          color: isSelected ? Colors.black87 : Colors.black54,
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Choose Highlight Color:',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: colorPalette.map((item) {
                        final color = item['color'] as Color;

                        // Handling Deprecated .value replacement logic properly:
                        // We just compare ARGB integer values for equality check
                        int thisColorVal = 0;
                        // Extract ARGB int from color
                        thisColorVal =
                            ((color.a * 255).toInt() << 24) |
                            ((color.r * 255).toInt() << 16) |
                            ((color.g * 255).toInt() << 8) |
                            ((color.b * 255).toInt());

                        // Fix Sign extension issue for 32-bit ints in Dart if needed, but standard comparison usually works.
                        // However, simplest way effectively is to reconstruct the Color from selectedColor and compare properties
                        // OR rely on the fact that we pre-filled `selectedColor` from a list or DB.

                        // Let's just use the entry from the palette that matches the integer value.
                        // But wait, `Color(0xFF...)` constant might have subtle diffs? No.
                        // Let's assume standard int comparison work if constructed same way.

                        final bool isSelected = (selectedColor == thisColorVal);
                        // .value is deprecated but for comparison it handles the bits.
                        // "Use .toARGB32()" from Flutter 3.27+?
                        // If not available, we use manual check.

                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              // Store as INT
                              selectedColor =
                                  ((color.a * 255).toInt() << 24) |
                                  ((color.r * 255).toInt() << 16) |
                                  ((color.g * 255).toInt() << 8) |
                                  ((color.b * 255).toInt());
                            });
                          },
                          child: Container(
                            margin: const EdgeInsets.only(right: 12),
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              border: isSelected
                                  ? Border.all(color: Colors.black, width: 2.5)
                                  : Border.all(
                                      color: Colors.grey.shade300,
                                      width: 1,
                                    ),
                              boxShadow: [
                                if (isSelected)
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.2),
                                    blurRadius: 6,
                                  ),
                              ],
                            ),
                            child: isSelected
                                ? const Icon(
                                    Icons.check,
                                    size: 24,
                                    color: Colors.black87,
                                  )
                                : null,
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Color(selectedColor),
                elevation: 2,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(
                'HIGHLIGHT',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Color(selectedColor).computeLuminance() > 0.5
                      ? Colors.black
                      : Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;

    await dbHelper.flagTransactionAsPending(
      id,
      fields: selectedFields.toList(),
      color: selectedColor,
    );

    _refreshData(); // Refresh UI immediately

    if (mounted) {
      setState(() {
        _hasChanges = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Transaction Highlighted Updated')),
      );
    }
  }

  void _deleteTransaction(int txId, {bool showSnackBar = true}) {
    if (!PermissionService.canDeleteData) return;

    String extraLogInfo = '';
    try {
      final tx = _currentTransactions.firstWhere(
        (t) =>
            (t['id'] is int ? t['id'] : int.tryParse(t['id'].toString())) ==
            txId,
      );
      final amt = tx['amount'] ?? tx['credit'] ?? tx['total_debit'] ?? '';
      final details = tx['details'] ?? '';
      extraLogInfo = ' (Amount: $amt, Details: $details)';
    } catch (_) {}

    // Immediate UI Update: Add to pending deletions
    setState(() {
      _pendingDeletions.add(txId);
    });

    if (showSnackBar) {
      _showUndoSnackBar({txId});
    }

    // Actual DB deletion after 1 seconds
    _deleteTimers[txId] = Timer(const Duration(seconds: 1), () async {
      CloudSyncService.logMemberActivity(
        'DELETE_TRANSACTION',
        'Removed transaction from $_currentPartyName$extraLogInfo',
      );
      await DatabaseHelper.instance.deleteTransaction(txId);
      if (mounted) {
        setState(() {
          _pendingDeletions.remove(txId);
          _deleteTimers.remove(txId);
          _hasChanges = true; // Mark that changes were made via delete
        });
      }
    });
  }

  void _deleteMultipleTransactions(Set<int> ids) {
    if (ids.isEmpty) return;

    setState(() {
      _pendingDeletions.addAll(ids);
    });

    _showUndoSnackBar(ids);

    // Create a SINGLE timer for the bulk operation
    // We arbitrarily register it under the first ID to be able to cancel it if UNDO is clicked.
    // However, since UNDO is intended to cancel all, we should ensure all are managed.
    final List<int> idList = ids.toList();
    final firstId = idList.first;

    _deleteTimers[firstId] = Timer(const Duration(seconds: 1), () async {
      CloudSyncService.logMemberActivity(
        'DELETE_TRANSACTION_BULK',
        'Removed ${ids.length} transactions from $_currentPartyName',
      );

      await DatabaseHelper.instance.bulkDeleteTransactionsSoft(idList);

      if (mounted) {
        setState(() {
          _pendingDeletions.removeAll(ids);
          _deleteTimers.remove(firstId);
          _hasChanges = true;
        });
      }
    });

    // Assign references of the same timer to other IDs so UNDO on any of them works.
    for (var i = 1; i < idList.length; i++) {
      _deleteTimers[idList[i]] = _deleteTimers[firstId]!;
    }
  }

  void _showUndoSnackBar(Set<int> ids) {
    if (ids.isEmpty) return;

    final label = ids.length == 1
        ? 'Transaction Deleted'
        : '${ids.length} Transactions Deleted';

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
              colors: [Color(0xFF0A192F), Color(0xFF1A237E)],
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
                      'Tap UNDO to restore.',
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
                  backgroundColor: Colors.white.withValues(alpha: 0.15),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: const Text(
                  'UNDO',
                  style: TextStyle(
                    color: Colors.amber,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editTransaction(
    Map<String, dynamic> transaction, {
    String? initialFocusField,
  }) async {
    if (!_isAdmin) return;
    final txDataForEdit = Map<String, dynamic>.from(transaction);
    txDataForEdit['party_name'] = _currentPartyName;

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddTransactionPage(
          transaction: txDataForEdit,
          initialFocusField: initialFocusField,
        ),
      ),
    );

    if (!mounted) return;

    if (result == true) {
      _refreshData();
      setState(() {
        _hasChanges = true;
      });
    }
  }

  void _enterSelectionMode(int txId) {
    setState(() {
      _isSelectionMode = true;
      _selectedIds.clear();
      _selectedIds.add(txId);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelection(int txId) {
    setState(() {
      if (_selectedIds.contains(txId)) {
        _selectedIds.remove(txId);
        if (_selectedIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedIds.add(txId);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      final allVisibleIds = _currentTransactions.map((tx) {
        final id = tx['id'];
        return (id is int) ? id : (int.tryParse(id?.toString() ?? '') ?? 0);
      }).toSet();
      if (_selectedIds.containsAll(allVisibleIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(allVisibleIds);
        _isSelectionMode = true;
      }
    });
  }

  Future<void> _handleReorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex == newIndex) return;

    final txMoved = _filteredTransactions[oldIndex];
    final txTarget = _filteredTransactions[newIndex];

    // Restrict move to same Date and same Group (Cargo vs Payment)
    if (txMoved['date'] != txTarget['date']) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot move across different dates.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final typeMoved = tD(txMoved['credit']) > 0 ? 1 : 0;
    final typeTarget = tD(txTarget['credit']) > 0 ? 1 : 0;
    if (typeMoved != typeTarget) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cannot move Cargo above Payment or vice-versa.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final int id = tI(txMoved['id']);
    final int neighborSortOrder = tI(txTarget['sort_order']);

    // If moving DOWN: sort_order should be higher than target
    // If moving UP: sort_order should be lower than target
    final int newSortOrder = (newIndex > oldIndex)
        ? neighborSortOrder + 1
        : neighborSortOrder - 1;

    setState(() {
      _hasChanges = true;
    });

    await DatabaseHelper.instance.updateTransaction(id, {
      'sort_order': newSortOrder,
      'is_synced': 0,
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    _refreshData();
  }

  // Future<void> _moveTransaction(...) - Replaced by _handleReorder for drag style

  void _deleteSelectedTransactions() {
    if (!_isAdmin) return;
    final idsToDelete = Set<int>.from(_selectedIds);
    _exitSelectionMode();
    _deleteMultipleTransactions(idsToDelete);
  }

  Future<void> _editPartyName() async {
    if (!PermissionService.canEditTransaction) return;
    final dbHelper = DatabaseHelper.instance;
    final partyId = await dbHelper.findPartyByName(_currentPartyName);
    if (partyId == null) return;
    final party = (await dbHelper.getParties()).firstWhere(
      (p) => p['id'] == partyId,
      orElse: () => {},
    );
    if (party.isEmpty) return;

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

    await showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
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
                  validator: (value) =>
                      value == null || value.trim().isEmpty ? 'Required' : null,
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
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('CANCEL'),
          ),
          ElevatedButton(
            onPressed: () async {
              if (formKey.currentState!.validate()) {
                final newName = nameController.text.trim().toUpperCase();
                final newMobile = mobileController.text.trim();
                final newEmail = emailController.text.trim();
                final newPassword = passwordController.text.trim();

                try {
                  await dbHelper.updatePartyInfo(
                    partyId,
                    name: newName,
                    mobile: newMobile,
                    email: newEmail,
                    password: newPassword,
                  );
                  CloudSyncService.logMemberActivity(
                    'UPDATE_PARTY_INFO',
                    'Updated contact/login details for party: $newName',
                  );

                  if (!mounted) return;
                  setState(() {
                    _currentPartyName = newName;
                    _hasChanges = true;
                  });
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext);
                  }
                } catch (e) {
                  if (dialogContext.mounted) {
                    ScaffoldMessenger.of(dialogContext).showSnackBar(
                      SnackBar(content: Text('Error updating info: $e')),
                    );
                  }
                }
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1A237E),
              foregroundColor: Colors.white,
            ),
            child: const Text('SAVE'),
          ),
        ],
      ),
    );
  }

  Future<void> _addNewTransaction() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddTransactionPage(partyName: _currentPartyName),
      ),
    );

    if (!mounted) return;

    if (result == true) {
      _refreshData();
      setState(() {
        _hasChanges = true;
      });
    }
  }

  Future<void> _showPdfGenerationDialog(
    List<Map<String, dynamic>> allTransactions,
  ) async {
    DateTime? startDate;
    DateTime? endDate;
    final Map<String, bool> optionalColumns = {
      'CTNS': false,
      'AMOUNT': false,
      'RATE': false,
      'T.RATE': false,
      'CBM/KG': false,
      'CBM/KG RATE': false,
      'INVOICE NO': false,
      'GST': false,
      'OTHER EXP': false,
    };

    await showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (sheetContext, setState) {
            return OrientationBuilder(
              builder: (context, orientation) {
                final isLandscape = orientation == Orientation.landscape;

                Widget buildDateSection() {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Select Date Range (Optional):',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () async {
                          DateTime firstDate = DateTime(2000);
                          DateTime lastDate = DateTime(2100);

                          if (allTransactions.isNotEmpty) {
                            DateTime minDt = DateTime.parse(
                              allTransactions.first['date'],
                            );
                            DateTime maxDt = DateTime.parse(
                              allTransactions.first['date'],
                            );

                            for (var tx in allTransactions) {
                              if (tx['date'] != null) {
                                final dt = DateTime.parse(tx['date']);
                                if (dt.isBefore(minDt)) minDt = dt;
                                if (dt.isAfter(maxDt)) maxDt = dt;
                              }
                            }
                            firstDate = minDt;
                            lastDate = maxDt;
                          }

                          final picked = await showDateRangePicker(
                            context: sheetContext,
                            firstDate: firstDate,
                            lastDate: lastDate,
                            initialDateRange:
                                startDate != null && endDate != null
                                ? DateTimeRange(
                                    start: startDate!,
                                    end: endDate!,
                                  )
                                : null,
                          );
                          if (!sheetContext.mounted) return;
                          if (picked != null) {
                            setState(() {
                              startDate = picked.start;
                              endDate = picked.end;
                            });
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(color: Colors.grey.shade400),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text(
                                  startDate != null && endDate != null
                                      ? '${DateFormat('dd/MM/yyyy').format(startDate!)} - ${DateFormat('dd/MM/yyyy').format(endDate!)}'
                                      : 'Select Dates',
                                  style: TextStyle(
                                    color: startDate != null
                                        ? Colors.black
                                        : Colors.grey.shade600,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const Icon(
                                Icons.calendar_today_rounded,
                                size: 20,
                                color: Colors.blueAccent,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (startDate != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () {
                                setState(() {
                                  startDate = null;
                                  endDate = null;
                                });
                              },
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(50, 30),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text(
                                'Clear Dates',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.red,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                }

                Widget buildColumnsSection() {
                  // Check if all are selected
                  final bool areAllSelected = optionalColumns.values.every(
                    (v) => v,
                  );

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Select Columns:',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        title: const Text(
                          'Select All',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        value: areAllSelected,
                        onChanged: (bool? value) {
                          setState(() {
                            final newValue = value ?? false;
                            for (var key in optionalColumns.keys) {
                              optionalColumns[key] = newValue;
                            }
                          });
                        },
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: Colors.blueAccent,
                        checkboxShape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const Divider(height: 1),
                      ...optionalColumns.keys.map((key) {
                        return CheckboxListTile(
                          title: Text(key),
                          value: optionalColumns[key],
                          onChanged: (bool? value) {
                            setState(() {
                              optionalColumns[key] = value ?? false;
                            });
                          },
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                        );
                      }),
                    ],
                  );
                }

                Widget content;
                if (isLandscape) {
                  content = Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 4, child: buildDateSection()),
                      const VerticalDivider(
                        width: 32,
                        thickness: 1,
                        color: Colors.grey,
                      ),
                      Expanded(flex: 5, child: buildColumnsSection()),
                    ],
                  );
                } else {
                  content = Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildDateSection(),
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 8),
                      buildColumnsSection(),
                    ],
                  );
                }

                return AlertDialog(
                  title: const Text('Generate Report'),
                  content: Container(
                    width: isLandscape
                        ? 600
                        : null, // Wider dialog in landscape
                    constraints: const BoxConstraints(maxHeight: 500),
                    child: SingleChildScrollView(child: content),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('CANCEL'),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _generatePdf(
                          allTransactions,
                          startDate,
                          endDate,
                          optionalColumns,
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0A192F),
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('GENERATE PDF REPORT'),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _generateExcel(
                          allTransactions,
                          startDate,
                          endDate,
                          optionalColumns,
                        );
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green.shade800,
                        foregroundColor: Colors.white,
                      ),
                      child: const Text('GENERATE EXCEL REPORT'),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  void _showOemOptions(List<Map<String, dynamic>> allTransactions) {
    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Select Report Type'),
        children: [
          SimpleDialogOption(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: const Text(
              '1. Single Order (Default)',
              style: TextStyle(fontSize: 16),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _showOemDateSelection(allTransactions);
            },
          ),
          SimpleDialogOption(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: const Text(
              '2. Bulk Purchase Report',
              style: TextStyle(fontSize: 16),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _generateBulkOemReport(allTransactions);
            },
          ),
          SimpleDialogOption(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
            child: const Text(
              '3. Full Statement',
              style: TextStyle(fontSize: 16),
            ),
            onPressed: () {
              Navigator.pop(ctx);
              _generateFullStatement(allTransactions);
            },
          ),
        ],
      ),
    );
  }

  void _showOemDateSelection(List<Map<String, dynamic>> allTransactions) async {
    // Get unique dates
    final Set<String> datesSet = {};
    for (var tx in allTransactions) {
      if (tx['date'] != null) {
        final debitVal = tD(tx['total_debit']);
        final amtVal = tD(tx['amount']);
        final cbmKgVal = tD(tx['cbm_kg']);
        final otherExpVal = tD(tx['other_expenses']);
        final gstVal = tD(tx['gst']);

        if (debitVal > 0 ||
            amtVal > 0 ||
            cbmKgVal > 0 ||
            otherExpVal > 0 ||
            gstVal > 0) {
          datesSet.add(tx['date'].toString().split('T')[0]);
        }
      }
    }
    final List<String> uniqueDates = datesSet.toList()
      ..sort((a, b) => b.compareTo(a)); // Descending

    if (uniqueDates.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No transactions available for OEM.')),
      );
      return;
    }

    if (!mounted) return;

    final String? selectedDate = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) {
        return Container(
          height: MediaQuery.of(context).size.height * 0.75,
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF0A192F), // Deep Navy
                Color(0xFF1E3A8A), // Blue
                Color(0xFF0A192F),
              ],
            ),
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(30),
              topRight: Radius.circular(30),
            ),
          ),
          child: Column(
            children: [
              // Handle Bar
              Container(
                margin: const EdgeInsets.symmetric(vertical: 12),
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(10),
                ),
              ),

              // Header
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.indigo.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.calendar_month_rounded,
                        color: Colors.indigoAccent,
                      ),
                    ),
                    const SizedBox(width: 16),
                    const Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Select Date',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.5,
                          ),
                        ),
                        Text(
                          'Available Transactions',
                          style: TextStyle(color: Colors.white60, fontSize: 12),
                        ),
                      ],
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white60,
                      ),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
              ),

              const Divider(color: Colors.white12, thickness: 1),

              // Date List
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: uniqueDates.length,
                  itemBuilder: (context, index) {
                    final dateStr = uniqueDates[index];
                    final date = DateTime.parse(dateStr);
                    final day = DateFormat('dd').format(date);
                    final monthYear = DateFormat('MMM yyyy').format(date);
                    final dayName = DateFormat('EEEE').format(date);

                    final count = allTransactions
                        .where(
                          (tx) =>
                              tx['date']?.toString().startsWith(dateStr) ==
                              true,
                        )
                        .length;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => Navigator.pop(context, dateStr),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.05),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: Colors.white.withOpacity(0.1),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withOpacity(0.2),
                                  blurRadius: 10,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 50,
                                  height: 50,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Colors.indigoAccent,
                                        Colors.blueAccent,
                                      ],
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                    ),
                                    borderRadius: BorderRadius.circular(15),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.blueAccent.withOpacity(
                                          0.3,
                                        ),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Center(
                                    child: Text(
                                      day,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        monthYear.toUpperCase(),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.0,
                                        ),
                                      ),
                                      Text(
                                        dayName,
                                        style: const TextStyle(
                                          color: Colors.white60,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.indigoAccent.withOpacity(
                                      0.15,
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: Colors.indigoAccent.withOpacity(
                                        0.3,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.receipt_long_rounded,
                                        size: 14,
                                        color: Colors.indigoAccent,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '$count',
                                        style: const TextStyle(
                                          color: Colors.indigoAccent,
                                          fontWeight: FontWeight.w900,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                const Icon(
                                  Icons.arrow_forward_ios_rounded,
                                  size: 16,
                                  color: Colors.white24,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );

    if (selectedDate != null) {
      final dayTransactions = allTransactions
          .where(
            (tx) => tx['date']?.toString().startsWith(selectedDate) == true,
          )
          .toList();
      final bool hasDebit = dayTransactions.any(
        (tx) => (tx['total_debit'] as num?)?.toDouble() != 0,
      );

      if (!hasDebit && dayTransactions.isNotEmpty) {
        if (!mounted) return;
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Warning'),
            content: const Text('It is an credit transaction date.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
        return;
      }

      final reportData = _generateOemData(
        allTransactions,
        selectedDate,
        stopAtDifferentDate: true,
      );
      if (reportData != null) {
        _showOemResultDialog([reportData]);
      }
    }
  }

  void _generateBulkOemReport(List<Map<String, dynamic>> allTransactions) {
    // 1. Identify all dates with debits (potential orders)
    final Set<String> debitDatesSet = {};
    for (var tx in allTransactions) {
      final debitVal = tD(tx['total_debit']);
      if (debitVal > 0) {
        // Only debits invoke a new "Order"
        final dateStr = tx['date']?.toString().split('T')[0];
        if (dateStr != null) {
          debitDatesSet.add(dateStr);
        }
      }
    }
    // Sort Ascending or Descending? Report usually reads old to new? Or user preference?
    // "Next purchase hone pe next page" -> Implies sequence.
    // Let's go Chronological (Oldest First) or Reverse?
    // "View OEM" usually shows detail. If printing bulk, probably want oldest first?
    // User request: "first date se last date tak line me ana chaiye" -> Ascending.
    final List<String> sortedDates = debitDatesSet.toList()
      ..sort((a, b) => a.compareTo(b));

    final List<OemReportData> reports = [];
    for (var dateStr in sortedDates) {
      final report = _generateOemData(
        allTransactions,
        dateStr,
        stopAtDifferentDate: true,
      );
      if (report != null && report.rows.any((r) => !r.isOpeningBalance)) {
        // exclude empty reports
        reports.add(report);
      }
    }

    if (reports.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No purchase records found.')),
      );
      return;
    }

    _showOemResultDialog(reports);
  }

  void _generateFullStatement(List<Map<String, dynamic>> allTransactions) {
    if (allTransactions.isEmpty) return;

    // Start from the very first transaction's date? Or just process everything?
    // We need a start date to calculate opening balance properly if we were filtering.
    // But here we want EVERYTHING.
    // So Opening Balance is 0 (assuming we have full history).

    // Actually, let's find the earliest date in the list.
    // List is usually sorted desc?
    // We should process chronologically for the statement logic if we want "stopAtDifferentDate: false" to make sense line by line?
    // But `_generateOemData` logic iterates `startIndex` to end.

    // If we want "Full Statement", we essentially want to start from index (length -1) to 0 ??
    // NO, `allTransactions` passed here is usually sorted Newest to Oldest in UI?
    // Let's check `_fetchPartyData`. `dbHelper.getTransactionsForParty` usually returns DESC.
    // So `allTransactions[0]` is the NEWEST.
    // `_generateOemData` logic: `startIndex` is where `date >= selectedDate`.
    // And then it iterates `i = startIndex; i < length`.
    // Wait, if list is DESC (Newest First), and we iterate `i++`, we are going OLDER.
    // That seems wrong for a report. OEM report usually reads Top->Down as Earliest->Latest?
    // Let's check `_generateOemReport` original logic.
    // It iterates `i = startIndex; i < length`.
    // If list is DESC, it goes backwards in time?
    // That would be weird for a statement.
    // Let's verify `getTransactionsForParty` order. usually `ORDER BY date DESC`.
    // So `allTransactions` is DESC (Newest at top).
    // The original loop: `for (int i = startIndex; i < allTransactions.length; i++)`.
    // This goes from Selected Date (Newest) -> Older -> Older.
    // So it prints the "Order" inverted? Or is "View OEM" showing the transaction details for a specific date, which are usually grouped?
    // Only if multiple transactions on SAME date.

    // However, for a "Full Statement", we definitely want Chronological (Oldest -> Newest).
    // Steps:
    // 1. Sort transactions ASC (Oldest First).
    // 2. Call generation logic.
    // But `_generateOemData` assumes we seek a start date.

    // Let's create a specific `_generateFullStatementData`.

    final sortedTxs = List<Map<String, dynamic>>.from(allTransactions);
    sortedTxs.sort(
      (a, b) => (a['date'] ?? '').compareTo(b['date'] ?? ''),
    ); // Oldest First

    final rows = _generateRowsFromList(sortedTxs, 0); // OpenBal 0

    // Add Opening Balance Row at Top?

    // Actually, if we have the full history, init balance is 0.
    // If user deleted transactions, it might not be 0.
    // `_fetchPartyData` computes running balance.

    final fullReport = OemReportData(reportDate: 'Full Statement', rows: rows);

    _showOemResultDialog([fullReport]);
  }

  // Helper to generate ONE report section (Default behavior)
  OemReportData? _generateOemData(
    List<Map<String, dynamic>> allTransactions,
    String selectedDateStr, {
    required bool stopAtDifferentDate,
  }) {
    final selectedDate = DateTime.parse(selectedDateStr);
    final displayDate = DateFormat('dd-MM-yyyy').format(selectedDate);
    final List<OemRow> oemRows = [];

    // 1. Opening Balance (Sum of all tx BEFORE selected date)
    // Note: allTransactions is likely DESC.
    double openingBalance = 0;
    for (var tx in allTransactions) {
      final txDateStr = tx['date']?.toString().split('T')[0];
      if (txDateStr == null) continue;
      final txDate = DateTime.parse(txDateStr);
      // If txDate < selectedDate, add to opening balance
      if (txDate.isBefore(selectedDate)) {
        openingBalance += tD(tx['total_debit']) - tD(tx['credit']);
      }
    }

    oemRows.add(
      OemRow(
        date: displayDate,
        details: 'Opening Balance',
        parts: [
          OemPart(total: formatAmountDisplay(openingBalance), isBold: true),
        ],
        isOpeningBalance: true,
      ),
    );

    // 2. Filter transactions for this report
    // If stopAtDifferentDate is true, we only want transactions ON selectedDate (and contiguous debits?)
    // Original logic: Find startIndex where date >= selectedDate (in DESC list, this is the "Newest" occurrence of that date?? No.)
    // `date >= selectedDate`: If list is [Jan 5, Jan 4, Jan 3] and selected is Jan 4.
    // Jan 5 >= Jan 4 (True). Jan 4 >= Jan 4 (True). Jan 3 (False).
    // `indexWhere` returns FIRST match. So Index 0 (Jan 5).
    // Then loop from Jan 5 down to Jan 4...
    // This implies the original logic PROCESSED NEWER TRANSACTIONS FIRST??
    // That seems wrong for a printed report.
    // BUT, if `stopAtDifferentDate` checks `if (txDateStr != selectedDateStr) break;`
    // If we start at Jan 5 (diff date), we break immediately?
    // So `startIndex` finding logic in original code:
    // `txDateStr.compareTo(selectedDateStr) >= 0`
    // If selected is Jan 4.
    // Jan 5 >= Jan 4. Match.
    // Loop starts at Jan 5. `txDateStr (Jan 5) != selectedDateStr (Jan 4)`. Break.
    // Result: Empty report?
    // THIS SUGGESTS `allTransactions` MIGHT BE ASCENDING?
    // Let's check `_fetchPartyData` -> `dbHelper.getTransactionsForParty`.
    // Usually DB returns insertion order or by Date.
    // If it is ASC (Oldest First): [Jan 3, Jan 4, Jan 5].
    // Selected Jan 4.
    // Jan 3 >= Jan 4? False.
    // Jan 4 >= Jan 4? True. Start Index = 1.
    // Loop:
    // i=1 (Jan 4). Match date. Add.
    // i=2 (Jan 5). Diff date. Break.
    // This works for ASC!
    // So `allTransactions` MUST be ASCENDING for original logic to work.
    // I will assume ASCENDING.

    // So for "Bulk", if we iterate dates [Jan 3, Jan 4], we can reuse this logic.

    final int startIndex = allTransactions.indexWhere((tx) {
      final txDateStr = tx['date']?.toString().split('T')[0];
      return txDateStr != null && txDateStr.compareTo(selectedDateStr) >= 0;
    });

    if (startIndex == -1) return null;

    final List<Map<String, dynamic>> targetTxs = [];
    for (int i = startIndex; i < allTransactions.length; i++) {
      final tx = allTransactions[i];
      final txDateStr = tx['date']?.toString().split('T')[0];
      // Condition to stop
      // 1. Different Date (if strictly single day)
      // 2. Or if debit/credit pattern breaks?
      // Original logic: `if (hasDebitContent && txDateStr != selectedDateStr) break;`
      // This implies: We collect everything for `selectedDateStr`.
      // We continue collecting for subsequent dates UNTIL we hit a DEBIT on a different date?
      // ie. We collect Jan 4 Debits... then Jan 4 Credits... Then Jan 5 Credits...
      // But if Jan 5 has a DEBIT, we stop.
      // This effectively groups "One Purchase + subsequent payments" into one report?

      // I will copy the row generation logic here.
      final debitVal = tD(tx['total_debit']);
      final amtVal = tD(tx['amount']);
      final cbmKgVal = tD(tx['cbm_kg']);
      final otherExpVal = tD(tx['other_expenses']);
      final gstVal = tD(tx['gst']);
      final hasDebitContent =
          debitVal > 0 ||
          amtVal > 0 ||
          cbmKgVal > 0 ||
          otherExpVal > 0 ||
          gstVal > 0;

      if (stopAtDifferentDate &&
          hasDebitContent &&
          txDateStr != selectedDateStr) {
        break;
      }
      targetTxs.add(tx);
    }

    final generatedRows = _generateRowsFromList(
      targetTxs,
      0,
    ); // balance handled externally
    oemRows.addAll(generatedRows);

    return OemReportData(reportDate: displayDate, rows: oemRows);
  }

  List<OemRow> _generateRowsFromList(
    List<Map<String, dynamic>> txs,
    double startingBalance,
  ) {
    final List<OemRow> rows = [];
    // Note: calculated balance not used in rows currently, just amounts.

    for (var tx in txs) {
      final creditVal = tD(tx['credit']);
      final ctns = tx['ctns']?.toString() ?? '';
      final amountVal = tD(tx['amount']);
      final rateVal = tD(tx['rate']);
      final tRateVal = tD(tx['t_rate']);
      final cbmKgVal = tD(tx['cbm_kg']);
      final cbmRateVal = tD(tx['cbm_rate']);
      final otherExpVal = tD(tx['other_expenses']);
      final invoiceNo = tx['invoice_no']?.toString() ?? '';
      final gstVal = tD(tx['gst']);

      String txDetails = tx['details']?.toString() ?? '';

      String bracketedContent = '';
      final bracketRegex = RegExp(r'\[(.*?)\]');
      final matches = bracketRegex.allMatches(txDetails);
      for (final match in matches) {
        bracketedContent += ' ${match.group(0)}';
        txDetails = txDetails.replaceFirst(match.group(0)!, '');
      }
      txDetails = txDetails.trim().replaceAll(RegExp(r'\s+'), ' ');
      bracketedContent = bracketedContent.trim();

      DateTime? txDateRaw;
      final String dateStr = tx['date'].toString();
      try {
        txDateRaw = DateTime.parse(dateStr);
      } catch (_) {
        try {
          final parts = dateStr.split('-');
          if (parts.length == 3) {
            if (parts[0].length == 4) {
              txDateRaw = DateTime(
                int.parse(parts[0]),
                int.parse(parts[1]),
                int.parse(parts[2].substring(0, 2)),
              );
            } else {
              txDateRaw = DateTime(
                int.parse(parts[2].substring(0, 4)),
                int.parse(parts[1]),
                int.parse(parts[0]),
              );
            }
          }
        } catch (_) {}
      }
      final txDisplayDate = txDateRaw != null
          ? DateFormat('dd-MM-yyyy').format(txDateRaw)
          : dateStr;

      final List<OemPart> parts = [];

      if (amountVal != 0 || rateVal != 0 || tRateVal != 0) {
        final double computedTotal =
            amountVal * (tRateVal != 0 ? tRateVal : rateVal);
        parts.add(
          OemPart(
            amount: amountVal != 0 ? formatAmountDisplay(amountVal) : '',
            rate: rateVal != 0 ? formatAmountDisplay(rateVal) : '',
            tRate: tRateVal != 0 ? formatAmountDisplay(tRateVal) : '',
            total: computedTotal != 0 ? formatAmountDisplay(computedTotal) : '',
          ),
        );
      }

      if (cbmKgVal != 0 || cbmRateVal != 0) {
        parts.add(
          OemPart(
            amount: cbmKgVal != 0 ? formatAmountDisplay(cbmKgVal) : '',
            rate: cbmRateVal != 0 ? formatAmountDisplay(cbmRateVal) : '',
            unit: cbmRateVal >= 50 ? 'cbm' : 'kg/pcs/mtr',
            total: formatAmountDisplay(cbmKgVal * cbmRateVal),
          ),
        );
      }

      if (otherExpVal != 0) {
        parts.add(
          OemPart(total: formatAmountDisplay(otherExpVal), isOtherExp: true),
        );
      }

      if (invoiceNo.isNotEmpty || gstVal != 0) {
        String gstDetails = invoiceNo.isNotEmpty
            ? 'GST Bill No.$invoiceNo'
            : '';
        if (invoiceNo.isNotEmpty && bracketedContent.isNotEmpty) {
          gstDetails += ' $bracketedContent';
        } else if (invoiceNo.isEmpty && bracketedContent.isNotEmpty) {
          txDetails = '$txDetails $bracketedContent'.trim();
        }

        parts.add(
          OemPart(
            details: gstDetails,
            total: gstVal != 0 ? formatAmountDisplay(gstVal) : '',
            isGst: true,
          ),
        );
      } else if (bracketedContent.isNotEmpty) {
        txDetails = '$txDetails $bracketedContent'.trim();
      }

      if (parts.isEmpty && creditVal != 0) {
        parts.add(OemPart(total: formatAmountDisplay(-creditVal)));
      }

      if (parts.isNotEmpty) {
        rows.add(
          OemRow(
            date: txDisplayDate,
            details: txDetails.isNotEmpty
                ? txDetails
                : (creditVal != 0 ? 'Payment' : ''),
            ctns: ctns,
            parts: parts,
          ),
        );
      }
    }
    return rows;
  }

  void _showOemResultDialog(List<OemReportData> reports) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('OEM Report Output'),
          content: const Text('How would you like to export the report?'),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => OemReportPdfPage(
                      partyName: _currentPartyName,
                      reports: reports,
                    ),
                  ),
                );
              },
              child: const Text('VIEW PDF'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                // For Excel, we currently only support single list of rows effectively or we concatenate?
                // _generateOemExcel expects List<OemRow>.
                // We can flatten the reports into one list for Excel.
                _generateOemExcel(reports);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade800,
                foregroundColor: Colors.white,
              ),
              child: const Text('EXPORT TO EXCEL'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _generateOemExcel(List<OemReportData> reports) async {
    // Create Workbook
    final xlsio.Workbook workbook = xlsio.Workbook();

    // --- STYLES (Global for workbook) ---
    final xlsio.Style headerStyle = workbook.styles.add('oemFinalHeader');
    headerStyle.bold = true;
    headerStyle.backColor = '#E0E0E0'; // Light Grey (Classic Header)
    headerStyle.fontColor = '#000000'; // Black Text
    headerStyle.hAlign = xlsio.HAlignType.center;
    headerStyle.vAlign = xlsio.VAlignType.center;
    headerStyle.fontSize = 11;
    headerStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    headerStyle.borders.all.color = '#000000'; // Black borders for classic look

    final xlsio.Style dataCenterStyle = workbook.styles.add('oemDataCenter');
    dataCenterStyle.vAlign = xlsio.VAlignType.center;
    dataCenterStyle.hAlign = xlsio.HAlignType.center;
    dataCenterStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    dataCenterStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style numericStyle = workbook.styles.add('oemNumericRight');
    numericStyle.vAlign = xlsio.VAlignType.center;
    numericStyle.hAlign = xlsio.HAlignType.right;
    numericStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    numericStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style detailsStyle = workbook.styles.add('oemDetailsWrap');
    detailsStyle.vAlign = xlsio.VAlignType.center;
    detailsStyle.hAlign = xlsio.HAlignType.center;
    detailsStyle.bold = true;
    detailsStyle.wrapText = true;
    detailsStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    detailsStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style numericCenterStyle = workbook.styles.add(
      'oemNumericCenter',
    );
    numericCenterStyle.vAlign = xlsio.VAlignType.center;
    numericCenterStyle.hAlign = xlsio.HAlignType.center;
    numericCenterStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    numericCenterStyle.borders.all.color = '#CBD5E1';

    // Zebra Variants
    final xlsio.Style zebraCenterStyle = workbook.styles.add('oemZebraCenter');
    zebraCenterStyle.backColor = '#F8FAFC'; // Subtle Zebra
    zebraCenterStyle.vAlign = xlsio.VAlignType.center;
    zebraCenterStyle.hAlign = xlsio.HAlignType.center;
    zebraCenterStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    zebraCenterStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style zebraNumericStyle = workbook.styles.add(
      'oemZebraNumeric',
    );
    zebraNumericStyle.backColor = '#F8FAFC';
    zebraNumericStyle.vAlign = xlsio.VAlignType.center;
    zebraNumericStyle.hAlign = xlsio.HAlignType.right;
    zebraNumericStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    zebraNumericStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style zebraDetailsStyle = workbook.styles.add(
      'oemZebraDetails',
    );
    zebraDetailsStyle.backColor =
        '#FFFFFF'; // Force White Background as requested
    zebraDetailsStyle.fontColor = '#000000'; // Force Black Text
    zebraDetailsStyle.vAlign = xlsio.VAlignType.center;
    zebraDetailsStyle.hAlign = xlsio.HAlignType.center;
    zebraDetailsStyle.bold = true;
    zebraDetailsStyle.wrapText = true;
    zebraDetailsStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    zebraDetailsStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style zebraNumericCenterStyle = workbook.styles.add(
      'oemZebraNumericCenter',
    );
    zebraNumericCenterStyle.backColor = '#F8FAFC';
    zebraNumericCenterStyle.vAlign = xlsio.VAlignType.center;
    zebraNumericCenterStyle.hAlign = xlsio.HAlignType.center;
    zebraNumericCenterStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    zebraNumericCenterStyle.borders.all.color = '#CBD5E1';

    // Red Variants
    final xlsio.Style redNumStyle = workbook.styles.add('oemRedNum');
    redNumStyle.vAlign = xlsio.VAlignType.center;
    redNumStyle.hAlign = xlsio.HAlignType.right;
    redNumStyle.fontColor = '#FF0000';
    redNumStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    redNumStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style redNumCenterStyle = workbook.styles.add(
      'oemRedNumCenter',
    );
    redNumCenterStyle.vAlign = xlsio.VAlignType.center;
    redNumCenterStyle.hAlign = xlsio.HAlignType.center;
    redNumCenterStyle.fontColor = '#FF0000';
    redNumCenterStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    redNumCenterStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style redZebraNumStyle = workbook.styles.add('oemRedZebraNum');
    redZebraNumStyle.backColor = '#F8FAFC';
    redZebraNumStyle.vAlign = xlsio.VAlignType.center;
    redZebraNumStyle.hAlign = xlsio.HAlignType.right;
    redZebraNumStyle.fontColor = '#FF0000';
    redZebraNumStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    redZebraNumStyle.borders.all.color = '#CBD5E1';

    final xlsio.Style redZebraNumCenterStyle = workbook.styles.add(
      'oemRedZebraNumCenter',
    );
    redZebraNumCenterStyle.backColor = '#F8FAFC';
    redZebraNumCenterStyle.vAlign = xlsio.VAlignType.center;
    redZebraNumCenterStyle.hAlign = xlsio.HAlignType.center;
    redZebraNumCenterStyle.fontColor = '#FF0000';
    redZebraNumCenterStyle.borders.all.lineStyle = xlsio.LineStyle.thin;
    redZebraNumCenterStyle.borders.all.color = '#CBD5E1';

    // Headers List
    final List<String> headers = [
      'DATE',
      'DETAILS',
      'CTNS',
      'AMOUNT',
      'RATE',
      'T.RATE',
      'TOTAL',
    ];

    // Loop through reports and create sheets
    for (int rIndex = 0; rIndex < reports.length; rIndex++) {
      final report = reports[rIndex];
      final xlsio.Worksheet sheet = (rIndex == 0)
          ? workbook.worksheets[0]
          : workbook.worksheets.add();

      // Ensure unique valid name
      String sheetName = report.reportDate.replaceAll('/', '-');
      // Adding index suffix to handle duplicates if specific dates repeat or string collision
      if (workbook.worksheets.innerList.any(
        (s) => s != sheet && s.name == sheetName,
      )) {
        sheetName = '$sheetName-${rIndex + 1}';
      }
      try {
        sheet.name = sheetName;
      } catch (_) {
        sheet.name = 'Sheet${rIndex + 1}';
      }

      // --- TOP HEADER BLOCK MOVED TO BOTTOM TO PREVENT AUTO-FIT DISTORTION ---
      // (See below after sizing)

      // --- TABLE HEADERS (Row 5) ---
      for (int i = 0; i < headers.length; i++) {
        final xlsio.Range range = sheet.getRangeByIndex(5, i + 1);
        range.setText(headers[i]);
        range.cellStyle = headerStyle;
      }

      // --- DATA ROWS ---
      double gTotal = 0;
      int currentRowIndex = 6;
      final oemRows = report.rows;

      for (int i = 0; i < oemRows.length; i++) {
        final row = oemRows[i];
        final bool isZebra = i % 2 != 0;
        final int startRow = currentRowIndex;

        // Identify parts to merge (non-GST parts)
        int nonGstCount = 0;
        for (var part in row.parts) {
          if (!part.isGst) {
            nonGstCount++;
          } else {
            break;
          }
        }

        // Apply Merges for non-GST block if more than 1 part
        if (nonGstCount > 1) {
          sheet
              .getRangeByIndex(startRow, 2, startRow + nonGstCount - 1, 2)
              .merge();
        }

        for (int j = 0; j < row.parts.length; j++) {
          final part = row.parts[j];
          final int pRow = currentRowIndex;

          final curCenter = isZebra ? zebraCenterStyle : dataCenterStyle;
          final curNum = isZebra ? zebraNumericStyle : numericStyle;
          final curDet = isZebra ? zebraDetailsStyle : detailsStyle;

          // 1. Date
          final c1 = sheet.getRangeByIndex(pRow, 1);
          c1.setText(j == 0 ? row.date : '"');
          c1.cellStyle = curCenter;

          // 2. Details
          final c2 = sheet.getRangeByIndex(pRow, 2);
          if (part.isGst) {
            String finalDetails = part.details;
            finalDetails = finalDetails.replaceAllMapped(
              RegExp(r'\s*(\[.*?\])'),
              (match) => '\n${match.group(1)}',
            );
            c2.setText(finalDetails);
          } else if (j == 0) {
            String finalDetails = row.details;
            // Apply bracket wrapping to main details too
            finalDetails = finalDetails.replaceAllMapped(
              RegExp(r'\s*(\[.*?\])'),
              (match) => '\n${match.group(1)}',
            );
            c2.setText(finalDetails);
          }
          c2.cellStyle = curDet;

          // 3. CTNS
          final c3 = sheet.getRangeByIndex(pRow, 3);
          c3.setText(j == 0 ? row.ctns : '"');
          c3.cellStyle = curCenter;

          // 4-6. Numeric
          final vals = [part.amount, part.rate, part.tRate];
          final curNumCenter = isZebra
              ? zebraNumericCenterStyle
              : numericCenterStyle;
          for (int k = 0; k < 3; k++) {
            final c = sheet.getRangeByIndex(pRow, k + 4);
            if (vals[k].isNotEmpty) {
              final double dVal = double.tryParse(vals[k]) ?? 0;
              c.setNumber(dVal);
              c.numberFormat = '0.00';
              if (dVal < 0) {
                c.cellStyle = isZebra
                    ? redZebraNumCenterStyle
                    : redNumCenterStyle;
              } else {
                c.cellStyle = curNumCenter;
              }
            } else {
              c.cellStyle = curNumCenter;
            }
          }

          // 7. Total
          final c7 = sheet.getRangeByIndex(pRow, 7);
          if (part.total.isNotEmpty) {
            final val = double.tryParse(part.total) ?? 0;
            c7.setNumber(val);
            c7.numberFormat = '0.00';
            if (val < 0) {
              c7.cellStyle = isZebra ? redZebraNumStyle : redNumStyle;
            } else {
              c7.cellStyle = curNum;
            }
            c7.cellStyle.bold = true;
            gTotal += val;
          } else {
            c7.cellStyle = curNum;
          }
          currentRowIndex++;
        }
      }

      // --- FOOTER BLOCK ---
      currentRowIndex++;
      // --- FOOTER MOVED TO BOTTOM ---
      // (See below after sizing)

      // --- SIZING ---
      // 1. COLUMNS: Auto-fit all columns (Date, Details, Ctns, Amount, Rate, T.Rate, Total)
      // based on their content (Rows 5 to Bottom)
      // 1. COLUMNS: Auto-fit all columns (Date, Details, Ctns, Amount, Rate, T.Rate, Total)
      // based on their content (Rows 5 to Bottom)
      final xlsio.Range allCols = sheet.getRangeByIndex(
        5,
        1,
        currentRowIndex,
        7,
      );
      allCols.autoFitColumns();

      // FIX details column width to ~15 chars and enable wrapping
      // "detail colunm should not be wraped till 15 letters only after 15 letters it should wrap"
      // Setting width to 18 (approx 15 chars + margin)
      final xlsio.Range detailsCol = sheet.getRangeByIndex(
        5,
        2,
        currentRowIndex,
        2,
      );
      sheet.getRangeByIndex(1, 2).columnWidth = 20;
      detailsCol.cellStyle.wrapText = true;

      // 2. ROWS: Auto-fit EVERY row from 1 to End
      // Strict auto-fit as requested: No minimum height padding, just fit content exactly.
      for (int i = 1; i <= currentRowIndex; i++) {
        sheet.autoFitRow(i);
      }

      // --- GENERATE FOOTER (CLOSING BALANCE) AT THE END ---
      // Moved here so the merged "A-F" cell doesn't affect column auto-fitting.
      final gLabel = sheet.getRangeByIndex(
        currentRowIndex,
        1,
        currentRowIndex,
        6,
      );
      gLabel.merge();
      gLabel.setText('CLOSING BALANCE');
      gLabel.cellStyle.bold = true;
      gLabel.cellStyle.fontSize = 16;
      gLabel.cellStyle.fontColor = '#DC2626';
      gLabel.cellStyle.hAlign = xlsio.HAlignType.center;
      gLabel.cellStyle.vAlign = xlsio.VAlignType.center;

      final gValue = sheet.getRangeByIndex(currentRowIndex, 7);
      gValue.setNumber(gTotal);
      gValue.numberFormat = '#,##0.00';
      gValue.cellStyle.bold = true;
      gValue.cellStyle.fontSize = 14;
      gValue.cellStyle.fontColor = gTotal < 0 ? '#DC2626' : '#000000';
      gValue.cellStyle.hAlign = xlsio.HAlignType.right;
      gValue.cellStyle.vAlign = xlsio.VAlignType.center;
      gValue.cellStyle.borders.bottom.lineStyle = xlsio.LineStyle.double;

      // Ensure Total Column expands if Closing Balance is wide so it doesn't show #####
      sheet.autoFitColumn(7);

      // --- GENERATE HEADERS AT THE END ---
      // Writing Title/Subtitle AFTER Auto-Fit ensures columns are sized STRICTLY to data
      // and not stretched by the merged title cells.

      // 1. Party Name
      // Merged till Total Column (A1:G1) as requested.
      final xlsio.Range titleRange = sheet.getRangeByName('A1:G1');
      titleRange.merge();
      titleRange.setText(_currentPartyName.toUpperCase());
      titleRange.cellStyle.fontSize = 18;
      titleRange.cellStyle.bold = true;
      titleRange.cellStyle.fontColor = '#1E3A8A';
      titleRange.cellStyle.hAlign = xlsio.HAlignType.center;
      titleRange.cellStyle.vAlign = xlsio.VAlignType.center;

      // 2. Subtitle
      final xlsio.Range subtitleRange = sheet.getRangeByName('A2:G2');
      subtitleRange.merge();
      subtitleRange.setText('ORDER & ESTIMATE MEMO');
      subtitleRange.cellStyle.fontSize = 14;
      subtitleRange.cellStyle.bold = true;
      subtitleRange.cellStyle.fontColor = '#64748B';
      subtitleRange.cellStyle.hAlign = xlsio.HAlignType.center;
      subtitleRange.cellStyle.vAlign = xlsio.VAlignType.center;

      // 3. Date
      final xlsio.Range dateRange = sheet.getRangeByName('A3:G3');
      dateRange.merge();
      dateRange.setText('Date: ${report.reportDate}');
      dateRange.cellStyle.hAlign = xlsio.HAlignType.center;
      dateRange.cellStyle.vAlign = xlsio.VAlignType.center;

      // Auto-fit Header Rows after content is set
      sheet.autoFitRow(1);
      sheet.autoFitRow(2);
      sheet.autoFitRow(3);
    } // End Report Loop

    // Save and Open Locally
    final List<int> bytes = workbook.saveAsStream();
    workbook.dispose();

    if (bytes.isNotEmpty) {
      final directory = await getTemporaryDirectory();
      final fileName =
          '${_currentPartyName}_OEM_${DateFormat('ddMMyyyy_HHmmss').format(DateTime.now())}.xlsx';
      final filePath = '${directory.path}/$fileName';
      final file = File(filePath);
      await file.writeAsBytes(bytes);
      await OpenFilex.open(filePath);
    }
  }

  void _generatePdf(
    List<Map<String, dynamic>> allTransactions,
    DateTime? startDate,
    DateTime? endDate,
    Map<String, bool> optionalColumns,
  ) {
    // Filter Transactions
    List<Map<String, dynamic>> filteredTransactions = allTransactions;
    if (startDate != null && endDate != null) {
      // End date should be end of day
      final endOfDay = DateTime(
        endDate.year,
        endDate.month,
        endDate.day,
        23,
        59,
        59,
      );
      filteredTransactions = allTransactions.where((tx) {
        if (tx['date'] == null) return false;
        final txDate = DateTime.parse(tx['date']);
        return txDate.isAfter(startDate.subtract(const Duration(seconds: 1))) &&
            txDate.isBefore(endOfDay);
      }).toList();
    }

    // Calculate Totals for Filtered Range
    double totalDebit = 0;
    double totalCredit = 0;
    for (var tx in filteredTransactions) {
      totalDebit += tD(tx['total_debit']);
      totalCredit += tD(tx['credit']);
    }

    // Calculate Balance (Closing balance of the period)
    double balance = 0;
    if (filteredTransactions.isNotEmpty) {
      balance = tD(filteredTransactions.last['running_balance']);
    } else if (startDate != null) {
      // If no transactions in range, find the last transaction BEFORE startDate to get opening balance
      final preTransactions = allTransactions.where((tx) {
        if (tx['date'] == null) return false;
        final txDate = DateTime.parse(tx['date']);
        return txDate.isBefore(startDate);
      }).toList();

      if (preTransactions.isNotEmpty) {
        balance =
            (preTransactions.last['running_balance'] as num?)?.toDouble() ??
            0.0;
      }
    } else {
      // If no date range and no transactions (shouldn't happen if allTransactions not empty), use 0
      if (allTransactions.isNotEmpty) {
        balance =
            (allTransactions.last['running_balance'] as num?)?.toDouble() ??
            0.0;
      }
    }

    // Sort logic: Unmapped items first
    // final List<String> sortedKeys = mapping.keys.toList(); // `mapping` is not defined in this scope.
    final selectedCols = <String>[];
    optionalColumns.forEach((key, value) {
      if (value) selectedCols.add(key);
    });

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PartyLedgerPdfPage(
          partyName: _currentPartyName,
          transactions: filteredTransactions,
          totalDebit: totalDebit,
          totalCredit: totalCredit,
          balance: balance,
          selectedColumns: selectedCols,
          startDate: startDate,
          endDate: endDate,
        ),
      ),
    );
  }

  Future<void> _generateExcel(
    List<Map<String, dynamic>> allTransactions,
    DateTime? startDate,
    DateTime? endDate,
    Map<String, bool> optionalColumns,
  ) async {
    // Filter Transactions
    List<Map<String, dynamic>> filteredTransactions = allTransactions;
    if (startDate != null && endDate != null) {
      final endOfDay = DateTime(
        endDate.year,
        endDate.month,
        endDate.day,
        23,
        59,
        59,
      );
      filteredTransactions = allTransactions.where((tx) {
        if (tx['date'] == null) return false;
        final txDate = DateTime.parse(tx['date']);
        return txDate.isAfter(startDate.subtract(const Duration(seconds: 1))) &&
            txDate.isBefore(endOfDay);
      }).toList();
    }

    // Create Workbook
    final xlsio.Workbook workbook = xlsio.Workbook();
    final xlsio.Worksheet sheet = workbook.worksheets[0];
    sheet.name = 'Ledger Report';

    // Define Headers
    final List<String> headers = ['DATE', 'DETAILS'];
    if (optionalColumns['CTNS'] == true) headers.add('CTNS');
    if (optionalColumns['AMOUNT'] == true) headers.add('AMOUNT');
    if (optionalColumns['RATE'] == true) headers.add('RATE');
    if (optionalColumns['T.RATE'] == true) headers.add('T.RATE');
    if (optionalColumns['CBM/KG'] == true) headers.add('CBM/KG');
    if (optionalColumns['CBM/KG RATE'] == true) headers.add('CBM/KG RATE');
    if (optionalColumns['INVOICE NO'] == true) headers.add('INVOICE NO');
    if (optionalColumns['GST'] == true) headers.add('GST');
    if (optionalColumns['OTHER EXP'] == true) headers.add('OTHER EXP');
    headers.addAll(['DEBIT', 'CREDIT', 'BALANCE']);

    // Create Styles
    final xlsio.Style headerStyle = workbook.styles.add('headerStyle');
    headerStyle.bold = true;
    headerStyle.backColor = '#212121'; // Very dark grey
    headerStyle.fontColor = '#FFFFFF'; // White text
    headerStyle.hAlign = xlsio.HAlignType.center;
    headerStyle.vAlign = xlsio.VAlignType.center;

    final xlsio.Style dataStyle = workbook.styles.add('dataStyle');
    dataStyle.hAlign = xlsio.HAlignType.center;
    dataStyle.vAlign = xlsio.VAlignType.center;

    // Add Headers to Sheet
    for (int i = 0; i < headers.length; i++) {
      final xlsio.Range range = sheet.getRangeByIndex(1, i + 1);
      range.setText(headers[i]);
      range.cellStyle = headerStyle;
    }

    // Add Data Rows
    for (int i = 0; i < filteredTransactions.length; i++) {
      final tx = filteredTransactions[i];
      final rowIndex = i + 2; // Rows are 1-indexed, headers are in row 1

      for (int j = 0; j < headers.length; j++) {
        final header = headers[j];
        final xlsio.Range range = sheet.getRangeByIndex(rowIndex, j + 1);
        range.cellStyle = dataStyle;

        if (header == 'DATE') {
          range.setText(
            tx['date'] != null
                ? DateFormat('dd-MM-yyyy').format(DateTime.parse(tx['date']))
                : '-',
          );
        } else if (header == 'DETAILS') {
          range.setText(tx['details']?.toString() ?? '-');
        } else if (header == 'INVOICE NO') {
          range.setText(tx['invoice_no']?.toString() ?? '-');
        } else if (header == 'CTNS') {
          range.setText(tx['ctns']?.toString() ?? '-');
        } else {
          // Numeric columns
          double val = 0.0;
          if (header == 'DEBIT') {
            val = tD(tx['total_debit']);
          } else if (header == 'CREDIT')
            val = tD(tx['credit']);
          else if (header == 'BALANCE')
            val = tD(tx['running_balance']);
          else if (header == 'AMOUNT')
            val = tD(tx['amount']);
          else if (header == 'RATE')
            val = tD(tx['rate']);
          else if (header == 'T.RATE')
            val = tD(tx['t_rate']);
          else if (header == 'CBM/KG')
            val = tD(tx['cbm_kg']);
          else if (header == 'CBM/KG RATE')
            val = tD(tx['cbm_rate']);
          else if (header == 'GST')
            val = tD(tx['gst']);
          else if (header == 'OTHER EXP')
            val = tD(tx['other_expenses']);

          if (val == 0.0 && header != 'BALANCE') {
            range.setText('-');
          } else {
            range.setNumber(val);
            range.numberFormat = '0.00';
          }
        }
      }
    }

    // Auto-fit columns
    for (int i = 0; i < headers.length; i++) {
      sheet.autoFitColumn(i + 1);
    }

    // Freeze the first row (A2 is the split point) - DO THIS AT THE END
    sheet.getRangeByName('A2').freezePanes();

    // Save and Open Locally
    final List<int> bytes = workbook.saveAsStream();
    workbook.dispose();

    if (bytes.isNotEmpty) {
      final directory = await getTemporaryDirectory();
      final fileName =
          '${_currentPartyName}_Ledger_${DateFormat('ddMMyyyy_HHmmss').format(DateTime.now())}.xlsx';
      final filePath = '${directory.path}/$fileName';
      final file = File(filePath);
      await file.writeAsBytes(bytes);

      await OpenFilex.open(filePath);
    }
  }

  void _handleBackNavigation() {
    if (_pendingDeletions.isNotEmpty) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Please wait for ${_pendingDeletions.length} deletion${_pendingDeletions.length > 1 ? 's' : ''} to complete or undo first.',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          backgroundColor: Colors.redAccent.shade700,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
          margin: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
      return;
    }
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop(_hasChanges);
    } else {
      _showExitConfirmationDialog().then((shouldExit) {
        if (shouldExit == true) {
          SystemNavigator.pop();
        }
      });
    }
  }

  Future<bool?> _showExitConfirmationDialog() async {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Exit App?'),
        content: const Text('Do you want to close the application?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        _handleBackNavigation();
      },
      child: Scaffold(
        backgroundColor: Colors.grey[50],
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          left: false,
          right: true,
          bottom: true,
          child: RefreshIndicator(
            onRefresh: () async {
              _refreshData();
              await Future.delayed(const Duration(milliseconds: 300));
            },
            child: StreamBuilder<Map<String, dynamic>>(
              stream: _partyDataStream,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text('Error: ${snapshot.error}'));
                }

                // Smooth immediate UI render without blocking spinner
                final partyData = snapshot.hasData
                    ? snapshot.data!
                    : {
                        'total_debit': 0.0,
                        'total_credit': 0.0,
                        'balance': 0.0,
                        'transactions': [],
                      };

                final totalDebit = tD(partyData['total_debit']);
                final totalCredit = tD(partyData['total_credit']);
                final balance = tD(partyData['balance']);
                final transactions =
                    (partyData['transactions'] as List<dynamic>?)
                        ?.cast<Map<String, dynamic>>() ??
                    <Map<String, dynamic>>[];

                // Managed in StreamBuilder and filter changes
                final bool dataChanged = !identical(
                  transactions,
                  _currentTransactions,
                );
                if (dataChanged || _filteredTransactions.isEmpty) {
                  _currentTransactions = transactions;
                  _filteredTransactions = _getFilteredTransactions();
                }

                return Stack(
                  children: [
                    Offstage(
                      offstage: !_isReadyToShow,
                      child: CustomScrollView(
                        controller: _scrollController,
                        cacheExtent:
                            500, // Reduced from 3000 to improve initial load time on large tables
                        slivers: [
                          if (_isReorderMode && _reorderTargetDate != null)
                            SliverToBoxAdapter(
                              child: _buildReorderFocusHeader(),
                            ),
                          if (!_isFocusMode &&
                              (!_isReorderMode || _reorderTargetDate == null))
                            _buildSliverAppBar(
                              transactions,
                              totalDebit,
                              totalCredit,
                              balance,
                            ),
                          if (transactions.isEmpty)
                            const SliverFillRemaining(
                              child: Center(
                                child: Padding(
                                  padding: EdgeInsets.only(bottom: 50),
                                  child: Text(
                                    'No transactions for this party.',
                                  ),
                                ),
                              ),
                            )
                          else if (_isTableView) ...[
                            (() {
                              final double tableWidth =
                                  (_isSelectionMode || _isReorderMode)
                                  ? 1113
                                  : 1073;
                              final double screenWidth = MediaQuery.of(
                                context,
                              ).size.width;
                              final double scale = screenWidth / tableWidth;
                              final double headerHeight = 80 * scale;

                              return SliverPersistentHeader(
                                pinned: true,
                                delegate: StickyTableHeaderDelegate(
                                  minHeaderHeight: headerHeight,
                                  maxHeaderHeight: headerHeight,
                                  child: Container(
                                    height: headerHeight,
                                    color: const Color(0xFFF8FAFC),
                                    alignment: Alignment.center,
                                    child: _buildSmartTableHeader(
                                      forceNoFit: false,
                                    ),
                                  ),
                                ),
                              );
                            })(),
                            if (_isReorderMode)
                              SliverReorderableList(
                                itemBuilder: (context, index) {
                                  return ReorderableDelayedDragStartListener(
                                    key: ValueKey(
                                      _filteredTransactions[index]['id'],
                                    ),
                                    index: index,
                                    child: _buildTransactionRow(
                                      context,
                                      index,
                                      _filteredTransactions,
                                    ),
                                  );
                                },
                                itemCount: _filteredTransactions.length,
                                onReorder: (oldIndex, newIndex) {
                                  _handleReorder(oldIndex, newIndex);
                                },
                              )
                            else
                              SliverList(
                                delegate: SliverChildBuilderDelegate(
                                  (context, index) => _buildTransactionRow(
                                    context,
                                    index,
                                    _filteredTransactions,
                                  ),
                                  childCount: _filteredTransactions.length,
                                ),
                              ),
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height:
                                    AdaptiveLayout.kBottomPadding +
                                    MediaQuery.of(context).viewPadding.bottom +
                                    180,
                              ),
                            ),
                          ] else if (_isOemView &&
                              MediaQuery.of(context).orientation ==
                                  Orientation.portrait) ...[
                            ..._buildOemViewInUi(_filteredTransactions),
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height:
                                    AdaptiveLayout.kBottomPadding +
                                    MediaQuery.of(context).viewPadding.bottom,
                              ),
                            ),
                          ] else ...[
                            _buildTransactionsList(
                              _filteredTransactions,
                            ), // Use filtered list
                            SliverToBoxAdapter(
                              child: SizedBox(
                                height:
                                    AdaptiveLayout.kBottomPadding +
                                    MediaQuery.of(context).viewPadding.bottom,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (!_isReadyToShow)
                      const Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            CircularProgressIndicator(
                              strokeWidth: 5,
                              color: Colors.blueAccent,
                            ),
                            SizedBox(height: 20),
                            Text(
                              'Finding Transaction...',
                              style: TextStyle(
                                color: Colors.blueAccent,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
        floatingActionButton:
            (!_isAdmin ||
                _isSelectionMode ||
                !PermissionService.canAddTransaction)
            ? null
            : AnimatedOpacity(
                opacity: _isFabTransparent ? 0.05 : 1.0, // More transparent
                duration: const Duration(milliseconds: 300),
                child: GestureDetector(
                  behavior:
                      HitTestBehavior.opaque, // Force it to catch gestures
                  onLongPress: () {
                    setState(() {
                      _isFabTransparent = true;
                    });
                    // Reset after 5 seconds
                    Future.delayed(const Duration(seconds: 5), () {
                      if (mounted) {
                        setState(() {
                          _isFabTransparent = false;
                        });
                      }
                    });
                  },
                  child: FloatingActionButton(
                    onPressed: _isFabTransparent ? null : _addNewTransaction,
                    // Removed tooltip which can intercept long press
                    child: const Icon(Icons.add),
                  ),
                ),
              ),
      ),
    );
  }

  List<Widget> _buildAppBarActions(
    List<Map<String, dynamic>> transactions,
    double totalDebit,
    double totalCredit,
    double balance,
  ) {
    // Get partyId from first transaction or fetch it
    // But since this is a list builder, we might not have it here easily
    // We'll fetch it inside the notes navigation or just search it

    return [
      IconButton(
        onPressed: () async {
          final dbHelper = DatabaseHelper.instance;
          final partyId = await dbHelper.findPartyByName(_currentPartyName);
          if (partyId != null && mounted) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) =>
                    ChatPage(partyId: partyId, partyName: _currentPartyName),
              ),
            );
          }
        },
        icon: const Icon(
          Icons.chat_bubble_outline_rounded,
          color: Colors.greenAccent,
        ),
        tooltip: 'Chat',
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8.0),
        child: PopupMenuButton<String>(
          onSelected: (value) async {
            if (value == 'switch_view') {
              setState(() {
                if (!_isOemView && !_isTableView) {
                  _isOemView = true;
                } else if (_isOemView) {
                  _isOemView = false;
                  _isTableView = true;
                } else {
                  _isTableView = false;
                }
              });
            } else if (value == 'view_pdf') {
              _showPdfGenerationDialog(transactions);
            } else if (value == 'view_oem') {
              _showOemOptions(transactions);
            } else if (value == 'view_notes') {
              final dbHelper = DatabaseHelper.instance;
              final partyId = await dbHelper.findPartyByName(_currentPartyName);
              if (partyId != null && mounted) {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => PartyNotesPage(
                      partyId: partyId,
                      partyName: _currentPartyName,
                    ),
                  ),
                );
              }
            } else if (value == 'manual_sort') {
              if (!_isAdmin) return;
              setState(() {
                _isReorderMode = !_isReorderMode;
                _reorderTargetDate = null;
                if (_isReorderMode) _isSelectionMode = false;
              });
            } else if (value == 'logout') {
              final prefs = await SharedPreferences.getInstance();
              await prefs.clear();
              if (mounted) {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(builder: (context) => const LoginPage()),
                  (route) => false,
                );
              }
            }
          },
          offset: const Offset(0, 50),
          icon: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
            ),
            child: const Icon(Icons.more_vert_rounded, color: Colors.white),
          ),
          color: Colors.white,
          elevation: 8,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          itemBuilder: (context) => [
            PopupMenuItem(
              value: 'switch_view',
              child: Row(
                children: [
                  Icon(
                    MediaQuery.of(context).orientation == Orientation.portrait
                        ? (_isOemView
                              ? Icons.list_alt_rounded
                              : Icons.receipt_long_rounded)
                        : (_isTableView
                              ? Icons.list_alt_rounded
                              : Icons.grid_view_rounded),
                    color:
                        MediaQuery.of(context).orientation ==
                            Orientation.portrait
                        ? Colors.indigo.shade600
                        : Colors.blueAccent.shade700,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    MediaQuery.of(context).orientation == Orientation.portrait
                        ? (_isOemView ? 'Switch to List' : 'Switch to OEM')
                        : (_isTableView ? 'Switch to List' : 'Switch to Table'),
                    style: TextStyle(
                      color:
                          MediaQuery.of(context).orientation ==
                              Orientation.portrait
                          ? Colors.indigo.shade600
                          : Colors.blueAccent.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'view_pdf',
              child: Row(
                children: [
                  Icon(
                    Icons.description_rounded,
                    color: Colors.redAccent.shade700,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'View Report',
                    style: TextStyle(
                      color: Colors.redAccent.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'view_oem',
              child: Row(
                children: [
                  Icon(
                    Icons.settings_suggest_rounded,
                    color: Colors.indigo.shade700,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'View OEM',
                    style: TextStyle(
                      color: Colors.indigo.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'view_notes',
              child: Row(
                children: [
                  Icon(Icons.notes_rounded, color: Colors.cyanAccent.shade700),
                  const SizedBox(width: 12),
                  Text(
                    'Notes Hub',
                    style: TextStyle(
                      color: Colors.cyanAccent.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
            if (_isAdmin)
              PopupMenuItem(
                value: 'manual_sort',
                child: Row(
                  children: [
                    Icon(
                      _isReorderMode
                          ? Icons.check_circle_outline
                          : Icons.swap_vert_rounded,
                      color: Colors.orange.shade800,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _isReorderMode ? 'Done Sorting' : 'Manual Sort Order',
                      style: TextStyle(
                        color: Colors.orange.shade800,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            const PopupMenuDivider(),
            PopupMenuItem(
              value: 'logout',
              child: Row(
                children: [
                  const Icon(Icons.logout_rounded, color: Colors.red),
                  const SizedBox(width: 12),
                  Text(
                    'Logout',
                    style: TextStyle(
                      color: Colors.red.shade700,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _buildSelectionAppBar() {
    final allSelected = _selectedIds.containsAll(
      _currentTransactions.map((tx) {
        final id = tx['id'];
        return (id is int) ? id : (int.tryParse(id?.toString() ?? '') ?? 0);
      }),
    );

    return SliverAppBar(
      pinned: true,
      floating: true,
      backgroundColor: const Color(0xFF1E293B),
      elevation: 10,
      leadingWidth: 40,
      leading: IconButton(
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
        onPressed: _exitSelectionMode,
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.blueAccent.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.blueAccent.withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.check_circle_rounded,
                  color: Colors.blueAccent,
                  size: 14,
                ),
                const SizedBox(width: 5),
                Text(
                  '${_selectedIds.length} selected',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      actions: [
        // Select All / Deselect All — icon only with tooltip
        Tooltip(
          message: allSelected ? 'Deselect All' : 'Select All',
          child: IconButton(
            onPressed: _toggleSelectAll,
            icon: Icon(
              allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
        ),
        if (PermissionService.canDeleteData)
          Tooltip(
            message: 'Delete Selected',
            child: IconButton(
              icon: const Icon(
                Icons.delete_sweep_rounded,
                color: Colors.redAccent,
                size: 22,
              ),
              onPressed: _deleteSelectedTransactions,
            ),
          ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildSliverAppBar(
    List<Map<String, dynamic>> transactions,
    double totalDebit,
    double totalCredit,
    double balance,
  ) {
    if (_isSelectionMode) return _buildSelectionAppBar();

    final orientation = MediaQuery.of(context).orientation;
    final isLandscape = orientation == Orientation.landscape;

    const modernGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color(0xFF0A192F), // Deep Navy
        Color(0xFF1A237E), // Royal Blue
        Color(0xFF0A192F),
      ],
      stops: [0.0, 0.5, 1.0],
    );

    if (isLandscape) {
      return SliverAppBar(
        pinned: true,
        floating: true,
        snap: true,
        toolbarHeight: 90, // Increased slightly for safety
        backgroundColor: const Color(0xFF0A192F),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: modernGradient,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 15,
                offset: const Offset(0, 5),
              ),
            ],
          ),
        ),
        elevation: 10,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.white,
            size: 18,
          ),
          onPressed: _handleBackNavigation,
        ),
        title: GestureDetector(
          onTap: () {
            if (_scrollController.hasClients) {
              _scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
              );
            }
          },
          onDoubleTap: () {
            if (_scrollController.hasClients) {
              _scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
              );
            }
            _fetchPartyData();
          },
          child: Row(
            children: [
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onLongPress: _editPartyName,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _currentPartyName.toUpperCase(),
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 20,
                              letterSpacing: 1.5,
                              shadows: [
                                Shadow(
                                  color: Colors.black45,
                                  blurRadius: 4,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                          ValueListenableBuilder<Map<int, String>>(
                            valueListenable: CloudSyncService.partySyncLabels,
                            builder: (context, labels, _) {
                              final statusLabel = labels[widget.partyId] ?? '';
                              if (statusLabel.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(left: 12.0),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      statusLabel,
                                      style: const TextStyle(
                                        color: Colors.blueAccent,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    TweenAnimationBuilder<double>(
                                      tween: Tween(begin: 0.3, end: 0.8),
                                      duration: const Duration(seconds: 1),
                                      builder: (context, value, child) =>
                                          Opacity(opacity: value, child: child),
                                      child: const Icon(
                                        Icons.cloud_upload_outlined,
                                        size: 16,
                                        color: Colors.blueAccent,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 6,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: AnimatedBuilder(
                    animation: _rgbController,
                    builder: (context, child) {
                      return Container(
                        padding: const EdgeInsets.all(
                          2,
                        ), // Space for gradient border
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(22),
                          gradient: SweepGradient(
                            colors: const [
                              Colors.red,
                              Colors.orange,
                              Colors.yellow,
                              Colors.green,
                              Colors.blue,
                              Colors.indigo,
                              Colors.purple,
                              Colors.red,
                            ],
                            transform: GradientRotation(
                              _rgbController.value * 6.28318,
                            ),
                          ),
                        ),
                        child: child,
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0A192F).withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _buildBalanceDetail(
                            'DEBIT',
                            formatAmountDisplay(totalDebit),
                            Colors.redAccent.shade100,
                            isCompact: true,
                          ),
                          const SizedBox(width: 8),
                          Container(
                            height: 20,
                            width: 1,
                            color: Colors.white12,
                          ),
                          const SizedBox(width: 8),
                          _buildBalanceDetail(
                            'CREDIT',
                            formatAmountDisplay(totalCredit),
                            Colors.greenAccent.shade100,
                            isCompact: true,
                          ),
                          const SizedBox(width: 12),
                          Container(
                            height: 24,
                            width: 2,
                            color: Colors.white24,
                          ),
                          const SizedBox(width: 12),
                          _buildBalanceDetail(
                            'BALANCE',
                            formatAmountDisplay(balance),
                            Colors.blueAccent.shade100,
                            isMainBalance: true,
                            isCompact: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: _buildAppBarActions(
          transactions,
          totalDebit,
          totalCredit,
          balance,
        ),
      );
    }

    return SliverAppBar(
      expandedHeight: _expandedHeight,
      toolbarHeight: _collapsedHeight,
      pinned: true,
      floating: false,
      snap: false,
      elevation: 0,
      backgroundColor: const Color(0xFF0A192F),
      leadingWidth: 64,
      leading: IconButton(
        icon: const Icon(
          Icons.arrow_back_ios_new_rounded,
          color: Colors.white,
          size: 18,
        ),
        onPressed: _handleBackNavigation,
      ),
      titleSpacing: 0,
      title: GestureDetector(
        onTap: () {
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
            );
          }
        },
        onDoubleTap: () {
          if (_scrollController.hasClients) {
            _scrollController.animateTo(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
            );
          }
          _fetchPartyData();
        },
        child: AnimatedOpacity(
          opacity: _isAppBarCollapsed ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 200),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _currentPartyName.toUpperCase(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 16,
                        letterSpacing: 0.5,
                      ),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  ValueListenableBuilder<Map<int, String>>(
                    valueListenable: CloudSyncService.partySyncLabels,
                    builder: (context, labels, _) {
                      final statusLabel = labels[widget.partyId] ?? '';
                      if (statusLabel.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(left: 8.0),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0.3, end: 0.8),
                          duration: const Duration(seconds: 1),
                          builder: (context, value, child) =>
                              Opacity(opacity: value, child: child),
                          child: const Icon(
                            Icons.cloud_upload_outlined,
                            size: 14,
                            color: Colors.blueAccent,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedBuilder(
                  animation: _rgbController,
                  builder: (context, child) {
                    return Container(
                      padding: const EdgeInsets.all(
                        2,
                      ), // Space for gradient border
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: SweepGradient(
                          colors: const [
                            Colors.red,
                            Colors.orange,
                            Colors.yellow,
                            Colors.green,
                            Colors.blue,
                            Colors.indigo,
                            Colors.purple,
                            Colors.red,
                          ],
                          transform: GradientRotation(
                            _rgbController.value * 6.28318,
                          ),
                        ),
                      ),
                      child: child,
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1e3a8a).withValues(
                        alpha: 0.95,
                      ), // Solid dark background for text
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildCollapsedBalanceItem(
                          'BAL',
                          formatAmountDisplay(balance),
                          Colors.blueAccent.shade100,
                        ),
                        const SizedBox(width: 8),
                        Container(width: 1, height: 16, color: Colors.white24),
                        const SizedBox(width: 8),
                        _buildCollapsedBalanceItem(
                          'DR',
                          formatAmountDisplay(totalDebit),
                          Colors.redAccent.shade100,
                        ),
                        const SizedBox(width: 8),
                        Container(width: 1, height: 16, color: Colors.white24),
                        const SizedBox(width: 8),
                        _buildCollapsedBalanceItem(
                          'CR',
                          formatAmountDisplay(totalCredit),
                          Colors.greenAccent.shade100,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      flexibleSpace: FlexibleSpaceBar(
        background: GestureDetector(
          onTap: () {
            if (_scrollController.hasClients) {
              _scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
              );
            }
          },
          onDoubleTap: () {
            if (_scrollController.hasClients) {
              _scrollController.animateTo(
                0,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOut,
              );
            }
            // Trigger refresh
            _fetchPartyData();
          },
          child: Container(
            decoration: BoxDecoration(
              gradient: modernGradient,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 20,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: SafeArea(
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: _isAppBarCollapsed ? 0.0 : 1.0,
                child: _buildSummaryCard(totalDebit, totalCredit, balance),
              ),
            ),
          ),
        ),
      ),
      actions: _buildAppBarActions(
        transactions,
        totalDebit,
        totalCredit,
        balance,
      ),
    );
  }

  Widget _buildSummaryCard(
    double totalDebit,
    double totalCredit,
    double balance,
  ) {
    return Container(
      padding: EdgeInsets.only(
        top: _collapsedHeight - 28,
        left: 16,
        right: 16,
        bottom: 0,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            child: GestureDetector(
              onLongPress: _editPartyName,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _currentPartyName,
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: 1.0,
                      shadows: [
                        Shadow(
                          color: Colors.black38,
                          blurRadius: 8,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                  ),
                  ValueListenableBuilder<Map<int, String>>(
                    valueListenable: CloudSyncService.partySyncLabels,
                    builder: (context, labels, _) {
                      final statusLabel = labels[widget.partyId] ?? '';
                      if (statusLabel.isEmpty) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 4.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              statusLabel,
                              style: const TextStyle(
                                color: Colors.blueAccent,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.5,
                              ),
                            ),
                            const SizedBox(width: 4),
                            TweenAnimationBuilder<double>(
                              tween: Tween(begin: 0.3, end: 0.8),
                              duration: const Duration(seconds: 1),
                              builder: (context, value, child) =>
                                  Opacity(opacity: value, child: child),
                              child: const Icon(
                                Icons.cloud_upload_outlined,
                                size: 16,
                                color: Colors.blueAccent,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: 0.4)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.1),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildBalanceDetail(
                  'CURRENT BALANCE',
                  formatAmountDisplay(balance),
                  Colors.white,
                  isMainBalance: true,
                ),
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  height: 1,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.white.withValues(alpha: 0),
                        Colors.white.withValues(alpha: 0.2),
                        Colors.white.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: _buildBalanceDetail(
                        'TOTAL DEBIT',
                        formatAmountDisplay(totalDebit),
                        Colors.redAccent.shade100,
                      ),
                    ),
                    const SizedBox(width: 20),
                    Container(height: 20, width: 1, color: Colors.white10),
                    const SizedBox(width: 20),
                    Expanded(
                      child: _buildBalanceDetail(
                        'TOTAL CREDIT',
                        formatAmountDisplay(totalCredit),
                        Colors.greenAccent.shade100,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBalanceDetail(
    String title,
    String amount,
    Color color, {
    bool isMainBalance = false,
    bool isCompact = false,
  }) {
    final orientation = MediaQuery.of(context).orientation;
    final isLandscape = orientation == Orientation.landscape;

    if (isLandscape || isCompact) {
      final double titleSize = (isCompact && !isLandscape) ? 10 : 9;
      final double subAmountSize = (isCompact && !isLandscape) ? 13 : 15;
      final double mainAmountSize = isLandscape
          ? subAmountSize
          : ((isCompact) ? 17 : 18);

      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: titleSize,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 1),
          SizedBox(
            width: isMainBalance
                ? 110
                : 90, // Reduced from 120/100 to prevent overflow
            child: Center(
              child: MarqueeWidget(
                animationDuration: const Duration(milliseconds: 6000),
                pauseDuration: const Duration(milliseconds: 2000),
                child: Text(
                  isMainBalance ? '₹$amount' : amount,
                  style: TextStyle(
                    color: color,
                    fontSize: isMainBalance ? mainAmountSize : subAmountSize,
                    fontWeight: FontWeight.w900,
                    shadows: isMainBalance
                        ? [
                            Shadow(
                              color: color.withValues(alpha: 0.35),
                              blurRadius: 10,
                            ),
                          ]
                        : null,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(
            color: Colors.white70,
            fontSize: isMainBalance ? 12 : 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 6),
        SizedBox(
          width: isMainBalance ? 250 : 150,
          child: Center(
            child: MarqueeWidget(
              animationDuration: const Duration(milliseconds: 6000),
              pauseDuration: const Duration(milliseconds: 2000),
              child: Text(
                '₹$amount',
                style: TextStyle(
                  color: color,
                  fontSize: isMainBalance ? 36 : 22,
                  fontWeight: FontWeight.w900,
                  shadows: isMainBalance
                      ? [
                          const Shadow(
                            color: Colors.black26,
                            offset: Offset(0, 4),
                            blurRadius: 10,
                          ),
                        ]
                      : null,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCollapsedBalanceItem(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 2),
        SizedBox(
          width: 65, // Slightly reduced width to prevent baseline overflow
          child: Center(
            child: MarqueeWidget(
              animationDuration: const Duration(
                milliseconds: 6000,
              ), // Faster slide
              pauseDuration: const Duration(milliseconds: 2000),
              backDuration: const Duration(milliseconds: 1000),
              child: Text(
                value,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                ),
                maxLines: 1,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReorderFocusHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.orange.shade800,
        boxShadow: const [
          BoxShadow(color: Colors.black12, blurRadius: 4, offset: Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.white),
            onPressed: () {
              setState(() {
                _reorderTargetDate = null;
                _filteredTransactions = _getFilteredTransactions();
              });
            },
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'REORDERING',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                  ),
                ),
                Text(
                  _reorderTargetDate ?? '',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          const Icon(Icons.drag_indicator, color: Colors.white54),
        ],
      ),
    );
  }

  List<Widget> _buildOemViewInUi(List<Map<String, dynamic>> transactions) {
    final rows = _generateRowsFromList(transactions, 0);

    Widget buildOemCell(
      List<OemPart> parts,
      String Function(int, OemPart) textExtractor, {
      bool isBold = false,
      bool isRedIfNegative = false,
      double fontSize = 10,
    }) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: parts.asMap().entries.map((entry) {
          final isLast = entry.key == parts.length - 1;
          final text = textExtractor(entry.key, entry.value);
          final isNegative = text.startsWith('-');
          return Container(
            height: 32, // Fixed height to align borders across columns
            padding: const EdgeInsets.symmetric(horizontal: 1),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: isLast
                  ? null
                  : const Border(
                      bottom: BorderSide(color: Colors.black, width: 0.5),
                    ),
            ),
            child: Text(
              text,
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
                color: (isRedIfNegative && isNegative)
                    ? Colors.red
                    : Colors.black,
              ),
              textAlign: TextAlign.center,
            ),
          );
        }).toList(),
      );
    }

    double gTotal = 0;
    for (var row in rows) {
      for (var part in row.parts) {
        if (part.total.isNotEmpty) {
          gTotal += double.tryParse(part.total) ?? 0;
        }
      }
    }

    const tableColumnWidths = {
      0: FlexColumnWidth(1.5), // DATE
      1: FlexColumnWidth(2.2), // DETAILS
      2: FlexColumnWidth(1.1), // CTNS
      3: FlexColumnWidth(1.6), // AMOUNT
      4: FlexColumnWidth(1.2), // RATE
      5: FlexColumnWidth(1.2), // T.RATE
      6: FlexColumnWidth(1.7), // TOTAL
    };

    return [
      SliverPersistentHeader(
        pinned: true,
        delegate: StickyTableHeaderDelegate(
          minHeaderHeight: 28.0,
          maxHeaderHeight: 28.0,
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            alignment: Alignment.bottomCenter,
            child: Table(
              border: TableBorder.all(color: Colors.black, width: 0.5),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: tableColumnWidths,
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFFF5F5F5)),
                  children:
                      [
                            'DATE',
                            'DETAILS',
                            'CTNS',
                            'AMOUNT',
                            'RATE',
                            'T.RATE',
                            'TOTAL',
                          ]
                          .map(
                            (t) => Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 4,
                                horizontal: 2,
                              ),
                              child: Text(
                                t,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 9,
                                  color: Colors.black,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                          .toList(),
                ),
              ],
            ),
          ),
        ),
      ),
      SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          final row = rows[index];
          final List<OemPart> nonGstParts = row.parts
              .where((p) => !p.isGst)
              .toList();
          final List<OemPart> gstParts = row.parts
              .where((p) => p.isGst)
              .toList();
          final List<TableRow> tableRows = [];

          if (nonGstParts.isNotEmpty) {
            tableRows.add(
              TableRow(
                children: [
                  buildOemCell(
                    nonGstParts,
                    (i, p) => i == 0 ? row.date : '"',
                    fontSize: 8,
                  ),
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text(
                      row.details,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.black,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  buildOemCell(nonGstParts, (i, p) => i == 0 ? row.ctns : '"'),
                  buildOemCell(
                    nonGstParts,
                    (i, p) => p.amount.isNotEmpty
                        ? "${p.amount}${p.unit.isNotEmpty ? '\n${p.unit}' : ''}"
                        : '',
                  ),
                  buildOemCell(nonGstParts, (i, p) => p.rate),
                  buildOemCell(nonGstParts, (i, p) => p.tRate),
                  buildOemCell(
                    nonGstParts,
                    (i, p) => p.total,
                    isBold: true,
                    isRedIfNegative: true,
                  ),
                ],
              ),
            );
          }

          for (var gstPart in gstParts) {
            tableRows.add(
              TableRow(
                children: [
                  const Padding(
                    padding: EdgeInsets.all(2),
                    child: Text(
                      '"',
                      style: TextStyle(fontSize: 10, color: Colors.black),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text(
                      gstPart.details,
                      style: const TextStyle(fontSize: 10, color: Colors.black),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.all(2),
                    child: Text(
                      '"',
                      style: TextStyle(fontSize: 10, color: Colors.black),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text(
                      gstPart.amount.isNotEmpty
                          ? "${gstPart.amount}${gstPart.unit.isNotEmpty ? '\n${gstPart.unit}' : ''}"
                          : '',
                      style: const TextStyle(fontSize: 10, color: Colors.black),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text(
                      gstPart.rate,
                      style: const TextStyle(fontSize: 10, color: Colors.black),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text(
                      gstPart.tRate,
                      style: const TextStyle(fontSize: 10, color: Colors.black),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(2),
                    child: Text(
                      gstPart.total,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: gstPart.total.startsWith('-')
                            ? Colors.red
                            : Colors.black,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            );
          }

          return Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Table(
              border: const TableBorder(
                left: BorderSide(color: Colors.black, width: 0.5),
                right: BorderSide(color: Colors.black, width: 0.5),
                bottom: BorderSide(color: Colors.black, width: 0.5),
                verticalInside: BorderSide(color: Colors.black, width: 0.5),
                horizontalInside: BorderSide(color: Colors.black, width: 0.5),
              ),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: tableColumnWidths,
              children: tableRows,
            ),
          );
        }, childCount: rows.length),
      ),
      SliverPadding(
        padding: const EdgeInsets.only(bottom: 8.0),
        sliver: SliverToBoxAdapter(
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Table(
              border: const TableBorder(
                left: BorderSide(color: Colors.black, width: 0.5),
                right: BorderSide(color: Colors.black, width: 0.5),
                bottom: BorderSide(color: Colors.black, width: 0.5),
                verticalInside: BorderSide(color: Colors.black, width: 0.5),
                horizontalInside: BorderSide(color: Colors.black, width: 0.5),
              ),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: tableColumnWidths,
              children: [
                TableRow(
                  children: [
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                      child: Text(
                        'TOTAL',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                          color: Colors.blueGrey,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: Text(
                        formatAmountDisplay(gTotal),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                          color: gTotal < 0 ? Colors.red : Colors.black,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
                TableRow(
                  children: [
                    const TableCell(
                      verticalAlignment: TableCellVerticalAlignment.middle,
                      child: SizedBox.shrink(),
                    ),
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const SizedBox.shrink(),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                      child: Text(
                        'CLOSING BALANCE',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 10,
                          color: Colors.red,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 4,
                      ),
                      child: Text(
                        formatAmountDisplay(gTotal),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                          color: gTotal < 0 ? Colors.red : Colors.black,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildTransactionsList(List<Map<String, dynamic>> transactions) {
    return SliverPadding(
      padding: const EdgeInsets.only(
        top: 0,
        bottom: AdaptiveLayout.kBottomPadding,
      ),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate((context, index) {
          final tx = transactions[index];
          final isExpanded = tx['id'] == _expandedTxId;
          final isCredit = tD(tx['credit']) > 0;
          final isPending = tI(tx['is_pending']) == 1;
          final isSelected = _selectedIds.contains(tx['id']);
          final isHighlighted = tx['id'] == _selectedTxId;
          final isPurpleHighlighted =
              _showPurpleBorder && tx['id'] == widget.highlightTxId;

          return AnimatedBuilder(
            animation: _blinkController,
            builder: (context, child) {
              return RepaintBoundary(
                key: isHighlighted ? _highlightKey : null,
                child: Padding(
                  padding: AdaptiveLayout.getAdaptivePadding(
                    context,
                    portraitH: isHighlighted ? 0.0 : 16.0,
                    landscapeH: isHighlighted ? 0.0 : 4.0,
                    portraitV: 6.0,
                    landscapeV: 4.0,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFFE0F2FE)
                          : (isHighlighted
                                ? Colors.blue.withValues(
                                    alpha: _highlightOpacity.value,
                                  )
                                : Colors.white),
                      borderRadius: isHighlighted
                          ? BorderRadius.zero
                          : BorderRadius.circular(16),
                      boxShadow: [
                        if (isHighlighted)
                          BoxShadow(
                            color: Colors.blue.withValues(alpha: 0.4),
                            blurRadius: 25,
                            spreadRadius: 8,
                          ),
                        BoxShadow(
                          color: isSelected
                              ? Colors.blueAccent.withValues(alpha: 0.1)
                              : Colors.black.withValues(alpha: 0.04),
                          blurRadius: isSelected ? 12 : 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                      border: isSelected
                          ? Border.all(
                              color: Colors.blueAccent.withValues(alpha: 0.5),
                              width: 1.5,
                            )
                          : isPurpleHighlighted
                          ? Border.all(color: Colors.purple, width: 4.0)
                          : isPending
                          ? Border.all(
                              color: tx['highlight_color'] != null
                                  ? Color(tx['highlight_color'])
                                  : Colors.amber,
                              width: 2.0,
                            )
                          : isHighlighted
                          ? Border.all(
                              color: Colors.blue.withValues(alpha: 0.9),
                              width: 4.0,
                            )
                          : null,
                    ),
                    child: child,
                  ),
                ),
              );
            },
            child: ClipRRect(
              borderRadius: isHighlighted
                  ? BorderRadius.zero
                  : BorderRadius.circular(16),
              child: InkWell(
                onTap: () {
                  if (_isSelectionMode) {
                    _toggleSelection(tx['id'] ?? 0);
                  } else {
                    setState(() {
                      _expandedTxId = isExpanded ? null : tx['id'];
                    });
                  }
                },
                onLongPress: () {
                  if (_isAdmin && PermissionService.canDeleteData) {
                    if (!_isSelectionMode) {
                      _enterSelectionMode(tx['id'] ?? 0);
                    }
                  }
                },
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Status Ribbon
                      Container(
                        width: 4,
                        color: (isCredit
                            ? Colors.green.shade400
                            : Colors.red.shade400),
                      ),
                      if (_isSelectionMode)
                        Container(
                          width: 48,
                          alignment: Alignment.center,
                          child: Icon(
                            isSelected
                                ? Icons.check_circle_rounded
                                : Icons.circle_outlined,
                            color: isSelected
                                ? Colors.blueAccent
                                : Colors.grey.shade400,
                            size: 26,
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: AdaptiveLayout.getAdaptivePadding(
                            context,
                            portraitH: 16.0,
                            landscapeH: 8.0,
                            portraitV: 16.0,
                            landscapeV: 12.0,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildCollapsedCard(tx),
                              if (isExpanded) _buildExpandedDetails(tx),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        }, childCount: transactions.length),
      ),
    );
  }

  Widget _buildCollapsedCard(Map<String, dynamic> tx) {
    final debit = tD(tx['total_debit']);
    final credit = tD(tx['credit']);
    final amount = credit > 0 ? credit : debit;
    final isCredit = credit > 0;
    final date = DateTime.tryParse(tx['date'] ?? '');
    final isPending = tI(tx['is_pending']) == 1;

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    date != null
                        ? DateFormat('dd MMM yyyy').format(date)
                        : 'No Date',
                    style: TextStyle(
                      color: Colors.blueGrey.shade300,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  if (isPending) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.amber,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'HIGHLIGHTED',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      (tx['details']?.toString() ?? 'TRANSACTION')
                          .toUpperCase(),
                      style: TextStyle(
                        color: Colors.blueGrey.shade800,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  _buildItemSyncIndicator(tx),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '₹ ${formatNumber(amount, 'AMOUNT')}',
              style: TextStyle(
                color: isCredit ? Colors.green.shade700 : Colors.red.shade700,
                fontWeight: FontWeight.w900,
                fontSize: 17,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Colors.blueGrey.shade50,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                'BAL: ₹${formatNumber(tx['running_balance'], 'BALANCE')}',
                style: TextStyle(
                  color: Colors.blueGrey.shade400,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildItemSyncIndicator(Map<String, dynamic> tx) {
    final status = tx['sync_status']?.toString();
    if (status == null || status == 'SYNCED' || status == '1') {
      return const Padding(
        padding: EdgeInsets.only(left: 6.0),
        child: Icon(Icons.cloud_done_outlined, color: Colors.green, size: 10),
      );
    }

    Color statusColor = Colors.orange;
    IconData icon = Icons.cloud_upload_outlined;

    if (status == 'PENDING_DELETE') {
      statusColor = Colors.redAccent;
      icon = Icons.cloud_off_outlined;
    } else if (status == 'PENDING_INSERT') {
      statusColor = Colors.blueAccent;
    }

    return FadeTransition(
      opacity: _blinkController,
      child: Container(
        margin: const EdgeInsets.only(left: 6.0),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        decoration: BoxDecoration(
          color: statusColor.withOpacity(0.1),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: statusColor.withOpacity(0.5), width: 0.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: statusColor, size: 8),
            const SizedBox(width: 2),
            Text(
              status.split('_').last,
              style: TextStyle(
                color: statusColor,
                fontSize: 7,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpandedDetails(Map<String, dynamic> tx) {
    final detailsToShow = {
      'Details': tx['details']?.toString() ?? '',
      'CTNS': tx['ctns']?.toString() ?? '',
      'Amount': formatNumber(tx['amount'] ?? 0, 'Amount'),
      'Rate': formatNumber(tx['rate'] ?? 0, 'Rate'),
      'CBM/KG': formatNumber(tx['cbm_kg'] ?? 0, 'CBM/KG'),
      'CBM Rate': formatNumber(tx['cbm_rate'] ?? 0, 'CBM Rate'),
      'T.Rate': formatNumber(tx['t_rate'] ?? 0, 'T.Rate'),
      'Invoice No.': tx['invoice_no']?.toString() ?? '',
      'GST': formatNumber(tx['gst'] ?? 0, 'GST'),
      'Other Expenses': formatNumber(
        tx['other_expenses'] ?? 0,
        'Other Expenses',
      ),
    };

    final validDetails = Map.fromEntries(
      detailsToShow.entries.where(
        (entry) =>
            entry.value.toString().isNotEmpty &&
            entry.value.toString() != '0.00' &&
            entry.value.toString() != '0.0',
      ),
    );
    final isCreditEntry = tD(tx['credit']) > 0;
    final isPending = tI(tx['is_pending']) == 1;
    final highlightFields =
        (tx['_parsed_highlighted_fields'] as List<dynamic>?)?.cast<String>() ??
        [];
    final highlightColor = tx['highlight_color'] != null
        ? Color(tx['highlight_color'])
        : const Color(0xFFFEFCE8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        if (isCreditEntry && validDetails.isEmpty)
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Text(
                'This is a credit entry.',
                style: TextStyle(
                  color: Colors.grey[600],
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          )
        else if (validDetails.isNotEmpty)
          Table(
            columnWidths: const {
              0: IntrinsicColumnWidth(),
              1: FlexColumnWidth(),
            },
            children: validDetails.entries.map((entry) {
              Widget valueWidget;
              if (entry.key == 'Details') {
                valueWidget = Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    entry.value.toString(),
                    softWrap: true,
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                );
              } else if (entry.key == 'CBM/KG') {
                final double rateForComparison = tD(tx['cbm_rate']);
                valueWidget = Align(
                  alignment: Alignment.centerRight,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        entry.value.toString(),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                        textAlign: TextAlign.right,
                      ),
                      Text(
                        rateForComparison >= 50 ? 'cbm' : 'kg/pcs/mtr',
                        style: TextStyle(
                          fontSize: 10,
                          color: Colors.grey[600],
                          fontWeight: FontWeight.normal,
                          height: 1.0,
                        ),
                      ),
                    ],
                  ),
                );
              } else {
                valueWidget = Text(
                  entry.value.toString(),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  textAlign: TextAlign.right,
                );
              }

              // Parse persistent cell colors if any
              final Map<String, int> cellColors =
                  (tx['_parsed_cell_colors'] as Map<dynamic, dynamic>?)
                      ?.cast<String, int>() ??
                  {};

              final isFieldHighlighted =
                  isPending && highlightFields.contains(entry.key);

              // Resolve background color
              Color? rowColor;
              if (isPending) {
                String key = entry.key.toUpperCase().trim();
                if (key == 'OTHER EXP') key = 'OTHER EXPENSES';
                if (key == 'DEBIT') key = 'TOTAL DEBIT';
                if (key == 'AMOUNT') key = 'AMOUNT';

                if (cellColors.containsKey(key)) {
                  rowColor = Color(cellColors[key]!);
                } else if (isFieldHighlighted) {
                  rowColor = highlightColor;
                }
              }

              return TableRow(
                decoration: BoxDecoration(color: rowColor),
                children: [
                  GestureDetector(
                    onTap: PermissionService.canEditTransaction
                        ? () =>
                              _editTransaction(tx, initialFocusField: entry.key)
                        : null,
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        bottom: 8.0,
                        right: 24.0,
                        left: 8.0,
                        top: 8.0,
                      ),
                      child: Text(
                        entry.key,
                        style: TextStyle(color: Colors.grey[600]),
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTap: PermissionService.canEditTransaction
                        ? () =>
                              _editTransaction(tx, initialFocusField: entry.key)
                        : null,
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.only(
                        bottom: 8.0,
                        right: 8.0,
                        top: 8.0,
                      ),
                      child: valueWidget,
                    ),
                  ),
                ],
              );
            }).toList(),
          )
        else
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Text(
                'No other details available.',
                style: TextStyle(
                  color: Colors.grey[600],
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ),
        const SizedBox(height: 12),
        if (PermissionService.canEditTransaction ||
            PermissionService.canDeleteData)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (PermissionService.canEditTransaction)
                OutlinedButton.icon(
                  onPressed: () => _flagTransaction(tx['id']),
                  icon: const Icon(
                    Icons.flag_outlined,
                    size: 14,
                    color: Colors.amber,
                  ),
                  label: const Text(
                    'HIGHLIGHT',
                    style: TextStyle(color: Colors.amber, fontSize: 12),
                  ),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.amber),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 0,
                    ),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (PermissionService.canEditTransaction)
                    TextButton(
                      onPressed: () => _editTransaction(tx),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('EDIT', style: TextStyle(fontSize: 12)),
                    ),
                  if (PermissionService.canEditTransaction &&
                      PermissionService.canDeleteData)
                    const SizedBox(width: 4),
                  if (PermissionService.canDeleteData)
                    TextButton(
                      onPressed: () => _deleteTransaction(tx['id']),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        'DELETE',
                        style: TextStyle(color: Colors.red, fontSize: 12),
                      ),
                    ),
                ],
              ),
            ],
          ),
      ],
    );
  }

  // Column widths configuration to ensure alignment between Header and Body
  Map<int, TableColumnWidth> get _effectiveColumnWidths {
    if (!_isSelectionMode) {
      return const {
        0: FixedColumnWidth(80), // Date
        1: FixedColumnWidth(150), // Details
        2: FixedColumnWidth(50), // CTNS
        3: FixedColumnWidth(80), // Amount
        4: FixedColumnWidth(60), // Rate
        5: FixedColumnWidth(60), // T.Rate
        6: FixedColumnWidth(63), // CBM/KG (Increased by 5%)
        7: FixedColumnWidth(70), // CBM/KG Rate
        8: FixedColumnWidth(80), // Invoice No.
        9: FixedColumnWidth(60), // GST
        10: FixedColumnWidth(80), // Other Exp
        11: FixedColumnWidth(80), // Debit
        12: FixedColumnWidth(80), // Credit
        13: FixedColumnWidth(80), // Balance
      };
    }
    return const {
      0: FixedColumnWidth(40), // Selection
      1: FixedColumnWidth(80), // Date
      2: FixedColumnWidth(150), // Details
      3: FixedColumnWidth(50), // CTNS
      4: FixedColumnWidth(80), // Amount
      5: FixedColumnWidth(60), // Rate
      6: FixedColumnWidth(60), // T.Rate
      7: FixedColumnWidth(63), // CBM/KG (Increased by 5%)
      8: FixedColumnWidth(70), // CBM/KG Rate
      9: FixedColumnWidth(80), // Invoice No.
      10: FixedColumnWidth(60), // GST
      11: FixedColumnWidth(80), // Other Exp
      12: FixedColumnWidth(80), // Debit
      13: FixedColumnWidth(80), // Credit
      14: FixedColumnWidth(80), // Balance
    };
  }

  Widget _buildSmartTableHeader({bool forceNoFit = false}) {
    final widths = _effectiveColumnWidths;
    double getW(int index) {
      if (widths.containsKey(index)) {
        return (widths[index] as FixedColumnWidth).value;
      }
      return 0.0;
    }

    final int offset = _isSelectionMode ? 1 : 0;
    final int amountIdx = 3 + offset;
    double leadingSpace = 0;
    for (int i = 0; i < amountIdx; i++) {
      leadingSpace += getW(i);
    }

    Widget buildGroup(String text, double width, Color color) {
      return Container(
        width: width,
        height: double.infinity, // Let it fill the available height in the Row
        decoration: BoxDecoration(
          color: color,
          border: Border(
            right: BorderSide(
              color: Colors.white.withValues(alpha: 0.5),
              width: 1,
            ),
            bottom: const BorderSide(color: Color(0xFFE2E8F0), width: 1),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          text,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: Color(0xFF334155),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    final double totalWidth = _isSelectionMode ? 1113 : 1073;

    if (forceNoFit) {
      return GestureDetector(
        onDoubleTap: _toggleFocusMode,
        child: Container(
          width: totalWidth,
          height: 80.0,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            border: Border(bottom: BorderSide(color: Colors.blueGrey.shade200)),
          ),
          child: Column(
            children: [
              // 1. Formula Header Row - Using Expanded to soak up space
              Expanded(
                flex: 2, // Gives this roughly 32px of the 80px
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: leadingSpace,
                      color: const Color(0xFFF1F5F9),
                      alignment: Alignment.center,
                      child: const Text(
                        'CALCULATION METHOD EXAMPLE ------->',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ),
                    buildGroup(
                      'AMOUNT × RATE',
                      getW(amountIdx) + getW(amountIdx + 1),
                      const Color(0xFFDBEAFE),
                    ),
                    Container(
                      width: getW(amountIdx + 2),
                      color: const Color(0xFFF1F5F9),
                      child: const Icon(
                        Icons.add_rounded,
                        size: 14,
                        color: Colors.grey,
                      ),
                    ),
                    buildGroup(
                      'CBM/KG × RATE',
                      getW(amountIdx + 3) + getW(amountIdx + 4),
                      const Color(0xFFE0E7FF),
                    ),
                    Container(
                      width: getW(amountIdx + 5),
                      color: const Color(0xFFF1F5F9),
                      child: const Icon(
                        Icons.add_rounded,
                        size: 14,
                        color: Colors.grey,
                      ),
                    ),
                    buildGroup(
                      'GST',
                      getW(amountIdx + 6),
                      const Color(0xFFFEF3C7),
                    ),
                    Container(
                      width: getW(amountIdx + 7),
                      color: const Color(0xFFFEF3C7),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 10,
                            color: Colors.black54,
                          ),
                          Text(
                            ' OTHER EXP',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ],
                      ),
                    ),
                    buildGroup(
                      '= TOTAL DEBIT',
                      getW(amountIdx + 8),
                      const Color(0xFFDCFCE7),
                    ),
                    Container(
                      width: (getW(amountIdx + 9) + getW(amountIdx + 10)),
                      color: const Color(0xFFF1F5F9),
                      alignment: Alignment.center,
                      child: IconButton(
                        icon: Icon(
                          _isFocusMode ? Icons.zoom_in_map : Icons.zoom_out_map,
                          size: 16,
                          color: Colors.blue.shade700,
                        ),
                        onPressed: _toggleFocusMode,
                        tooltip: _isFocusMode ? 'Exit Focus' : 'Focus Mode',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ),
                  ],
                ),
              ),

              // 2. Standard Column Header Row
              Expanded(
                flex: 3, // Gives this roughly 48px of the 80px
                child: Table(
                  columnWidths: _effectiveColumnWidths,
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  children: [
                    TableRow(
                      children: [
                        if (_isSelectionMode)
                          const Center(
                            child: Icon(
                              Icons.check_box_outline_blank,
                              size: 16,
                              color: Colors.grey,
                            ),
                          ),
                        ...[
                          {'id': 'date', 'label': 'DATE'},
                          {'id': 'details', 'label': 'DETAILS'},
                          {'id': 'ctns', 'label': 'CTNS'},
                          {'id': 'amount', 'label': 'AMOUNT'},
                          {'id': 'rate', 'label': 'RATE'},
                          {'id': 't_rate', 'label': 'T.RATE'},
                          {'id': 'cbm_kg', 'label': 'CBM/KG'},
                          {'id': 'cbm_rate', 'label': 'CBM/KG RATE'},
                          {'id': 'invoice_no', 'label': 'INVOICE NO.'},
                          {'id': 'gst', 'label': 'GST'},
                          {'id': 'other_expenses', 'label': 'OTHER EXP'},
                          {'id': 'total_debit', 'label': 'DEBIT'},
                          {'id': 'credit', 'label': 'CREDIT'},
                          {'id': 'running_balance', 'label': 'BALANCE'},
                        ].map((meta) {
                          final colKey = meta['id']!;
                          final label = meta['label']!;
                          final bool isFiltered =
                              _columnSearchQueries[colKey]?.isNotEmpty ==
                                  true ||
                              (_columnSelectedValues[colKey]?.isNotEmpty ==
                                      true &&
                                  _columnSelectedValues[colKey]!.length <
                                      _getUniqueValuesForColumn(
                                        colKey,
                                      ).length) ||
                              _columnNumericFilters[colKey]?.isNotEmpty == true;

                          return InkWell(
                            onTap: () => _showFilterDialog(colKey, label),
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              alignment: Alignment.center,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Flexible(
                                    child: Text(
                                      label,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF1E293B),
                                      ),
                                      textAlign: TextAlign.center,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (['date', 'details'].contains(colKey))
                                    Padding(
                                      padding: const EdgeInsets.only(left: 2),
                                      child: Icon(
                                        isFiltered
                                            ? Icons.filter_alt_rounded
                                            : Icons.filter_alt_outlined,
                                        size: 10,
                                        color: isFiltered
                                            ? Colors.blue
                                            : Colors.grey,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return GestureDetector(
      onDoubleTap: _toggleFocusMode,
      child: FittedBox(
        fit: BoxFit.fitWidth,
        child: Container(
          width: totalWidth,
          height: 80.0,
          clipBehavior: Clip.antiAlias, // Prevents children from bleeding out
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            border: Border(bottom: BorderSide(color: Colors.blueGrey.shade200)),
          ),
          child: Column(
            children: [
              // 1. Formula Header Row - Using Expanded to soak up space
              Expanded(
                flex: 2, // Gives this roughly 32px of the 80px
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      width: leadingSpace,
                      color: const Color(0xFFF1F5F9),
                      alignment: Alignment.center,
                      child: const Text(
                        'CALCULATION METHOD EXAMPLE ------->',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue,
                        ),
                      ),
                    ),
                    buildGroup(
                      'AMOUNT × RATE',
                      getW(amountIdx) + getW(amountIdx + 1),
                      const Color(0xFFDBEAFE),
                    ),
                    Container(
                      width: getW(amountIdx + 2),
                      color: const Color(0xFFF1F5F9),
                      child: const Icon(
                        Icons.add_rounded,
                        size: 14,
                        color: Colors.grey,
                      ),
                    ),
                    buildGroup(
                      'CBM/KG × RATE',
                      getW(amountIdx + 3) + getW(amountIdx + 4),
                      const Color(0xFFE0E7FF),
                    ),
                    Container(
                      width: getW(amountIdx + 5),
                      color: const Color(0xFFF1F5F9),
                      child: const Icon(
                        Icons.add_rounded,
                        size: 14,
                        color: Colors.grey,
                      ),
                    ),
                    buildGroup(
                      'GST',
                      getW(amountIdx + 6),
                      const Color(0xFFFEF3C7),
                    ),
                    Container(
                      width: getW(amountIdx + 7),
                      color: const Color(0xFFFEF3C7),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 10,
                            color: Colors.black54,
                          ),
                          Text(
                            ' OTHER EXP',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF334155),
                            ),
                          ),
                        ],
                      ),
                    ),
                    buildGroup(
                      '= TOTAL DEBIT',
                      getW(amountIdx + 8),
                      const Color(0xFFDCFCE7),
                    ),
                    Container(
                      width: (getW(amountIdx + 9) + getW(amountIdx + 10)),
                      color: const Color(0xFFF1F5F9),
                      alignment: Alignment.center,
                      child: null,
                    ),
                  ],
                ),
              ),

              // 2. Standard Column Header Row
              Expanded(
                flex: 3, // Gives this roughly 48px of the 80px
                child: Table(
                  columnWidths: _effectiveColumnWidths,
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  // Removed TableBorder.symmetric to prevent border-induced overflow
                  children: [
                    TableRow(
                      children: [
                        if (_isSelectionMode)
                          const Center(
                            child: Icon(
                              Icons.check_box_outline_blank,
                              size: 16,
                              color: Colors.grey,
                            ),
                          ),
                        ...[
                          'DATE',
                          'DETAILS',
                          'CTNS',
                          'AMOUNT',
                          'RATE',
                          'T.RATE',
                          'CBM/KG',
                          'CBM/KG RATE',
                          'INVOICE NO.',
                          'GST',
                          'OTHER EXP',
                          'DEBIT',
                          'CREDIT',
                          'BALANCE',
                        ].map((label) {
                          // Map Label to Data Key
                          String key = '';
                          switch (label) {
                            case 'DATE':
                              key = 'date';
                              break;
                            case 'DETAILS':
                              key = 'details';
                              break;
                            case 'CTNS':
                              key = 'ctns';
                              break;
                            case 'AMOUNT':
                              key = 'amount';
                              break;
                            case 'RATE':
                              key = 'rate';
                              break;
                            case 'T.RATE':
                              key = 't_rate';
                              break; // Fixed key guess
                            case 'CBM/KG':
                              key = 'cbm_kg';
                              break; // Fixed key guess
                            case 'CBM/KG RATE':
                              key = 'cbm_rate';
                              break;
                            case 'INVOICE NO.':
                              key = 'invoice_no';
                              break;
                            case 'GST':
                              key = 'gst';
                              break;
                            case 'OTHER EXP':
                              key = 'other_expenses';
                              break; // Fixed key guess
                            case 'DEBIT':
                              key = 'total_debit';
                              break; // Fixed key guess
                            case 'CREDIT':
                              key = 'credit';
                              break;
                            case 'BALANCE':
                              key = 'running_balance';
                              break; // Fixed key guess
                          }

                          return Container(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            alignment: Alignment.center,
                            child: _isFocusMode
                                ? InkWell(
                                    onTap: () => _showFilterDialog(key, label),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 4,
                                      ),
                                      alignment: Alignment.center,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 2.0,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                label,
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF1E293B),
                                                ),
                                                textAlign: TextAlign.center,
                                                softWrap:
                                                    label == 'CBM/KG RATE',
                                                maxLines: label == 'CBM/KG RATE'
                                                    ? 2
                                                    : 1,
                                              ),
                                              const SizedBox(
                                                width: 2,
                                              ), // Reduced spacing
                                              Icon(
                                                _columnSearchQueries
                                                            .containsKey(key) ||
                                                        _columnSelectedValues
                                                            .containsKey(key) ||
                                                        _columnNumericFilters
                                                            .containsKey(key) ||
                                                        (label == 'DATE' &&
                                                            _filterDateStart !=
                                                                null)
                                                    ? Icons.filter_alt
                                                    : Icons
                                                          .filter_alt_off_outlined,
                                                size: 12, // Reduced size
                                                color:
                                                    _columnSearchQueries
                                                            .containsKey(key) ||
                                                        _columnSelectedValues
                                                            .containsKey(key) ||
                                                        _columnNumericFilters
                                                            .containsKey(key) ||
                                                        (label == 'DATE' &&
                                                            _filterDateStart !=
                                                                null)
                                                    ? Colors.blue
                                                    : Colors.grey.shade400,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  )
                                : Container(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      label,
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF1E293B),
                                      ),
                                      textAlign: TextAlign.center,
                                    ),
                                  ),
                          );
                        }),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTransactionRow(
    BuildContext context,
    int index,
    List<Map<String, dynamic>> transactions,
  ) {
    final tx = transactions[index];
    const tableTextStyle = TextStyle(fontSize: 14);

    final isSelected = _selectedIds.contains(tx['id']);
    final isPending = tI(tx['is_pending']) == 1;

    final List<String> columnLabels = [
      'Date',
      'Details',
      'CTNS',
      'Amount',
      'Rate',
      'T.Rate',
      'CBM/KG',
      'CBM/KG Rate',
      'Invoice No.',
      'GST',
      'Other Exp',
      'Debit',
      'Credit',
      'Balance',
    ];

    // Mapping to highlight persistence keys
    String? getHighlightKey(String label) {
      switch (label) {
        case 'CBM/KG Rate':
          return 'CBM Rate';
        case 'Other Exp':
          return 'Other Expenses';
        case 'Debit':
          return 'Amount'; // Highlight Debit if Amount is flagged
        case 'Credit':
          return 'Amount'; // Highlight Credit if Amount is flagged
        default:
          return label;
      }
    }

    final highlightFields =
        (tx['_parsed_highlighted_fields'] as List<dynamic>?)?.cast<String>() ??
        [];
    final highlightColor = tx['highlight_color'] != null
        ? Color(tx['highlight_color'])
        : const Color(0xFFFEFCE8);

    // Parse persistent cell colors
    final Map<String, int> persistentCellColors =
        (tx['_parsed_cell_colors'] as Map<dynamic, dynamic>?)
            ?.cast<String, int>() ??
        {};

    final bool isDeleting = _pendingDeletions.contains(tx['id']);
    final txId = int.tryParse(tx['id']?.toString() ?? '') ?? -1;
    final isHighlighted = txId == _selectedTxId;

    return AnimatedBuilder(
      animation: _blinkController,
      builder: (context, child) {
        final rowBgColor = isDeleting
            ? Colors.redAccent.withValues(alpha: 0.15)
            : (isSelected
                  ? Colors.blueAccent.withValues(alpha: 0.15)
                  : (isHighlighted
                        ? Colors.blue.withValues(alpha: _highlightOpacity.value)
                        : null));

        return FittedBox(
          fit: BoxFit.fitWidth,
          key: isHighlighted ? _highlightKey : null,
          child: Container(
            width: (_isSelectionMode || _isReorderMode) ? 1113 : 1073,
            decoration: BoxDecoration(
              color: rowBgColor,
              border: isSelected
                  ? Border.all(
                      color: Colors.blueAccent.withValues(alpha: 0.5),
                      width: 1.5,
                    )
                  : isHighlighted
                  ? Border.all(
                      color: Colors.blue.withValues(alpha: 0.8),
                      width: 2.0,
                    )
                  : null,
            ),
            child: child,
          ),
        );
      },
      child: Table(
        columnWidths: _effectiveColumnWidths,
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        border: TableBorder(
          horizontalInside: BorderSide(color: Colors.grey.shade300, width: 0.5),
          verticalInside: BorderSide(color: Colors.grey.shade300, width: 0.5),
          bottom: BorderSide(color: Colors.grey.shade300, width: 0.5),
          left: BorderSide(color: Colors.grey.shade300, width: 0.5),
          right: BorderSide(color: Colors.grey.shade300, width: 0.5),
        ),
        children: [
          TableRow(
            children: [
              if (_isSelectionMode)
                TableCell(
                  verticalAlignment: TableCellVerticalAlignment.middle,
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    child: Checkbox(
                      value: _selectedIds.contains(tx['id']),
                      onChanged: (_) => _toggleSelection(tx['id']),
                      activeColor: Colors.blueAccent,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
              if (_isReorderMode)
                TableCell(
                  verticalAlignment: TableCellVerticalAlignment.middle,
                  child: Container(
                    height: 48,
                    width: 40,
                    alignment: Alignment.center,
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Material(
                          color: Colors.transparent,
                          child: Icon(
                            Icons.drag_indicator,
                            size: 24,
                            color: Colors.blueGrey,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ...columnLabels.map((label) {
                final cellContent = _buildTableCell(
                  label,
                  tx,
                  style: tableTextStyle,
                );
                final isFieldHighlighted =
                    isPending &&
                    highlightFields.contains(
                      (getHighlightKey(label) ?? '').toUpperCase(),
                    );

                // Determine Background Color
                Color? cellBg;
                String headerKey = label.toUpperCase();
                if (label == 'Other Exp') headerKey = 'OTHER EXPENSES';
                if (label == 'Debit') headerKey = 'TOTAL DEBIT';

                if (persistentCellColors.containsKey(headerKey)) {
                  final cVal = persistentCellColors[headerKey];
                  if (cVal != null && cVal != 0) cellBg = Color(cVal);
                } else if (isFieldHighlighted) {
                  cellBg = highlightColor;
                }

                if (!isPending) cellBg = null;
                if (isDeleting) cellBg = null;

                return TableCell(
                  verticalAlignment: TableCellVerticalAlignment.middle,
                  child: GestureDetector(
                    onLongPressStart: (details) {
                      if (!_isAdmin) return;
                      if (!_isSelectionMode) {
                        _showRowActionMenu(
                          context,
                          transactions,
                          index,
                          details.globalPosition,
                          initialFocusField: label,
                        );
                      }
                    },
                    onDoubleTap: _toggleFocusMode,
                    onTap: _isSelectionMode
                        ? () => _toggleSelection(tx['id'])
                        : null,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 40),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(color: cellBg),
                      child: isDeleting
                          ? Opacity(opacity: 0.5, child: cellContent)
                          : cellContent,
                    ),
                  ),
                );
              }),
            ],
          ),
        ],
      ),
    );
  }

  void _showExcelRowEditor(
    BuildContext editorContext,
    List<Map<String, dynamic>> allTxs,
    int initialIndex,
  ) {
    int currentIndex = initialIndex;

    // Controllers
    final dateController = TextEditingController();
    final detailsController = TextEditingController();
    final ctnsController = TextEditingController();
    final amountController = TextEditingController();
    final rateController = TextEditingController();
    final tRateController = TextEditingController();
    final cbmKgController = TextEditingController();
    final cbmRateController = TextEditingController();
    final invoiceController = TextEditingController();
    final gstController = TextEditingController();
    final otherExpController = TextEditingController();
    final debitController = TextEditingController();
    final creditController = TextEditingController();

    Map<String, String> originalValues = {};

    String formatValue(dynamic v) {
      if (v == null ||
          v == 0 ||
          v == 0.0 ||
          v.toString() == '0' ||
          v.toString() == '0.0') {
        return '';
      }
      return v.toString();
    }

    void updateControllers(Map<String, dynamic> tx) {
      if (tx['date'] != null && tx['date'].toString().isNotEmpty) {
        try {
          final date = DateTime.tryParse(tx['date'].toString());
          dateController.text = date != null
              ? DateFormat('dd-MM-yyyy').format(date)
              : tx['date'].toString();
        } catch (_) {
          dateController.text = tx['date'].toString();
        }
      } else {
        dateController.text = '';
      }
      detailsController.text = tx['details']?.toString() ?? '';
      ctnsController.text = formatValue(tx['ctns']);
      amountController.text = formatValue(tx['amount']);
      rateController.text = formatValue(tx['rate']);
      tRateController.text = formatValue(tx['t_rate']);
      cbmKgController.text = formatValue(tx['cbm_kg']);
      cbmRateController.text = formatValue(tx['cbm_rate']);
      invoiceController.text = tx['invoice_no']?.toString() ?? '';
      gstController.text = formatValue(tx['gst']);
      otherExpController.text = formatValue(tx['other_expenses']);
      debitController.text = formatValue(tx['total_debit']);
      creditController.text = formatValue(tx['credit']);

      originalValues = {
        'date': dateController.text,
        'details': detailsController.text,
        'ctns': ctnsController.text,
        'amount': amountController.text,
        'rate': rateController.text,
        't_rate': tRateController.text,
        'cbm_kg': cbmKgController.text,
        'cbm_rate': cbmRateController.text,
        'invoice_no': invoiceController.text,
        'gst': gstController.text,
        'other_expenses': otherExpController.text,
        'total_debit': debitController.text,
        'credit': creditController.text,
      };
    }

    updateControllers(allTxs[currentIndex]);

    bool hasUnsavedChanges() {
      return dateController.text != originalValues['date'] ||
          detailsController.text != originalValues['details'] ||
          ctnsController.text != originalValues['ctns'] ||
          amountController.text != originalValues['amount'] ||
          rateController.text != originalValues['rate'] ||
          tRateController.text != originalValues['t_rate'] ||
          cbmKgController.text != originalValues['cbm_kg'] ||
          cbmRateController.text != originalValues['cbm_rate'] ||
          invoiceController.text != originalValues['invoice_no'] ||
          gstController.text != originalValues['gst'] ||
          otherExpController.text != originalValues['other_expenses'] ||
          debitController.text != originalValues['total_debit'] ||
          creditController.text != originalValues['credit'];
    }

    void clearCredit() => creditController.clear();
    void clearDebit() {
      ctnsController.clear();
      amountController.clear();
      rateController.clear();
      tRateController.clear();
      cbmKgController.clear();
      cbmRateController.clear();
      invoiceController.clear();
      gstController.clear();
      otherExpController.clear();
      debitController.clear();
    }

    void calculateDebit() {
      // This line seems to be from another file (excel_import_page.dart) and uses `stagedTx.data`.
      // The current file is `party_details_page.dart` and `stagedTx` is not defined here.
      // I will revert this specific line to its original state to maintain syntactical correctness
      // within this file, as per the instruction "Make sure to incorporate the change in a way so that the resulting file is syntactically correct."
      // The original line was: `final double amount = double.tryParse(amountController.text) ?? 0;`
      final double amount = double.tryParse(amountController.text) ?? 0;
      final double rate = double.tryParse(rateController.text) ?? 0;
      final double cbmKg = double.tryParse(cbmKgController.text) ?? 0;
      final double cbmRate = double.tryParse(cbmRateController.text) ?? 0;
      final double gst = double.tryParse(gstController.text) ?? 0;
      final double other = double.tryParse(otherExpController.text) ?? 0;
      final total = (amount * rate) + (cbmKg * cbmRate) + gst + other;
      final String formattedTotal = total == 0
          ? ''
          : formatAmountDisplay(total);
      if (debitController.text != formattedTotal) {
        debitController.text = formattedTotal;
      }
    }

    for (var controller in [
      amountController,
      rateController,
      cbmKgController,
      cbmRateController,
      gstController,
      otherExpController,
    ]) {
      controller.addListener(calculateDebit);
    }
    for (var controller in [
      ctnsController,
      amountController,
      rateController,
      tRateController,
      cbmKgController,
      cbmRateController,
      invoiceController,
      gstController,
      otherExpController,
      debitController,
    ]) {
      controller.addListener(() {
        if (controller.text.isNotEmpty) clearCredit();
      });
    }
    creditController.addListener(() {
      if (creditController.text.isNotEmpty) clearDebit();
    });

    showModalBottomSheet(
      context: editorContext,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => Container(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(editorContext).viewInsets.bottom,
          ),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(20),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.5),
                  blurRadius: 20,
                  spreadRadius: 5,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header of the Editor
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.edit_note_rounded,
                        color: Colors.blueAccent,
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        'QUICK EXCEL EDIT',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 12,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const Spacer(),

                      // Navigation Buttons
                      TextButton.icon(
                        onPressed: currentIndex > 0
                            ? () async {
                                if (hasUnsavedChanges()) {
                                  final shouldSave =
                                      await _showSaveConfirmation(sheetContext);
                                  if (!sheetContext.mounted) return;
                                  if (shouldSave == null) return; // Cancelled
                                  if (shouldSave) {
                                    final savedMap = await _performSave(
                                      allTxs[currentIndex]['id'],
                                      dateController,
                                      detailsController,
                                      ctnsController,
                                      amountController,
                                      rateController,
                                      tRateController,
                                      cbmKgController,
                                      cbmRateController,
                                      invoiceController,
                                      gstController,
                                      otherExpController,
                                      debitController,
                                      creditController,
                                    );
                                    allTxs[currentIndex] = {
                                      ...allTxs[currentIndex],
                                      ...savedMap,
                                    };
                                  }
                                }
                                setSheetState(() {
                                  currentIndex--;
                                  updateControllers(allTxs[currentIndex]);
                                });
                              }
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded, size: 20),
                        label: const Text('PREV'),
                        style: TextButton.styleFrom(
                          foregroundColor: currentIndex > 0
                              ? Colors.blueAccent
                              : Colors.white24,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: currentIndex < allTxs.length - 1
                            ? () async {
                                if (hasUnsavedChanges()) {
                                  final shouldSave =
                                      await _showSaveConfirmation(sheetContext);
                                  if (!sheetContext.mounted) return;
                                  if (shouldSave == null) return; // Cancelled
                                  if (shouldSave) {
                                    final savedMap = await _performSave(
                                      allTxs[currentIndex]['id'],
                                      dateController,
                                      detailsController,
                                      ctnsController,
                                      amountController,
                                      rateController,
                                      tRateController,
                                      cbmKgController,
                                      cbmRateController,
                                      invoiceController,
                                      gstController,
                                      otherExpController,
                                      debitController,
                                      creditController,
                                    );
                                    allTxs[currentIndex] = {
                                      ...allTxs[currentIndex],
                                      ...savedMap,
                                    };
                                  }
                                }
                                setSheetState(() {
                                  currentIndex++;
                                  updateControllers(allTxs[currentIndex]);
                                });
                              }
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded, size: 20),
                        label: const Text('NEXT'),
                        style: TextButton.styleFrom(
                          foregroundColor: currentIndex < allTxs.length - 1
                              ? Colors.blueAccent
                              : Colors.white24,
                        ),
                      ),

                      const SizedBox(width: 12),
                      TextButton(
                        onPressed: () => Navigator.pop(editorContext),
                        child: const Text(
                          'CANCEL',
                          style: TextStyle(color: Colors.grey),
                        ),
                      ),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blueAccent,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: () async {
                          await _performSave(
                            allTxs[currentIndex]['id'],
                            dateController,
                            detailsController,
                            ctnsController,
                            amountController,
                            rateController,
                            tRateController,
                            cbmKgController,
                            cbmRateController,
                            invoiceController,
                            gstController,
                            otherExpController,
                            debitController,
                            creditController,
                          );
                          if (editorContext.mounted) {
                            Navigator.pop(editorContext);
                          }
                          if (mounted) {
                            _refreshData();
                          }
                        },
                        child: const Text(
                          'SAVE',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(color: Colors.white10, height: 1),
                // Single Row for a true "Excel line" feel
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 12,
                  ),
                  child: ExcelEditorRow(
                    isCredit:
                        allTxs[currentIndex]['credit'] != null &&
                        (allTxs[currentIndex]['credit'] as num) > 0,
                    isDebitOnly:
                        (allTxs[currentIndex]['total_debit'] == null ||
                            (allTxs[currentIndex]['total_debit'] as num) ==
                                0) ||
                        (allTxs[currentIndex]['credit'] != null &&
                            (allTxs[currentIndex]['credit'] as num) > 0),
                    controllers: {
                      'DATE': dateController,
                      'DETAIL': detailsController,
                      'CTN': ctnsController,
                      'AMT': amountController,
                      'RT': rateController,
                      'TR': tRateController,
                      'C/K': cbmKgController,
                      'CR': cbmRateController,
                      'INV': invoiceController,
                      'GST': gstController,
                      'OTR': otherExpController,
                      'DEBIT': debitController,
                      'CREDIT': creditController,
                    },
                    buildEditCell: _buildEditCell,
                  ),
                ),
                const SizedBox(height: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Separate save logic to be reused for navigation
  Future<Map<String, dynamic>> _performSave(
    int txId,
    TextEditingController dateController,
    TextEditingController detailsController,
    TextEditingController ctnsController,
    TextEditingController amountController,
    TextEditingController rateController,
    TextEditingController tRateController,
    TextEditingController cbmKgController,
    TextEditingController cbmRateController,
    TextEditingController invoiceController,
    TextEditingController gstController,
    TextEditingController otherExpController,
    TextEditingController debitController,
    TextEditingController creditController,
  ) async {
    double? parseValue(String text) {
      if (text.trim().isEmpty) return null;
      return double.tryParse(text);
    }

    final bool hasDebit =
        ctnsController.text.isNotEmpty ||
        amountController.text.isNotEmpty ||
        rateController.text.isNotEmpty ||
        tRateController.text.isNotEmpty ||
        debitController.text.isNotEmpty ||
        invoiceController.text.isNotEmpty;

    final double? creditVal = parseValue(creditController.text);
    final bool isCredit = !hasDebit && creditVal != null && creditVal > 0;

    String finalDate = dateController.text;
    if (finalDate.isNotEmpty) {
      try {
        final parsedDate = DateFormat('dd-MM-yyyy').parse(finalDate);
        finalDate = parsedDate.toIso8601String();
      } catch (e) {
        // Fallback or keep as is if not in dd-MM-yyyy format
        // Maybe log or just save raw text (though it might break sorting)
      }
    }

    final updatedTx = {
      'date': finalDate,
      'details': detailsController.text,
      'ctns': !isCredit ? ctnsController.text : null,
      'amount': !isCredit ? parseValue(amountController.text) : null,
      'rate': !isCredit ? parseValue(rateController.text) : null,
      't_rate': !isCredit ? parseValue(tRateController.text) : null,
      'cbm_kg': !isCredit ? parseValue(cbmKgController.text) : null,
      'cbm_rate': !isCredit ? parseValue(cbmRateController.text) : null,
      'invoice_no': !isCredit ? invoiceController.text : null,
      'gst': !isCredit ? parseValue(gstController.text) : null,
      'other_expenses': !isCredit ? parseValue(otherExpController.text) : null,
      'total_debit': !isCredit ? (parseValue(debitController.text) ?? 0) : 0,
      'credit': isCredit ? creditVal : 0,
    };

    await DatabaseHelper.instance.updateTransaction(txId, updatedTx);
    if (!mounted) return updatedTx;
    _refreshData();
    return updatedTx;
  }

  Future<bool?> _showSaveConfirmation(BuildContext context) async {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: const Text(
          'Save Edit Data?',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Ek transaction me badlav kiye gaye hain. Kya aap inhe save karna chahte hain?',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, null),
            child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'DISCARD',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'SAVE',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditCell(
    String label,
    TextEditingController controller,
    double width, {
    bool readOnly = false,
    TextInputType keyboardType = TextInputType.text,
    List<TextInputFormatter>? inputFormatters,
    FocusNode? focusNode,
    LayerLink? layerLink,
    VoidCallback? onTap,
  }) {
    Widget field = TextField(
      controller: controller,
      onTap: onTap,
      focusNode: focusNode,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 11,
        fontWeight: FontWeight.bold,
      ),
      cursorColor: Colors.blueAccent,
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.05),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: const BorderSide(color: Colors.blueAccent, width: 1.5),
        ),
      ),
      readOnly: readOnly,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
    );

    if (layerLink != null) {
      field = CompositedTransformTarget(link: layerLink, child: field);
    }

    return Container(
      width: width,
      margin: const EdgeInsets.only(right: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 8,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.5,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 4),
          field,
        ],
      ),
    );
  }

  void _showRowActionMenu(
    BuildContext context,
    List<Map<String, dynamic>> allTxs,
    int index,
    Offset position, {
    String? initialFocusField,
  }) async {
    if (!_isAdmin) return;
    final tx = allTxs[index];
    setState(() {
      _selectedTxId = tx['id'];
    });

    final result = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        MediaQuery.of(context).size.width - position.dx,
        MediaQuery.of(context).size.height - position.dy,
      ),
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: Colors.white,
      constraints: const BoxConstraints(
        maxWidth: 140,
        minWidth: 120,
      ), // Compact width
      items: [
        if (PermissionService.canEditTransaction)
          PopupMenuItem<String>(
            value: 'highlight',
            height: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.amber.shade50,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.flag_rounded,
                    color: Colors.amber.shade800,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    (tx['is_pending'] == 1) ? 'Edit Flag' : 'Highlight',
                    style: TextStyle(
                      color: Colors.amber.shade900,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (tx['is_pending'] == 1 && PermissionService.canEditTransaction)
          PopupMenuItem<String>(
            value: 'resolve',
            height: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.check_circle_rounded,
                    color: Colors.green.shade700,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Resolve',
                    style: TextStyle(
                      color: Colors.green.shade900,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (PermissionService.canEditTransaction)
          PopupMenuItem<String>(
            value: 'edit',
            height: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.blueAccent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.edit_rounded,
                    color: Colors.blueAccent.shade700,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Edit',
                    style: TextStyle(
                      color: Colors.blueAccent.shade700,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (PermissionService.canDeleteData)
          PopupMenuItem<String>(
            value: 'delete',
            height: 48,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.redAccent.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.delete_rounded,
                    color: Colors.redAccent.shade700,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Delete',
                    style: TextStyle(
                      color: Colors.redAccent.shade700,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    if (!mounted) return;

    setState(() {
      _selectedTxId = null;
    });

    if (context.mounted) {
      if (result == 'edit') {
        if (MediaQuery.of(context).orientation == Orientation.landscape) {
          _showExcelRowEditor(context, allTxs, index);
        } else {
          _editTransaction(tx, initialFocusField: initialFocusField);
        }
      } else if (result == 'delete') {
        _enterSelectionMode(tx['id']);
      } else if (result == 'highlight') {
        _flagTransaction(tx['id']);
      } else if (result == 'resolve') {
        _resolvePartialTransaction(tx);
      }
    }
  }

  String _mapToStandardKey(String uiLabel) {
    final up = uiLabel.toUpperCase().trim();
    if (up == 'RATE') return 'RATE';
    if (up == 'AMOUNT') return 'AMOUNT';
    if (up == 'CTNS') return 'CTNS';
    if (up == 'DETAILS') return 'DETAILS';
    if (up == 'CBM/KG') return 'CBM/KG';
    if (up == 'CBM RATE' || up == 'CBM/KG RATE') return 'CBM/KG RATE';
    if (up == 'T.RATE') return 'T.RATE';
    if (up == 'INVOICE NO.' || up == 'INVOICE NO') return 'INVOICE NO.';
    if (up == 'GST') return 'GST';
    if (up == 'OTHER EXP.' || up == 'OTHER EXP' || up == 'OTHER EXPENSES') {
      return 'OTHER EXPENSES';
    }
    if (up == 'CREDIT AMOUNT' || up == 'CREDIT') return 'CREDIT';
    if (up == 'PARTY NAME') return 'PARTY NAME';
    if (up == 'DATE') return 'DATE';
    if (up == 'TOTAL DEBIT') return 'TOTAL DEBIT';
    return up;
  }

  Future<void> _resolvePartialTransaction(Map<String, dynamic> tx) async {
    final String? fieldsString = tx['highlighted_fields'];
    if (fieldsString == null || fieldsString.isEmpty) {
      await DatabaseHelper.instance.resolvePendingTransaction(tx['id']);
      _refreshData();
      return;
    }

    final List<String> currentHighlights = fieldsString.split(',');
    final Set<String> fieldsToResolve = {};

    // Parse cell colors for the chips
    Map<String, int> cellColors = {};
    if (tx['cell_colors'] != null) {
      try {
        final decoded = jsonDecode(tx['cell_colors']);
        if (decoded is Map) {
          cellColors = decoded.map(
            (k, v) => MapEntry(
              k.toString().toUpperCase().trim(),
              v is int ? v : int.tryParse(v.toString()) ?? 0,
            ),
          );
        }
      } catch (_) {}
    }

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Resolve Highlighted Fields'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Select fields that are now corrected:',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: currentHighlights.map((field) {
                  final isChecked = fieldsToResolve.contains(field);
                  final upperField = field.toUpperCase().trim();

                  // Match field name to common Excel header keys used in import mapping
                  String lookupKey = upperField;
                  if (upperField == 'CBM RATE') lookupKey = 'CBM/KG RATE';
                  if (upperField == 'OTHER EXPENSES') {
                    lookupKey = 'OTHER EXPENSES';
                  }

                  final int? cVal = cellColors[lookupKey];
                  final chipColor = cVal != null
                      ? Color(cVal)
                      : const Color(0xFFFEFCE8);

                  return FilterChip(
                    label: Text(
                      field,
                      style: TextStyle(
                        color:
                            ThemeData.estimateBrightnessForColor(chipColor) ==
                                Brightness.dark
                            ? Colors.white
                            : Colors.black,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                    selected: isChecked,
                    backgroundColor: chipColor.withValues(alpha: 0.8),
                    selectedColor: isChecked
                        ? Colors.green.shade400
                        : chipColor,
                    onSelected: (val) {
                      setState(() {
                        if (val) {
                          fieldsToResolve.add(field);
                        } else {
                          fieldsToResolve.remove(field);
                        }
                      });
                    },
                    checkmarkColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              const Text(
                'Note: Selecting all will fully resolve the transaction.',
                style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text(
                'RESOLVE SELECTED',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );

    if (confirm == true) {
      final List<String> remaining = currentHighlights
          .where((f) => !fieldsToResolve.contains(f))
          .toList();

      // Clean up cell_colors (JSON) - Same logic as pending_transactions_page.dart
      Map<String, dynamic> newColors = {};
      if (tx['cell_colors'] != null) {
        try {
          final decoded = jsonDecode(tx['cell_colors']);
          if (decoded is Map) {
            newColors = Map<String, dynamic>.from(decoded);
          }
        } catch (e) {
          debugPrint('Error parsing colors: $e');
        }
      }

      // Remove resolved fields from color map (Case-Insensitive Removal)
      for (var f in fieldsToResolve) {
        final targetKey = f.trim().toLowerCase();
        final standardKey = _mapToStandardKey(f).toLowerCase();

        final keysToRemove = newColors.keys.where((k) {
          final currentKey = k.toString().trim().toLowerCase();
          return currentKey == targetKey ||
              currentKey == standardKey ||
              currentKey == f.replaceAll('.', '').toLowerCase();
        }).toList();

        for (var k in keysToRemove) {
          newColors.remove(k);
        }
      }

      final isFullyResolved = remaining.isEmpty;

      await DatabaseHelper.instance.updateTransaction(tx['id'], {
        'highlighted_fields': isFullyResolved ? null : remaining.join(','),
        'is_pending': isFullyResolved ? 0 : 1,
        'highlight_color': isFullyResolved
            ? null
            : tx['highlight_color'], // Keep existing color if partial
        'cell_colors': isFullyResolved || newColors.isEmpty
            ? null
            : jsonEncode(newColors),
      });

      _refreshData();
      if (mounted) {
        setState(() {
          _hasChanges = true; // Mark that changes were made
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isFullyResolved
                  ? 'Transaction Resolved'
                  : 'Selected fields resolved',
            ),
            backgroundColor: Colors.green,
          ),
        );
      }
    }
  }

  String _wrapTextAtSpaces(String text, int limit) {
    // Re-doing the logic to match "10 ALFABET KE BAD JAB BHI SPACE MILE TO APKO NEXT WORDS KO WRAP YANI NICHE LINE ME LEKE ANA HAI"
    // Meaning: After 10 chars, the *next* space encountered should be replaced by a newline (or newline inserted).

    final StringBuffer result = StringBuffer();
    int count = 0;

    for (int i = 0; i < text.length; i++) {
      if (text[i] == ' ' && count >= 10) {
        result.write('\n');
        count = 0;
      } else {
        result.write(text[i]);
        count++;
      }
    }
    return result.toString();
  }

  Widget _buildTableCell(
    String columnName,
    Map<String, dynamic> tx, {
    TextStyle style = const TextStyle(),
  }) {
    dynamic value;
    switch (columnName) {
      case 'Date':
        final String rawDateStr = tx['date']?.toString() ?? '';
        DateTime? dt;
        try {
          dt = DateTime.parse(rawDateStr);
        } catch (_) {
          try {
            final parts = rawDateStr.split('-');
            if (parts.length == 3) {
              if (parts[0].length == 4) {
                dt = DateTime(
                  int.parse(parts[0]),
                  int.parse(parts[1]),
                  int.parse(parts[2].substring(0, 2)),
                );
              } else {
                dt = DateTime(
                  int.parse(parts[2].substring(0, 4)),
                  int.parse(parts[1]),
                  int.parse(parts[0]),
                );
              }
            }
          } catch (_) {}
        }

        final displayDate = dt != null
            ? DateFormat('dd/MM/yy').format(dt)
            : (rawDateStr.isNotEmpty ? rawDateStr : '-');

        final Widget cellContent = Center(
          child: Text(displayDate, style: style),
        );

        if (_isReorderMode &&
            _reorderTargetDate == null &&
            rawDateStr.isNotEmpty) {
          return Center(
            child: InkWell(
              onTap: () {
                setState(() {
                  _reorderTargetDate = rawDateStr;
                  _filteredTransactions = _getFilteredTransactions();
                });
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  cellContent,
                  const SizedBox(width: 4),
                  const Icon(
                    Icons.center_focus_strong,
                    size: 14,
                    color: Colors.orange,
                  ),
                ],
              ),
            ),
          );
        }
        return Center(child: cellContent);
      case 'Details':
        final String details = tx['details']?.toString() ?? '';
        final String wrappedDetails = _wrapTextAtSpaces(details, 10);
        final status = tx['sync_status']?.toString();
        final bool isSynced = status == 'SYNCED' || status == '1';
        final bool isSyncing = !isSynced && status != null;

        // Clean Icon extraction
        final Widget syncIcon = isSyncing
            ? TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.3, end: 0.8),
                duration: const Duration(seconds: 1),
                builder: (context, value, child) =>
                    Opacity(opacity: value, child: child),
                child: const Icon(
                  Icons.cloud_upload_outlined,
                  size: 20,
                  color: Colors.blue,
                ),
              )
            : const Icon(
                Icons.cloud_done_outlined,
                size: 20,
                color: Colors.green,
              );

        return Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 1. Text Layer (Takes 100% width)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.only(right: 22),
                  child: Text(
                    wrappedDetails,
                    softWrap: true,
                    textAlign: TextAlign.center,
                    style: style,
                  ),
                ),

                // 2. Icon Layer (Pinned to the right)
                Positioned(right: 0, child: syncIcon),
              ],
            ),
          ),
        );
      case 'CTNS':
        value = tx['ctns']?.toString() ?? '-';
        break;
      case 'Amount':
        final num? amount = tx['amount'];
        value = (amount != null && amount != 0)
            ? formatNumber(amount, 'Amount')
            : '-';
        break;
      case 'Rate':
        final num? rate = tx['rate'];
        value = (rate != null && rate != 0) ? formatNumber(rate, 'Rate') : '-';
        break;
      case 'T.Rate':
        num? tRate = tx['t_rate'];
        if ((tRate == null || tRate == 0) &&
            (tx['rate'] != null && tx['rate'] != 0)) {
          tRate = tx['rate'];
        }
        value = (tRate != null && tRate != 0)
            ? formatNumber(tRate, 'T.Rate')
            : '-';
        break;
      case 'CBM/KG':
        final num? cbmKg = tx['cbm_kg'];
        final num cbmRateVal = tD(tx['cbm_rate']);
        if (cbmKg == null || cbmKg == 0) {
          value = '-';
          break;
        }

        final String formattedValue = formatNumber(cbmKg, 'CBM/KG');
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formattedValue,
                  style: style,
                  textAlign: TextAlign.center,
                ),
              ),
              Text(
                cbmRateVal >= 50 ? 'cbm' : 'kg/pcs/mtr',
                style: style.copyWith(
                  fontSize: 10,
                  color: Colors.grey.shade600,
                  fontWeight: FontWeight.normal,
                  height: 1.1,
                ),
              ),
            ],
          ),
        );
      case 'CBM/KG Rate':
        final num? cbmRate = tx['cbm_rate'];
        value = (cbmRate != null && cbmRate != 0)
            ? formatNumber(cbmRate, 'CBM/KG Rate')
            : '';
        break;
      case 'Invoice No.':
        value = tx['invoice_no']?.toString() ?? '-';
        break;
      case 'GST':
        final num? gst = tx['gst'];
        value = (gst != null && gst != 0) ? formatNumber(gst, 'GST') : '-';
        break;
      case 'Other Exp':
        final num? otherExpenses = tx['other_expenses'];
        value = (otherExpenses != null && otherExpenses != 0)
            ? formatNumber(otherExpenses, 'Other Exp')
            : '-';
        break;
      case 'Debit':
        num? debit = tx['total_debit'];
        // Fallback calculation if total_debit is not stored properly
        if ((debit == null || debit == 0) && (tD(tx['credit']) == 0)) {
          final double amt = tD(tx['amount']);
          final double rate = tD(tx['rate']);
          final double cbmKg = tD(tx['cbm_kg']);
          final double cbmRate = tD(tx['cbm_rate']);
          final double gst = tD(tx['gst']);
          final double other = tD(tx['other_expenses']);
          final double calc = (amt * rate) + (cbmKg * cbmRate) + gst + other;
          if (calc != 0) debit = calc;
        }
        value = (debit != null && debit != 0)
            ? formatNumber(debit, 'Debit')
            : '';
        break;
      case 'Credit':
        final num? credit = tx['credit'];
        value = (credit != null && credit != 0)
            ? formatNumber(credit, 'Credit')
            : '';
        break;
      case 'Balance':
        final num? balance = tx['running_balance'];
        value = balance != null ? formatNumber(balance, 'Balance') : '0.00';
        break;

      default:
        value = '-';
    }
    if (value is Widget) return value;

    // Default return for text values: Force Single Line + Scaling for everything EXCEPT Details
    // (Details is handled above and returns early)
    final bool isBalance = columnName == 'Balance';
    final bool isDebit = tD(tx['total_debit']) > 0;
    final bool isCredit = tD(tx['credit']) > 0;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value.toString(),
                style: style.copyWith(
                  fontWeight: ['Debit', 'Balance'].contains(columnName)
                      ? FontWeight.bold
                      : null,
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        ),
        if (isBalance && (isDebit || isCredit))
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (isDebit)
                  const Icon(
                    Icons.arrow_outward_rounded,
                    color: Colors.red,
                    size: 10,
                  ),
                if (isCredit)
                  Transform.flip(
                    flipY: true,
                    child: const Icon(
                      Icons.arrow_outward_rounded,
                      color: Colors.green,
                      size: 10,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class ExcelEditorRow extends StatefulWidget {
  final bool isCredit;
  final bool isDebitOnly;
  final Map<String, TextEditingController> controllers;
  final Widget Function(
    String,
    TextEditingController,
    double, {
    bool readOnly,
    TextInputType keyboardType,
    List<TextInputFormatter>? inputFormatters,
    FocusNode? focusNode,
    LayerLink? layerLink,
    VoidCallback? onTap,
  })
  buildEditCell;

  const ExcelEditorRow({
    super.key,
    required this.isCredit,
    required this.isDebitOnly,
    required this.controllers,
    required this.buildEditCell,
  });

  @override
  State<ExcelEditorRow> createState() => _ExcelEditorRowState();
}

class _ExcelEditorRowState extends State<ExcelEditorRow> {
  final Map<String, FocusNode> _focusNodes = {};
  final Map<String, LayerLink> _layerLinks = {};
  String? _activeLabel;
  String? _activeValue;

  @override
  void initState() {
    super.initState();
    for (var key in widget.controllers.keys) {
      final node = FocusNode();
      _focusNodes[key] = node;
      _layerLinks[key] = LayerLink();

      final controller = widget.controllers[key]!;
      node.addListener(() {
        if (node.hasFocus) {
          setState(() {
            _activeLabel = key;
            _activeValue = controller.text;
          });
          // Also listen to text changes while focused
          controller.addListener(_updateValue);
        } else {
          controller.removeListener(_updateValue);
        }
      });
    }
  }

  void _updateValue() {
    if (_activeLabel != null) {
      setState(() {
        _activeValue = widget.controllers[_activeLabel]!.text;
      });
    }
  }

  @override
  void dispose() {
    for (var node in _focusNodes.values) {
      node.dispose();
    }
    // Controllers belong to parent, don't dispose them here
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(
            children: [
              widget.buildEditCell(
                'DATE',
                widget.controllers['DATE']!,
                60,
                focusNode: _focusNodes['DATE'],
                layerLink: _layerLinks['DATE'],
                readOnly: true,
                onTap: () async {
                  DateTime initialDate = DateTime.now();
                  try {
                    if (widget.controllers['DATE']!.text.isNotEmpty) {
                      initialDate = DateFormat(
                        'dd-MM-yyyy',
                      ).parse(widget.controllers['DATE']!.text);
                    }
                  } catch (_) {}

                  final DateTime? picked = await showDatePicker(
                    context: context,
                    initialDate: initialDate,
                    firstDate: DateTime(2000),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                    builder: (context, child) {
                      return Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.light(
                            primary: Color(0xFF0A192F),
                            onPrimary: Colors.white,
                            onSurface: Color(0xFF0A192F),
                          ),
                          textButtonTheme: TextButtonThemeData(
                            style: TextButton.styleFrom(
                              foregroundColor: const Color(0xFF0A192F),
                            ),
                          ),
                        ),
                        child: child!,
                      );
                    },
                  );

                  if (picked != null) {
                    setState(() {
                      widget.controllers['DATE']!.text = DateFormat(
                        'dd-MM-yyyy',
                      ).format(picked);
                    });
                  }
                },
              ),
              widget.buildEditCell(
                'DETAIL',
                widget.controllers['DETAIL']!,
                widget.isCredit ? 250 : 80,
                focusNode: _focusNodes['DETAIL'],
                layerLink: _layerLinks['DETAIL'],
              ),

              if (!widget.isCredit) ...[
                widget.buildEditCell(
                  'CTN',
                  widget.controllers['CTN']!,
                  32,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['CTN'],
                  layerLink: _layerLinks['CTN'],
                ),
                widget.buildEditCell(
                  'AMT',
                  widget.controllers['AMT']!,
                  55,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['AMT'],
                  layerLink: _layerLinks['AMT'],
                ),
                widget.buildEditCell(
                  'RT',
                  widget.controllers['RT']!,
                  42,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['RT'],
                  layerLink: _layerLinks['RT'],
                ),
                widget.buildEditCell(
                  'TR',
                  widget.controllers['TR']!,
                  42,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['TR'],
                  layerLink: _layerLinks['TR'],
                ),
                widget.buildEditCell(
                  'C/K',
                  widget.controllers['C/K']!,
                  42,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['C/K'],
                  layerLink: _layerLinks['C/K'],
                ),
                widget.buildEditCell(
                  'CR',
                  widget.controllers['CR']!,
                  42,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['CR'],
                  layerLink: _layerLinks['CR'],
                ),
                widget.buildEditCell(
                  'INV',
                  widget.controllers['INV']!,
                  65,
                  focusNode: _focusNodes['INV'],
                  layerLink: _layerLinks['INV'],
                ),
                widget.buildEditCell(
                  'GST',
                  widget.controllers['GST']!,
                  40,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['GST'],
                  layerLink: _layerLinks['GST'],
                ),
                widget.buildEditCell(
                  'OTR',
                  widget.controllers['OTR']!,
                  45,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['OTR'],
                  layerLink: _layerLinks['OTR'],
                ),
                widget.buildEditCell(
                  'DEBIT',
                  widget.controllers['DEBIT']!,
                  65,
                  readOnly: true,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['DEBIT'],
                  layerLink: _layerLinks['DEBIT'],
                ),
              ],

              if (widget.isDebitOnly)
                widget.buildEditCell(
                  'CREDIT',
                  widget.controllers['CREDIT']!,
                  widget.isCredit ? 150 : 70,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                    signed: true,
                  ),
                  inputFormatters: [NumericInputFormatter()],
                  focusNode: _focusNodes['CREDIT'],
                  layerLink: _layerLinks['CREDIT'],
                ),
            ],
          ),
        ),

        // Floating Preview Bubble - Outside ScrollView to prevent clipping
        if (_activeLabel != null &&
            _activeValue != null &&
            _activeValue!.isNotEmpty)
          CompositedTransformFollower(
            link: _layerLinks[_activeLabel!]!,
            showWhenUnlinked: false,
            offset: const Offset(0, -45),
            child: Material(
              color: Colors.transparent,
              child: IntrinsicWidth(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2563EB),
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$_activeLabel: ',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _activeValue!,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class NumericInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    // Strict Regex for valid number with optional leading minus and single dot
    if (RegExp(r'^-?\d*\.?\d*$').hasMatch(newValue.text)) return newValue;
    return oldValue;
  }
}
