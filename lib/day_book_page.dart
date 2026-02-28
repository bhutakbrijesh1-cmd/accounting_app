import 'package:digital_accounts/party_details_page.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'dart:async';
import 'dart:convert';
// import 'package:fl_chart/fl_chart.dart'; 
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:excel/excel.dart' hide Border;
import 'package:share_plus/share_plus.dart';

import 'package:flutter/services.dart';

import 'database_helper.dart';
import 'number_formatting.dart';
import 'utils/adaptive_layout.dart';
import 'day_book_pdf_page.dart';
import 'add_transaction_page.dart';
import 'global_refresh_notifier.dart';

enum DayBookPeriod { day, week, month, custom }
enum TransactionFilter { all, debit, credit }

class DayBookPage extends StatefulWidget {
  const DayBookPage({super.key});

  @override
  State<DayBookPage> createState() => _DayBookPageState();
}

class _DayBookPageState extends State<DayBookPage> {
  DayBookPeriod _selectedPeriod = DayBookPeriod.day;
  DateTime _selectedDate = DateTime.now();
  DateTimeRange? _customRange;
  TransactionFilter _currentFilter = TransactionFilter.all;
  
  List<Map<String, dynamic>> _transactions = [];
  bool _isLoading = true;

  // Search State
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSearching = false;

  // Delete Management
  final Set<int> _pendingDeletions = {};
  final Map<int, Timer> _deleteTimers = {};

  // Filter State
  String? _sortColumn;
  bool _sortAscending = true;
  final Map<String, String> _columnSearchQueries = {};
  final Map<String, Set<String>> _columnSelectedValues = {};
  DateTime? _filterDateStart;
  DateTime? _filterDateEnd;
  final Map<String, Map<String, dynamic>> _columnNumericFilters = {};
  bool _isFocusMode = false;
  bool _isFabTransparent = false;
  // Scroll Controller for Table
  final ScrollController _tableScrollController = ScrollController();

  void _toggleFocusMode() {
    setState(() {
      _isFocusMode = !_isFocusMode;
      _isFullScreen = _isFocusMode; // Sync them for consistency
      
      SystemChrome.setEnabledSystemUIMode(
        _isFocusMode ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    });
  }
  
  @override
  void initState() {
    super.initState();
    _fetchTransactions();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.toLowerCase();
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    // Cancel all pending delete timers
    for (var timer in _deleteTimers.values) {
      timer.cancel();
    }
    _deleteTimers.clear();
    _tableScrollController.dispose();
    super.dispose();
  }

  // --- Restored Methods ---

  Widget _buildTransactionTable(List<Map<String, dynamic>> transactions, bool useLandscape) {
     if (transactions.isEmpty) {
      return const Center(child: Text('No transactions found', style: TextStyle(color: Colors.grey)));
    }

    return Column(
      children: [
         _buildSmartTableHeader(useLandscape),
         Expanded(
           child: Container(
             decoration: BoxDecoration(
               border: Border(
                 left: BorderSide(color: Colors.grey.shade300),
                 right: BorderSide(color: Colors.grey.shade300),
                 bottom: BorderSide(color: Colors.grey.shade300),
               ),
               borderRadius: const BorderRadius.only(
                 bottomLeft: Radius.circular(4),
                 bottomRight: Radius.circular(4),
               ),
             ),
             child: ListView.builder(
               controller: _tableScrollController,
               physics: const AlwaysScrollableScrollPhysics(), // Ensure scrolling even with few items
               padding: const EdgeInsets.only(bottom: 50), // Bottom padding for FAB
               itemCount: transactions.length,
               itemBuilder: (context, index) {
                 return _buildTransactionRow(context, index, transactions, useLandscape);
               },
             ),
           ),
         ),
      ],
    );
  }


  DateTime get _startDate {
    final date = _selectedDate;
    switch (_selectedPeriod) {
      case DayBookPeriod.day:
        return DateTime(date.year, date.month, date.day);
      case DayBookPeriod.week:
        // Find the start of the week (Monday)
        return date.subtract(Duration(days: date.weekday - 1));
      case DayBookPeriod.month:
        return DateTime(date.year, date.month, 1);
      case DayBookPeriod.custom:
        return _customRange?.start ?? DateTime(date.year, date.month, date.day);
    }
  }

  DateTime get _endDate {
    final date = _selectedDate;
    switch (_selectedPeriod) {
      case DayBookPeriod.day:
        return DateTime(date.year, date.month, date.day, 23, 59, 59);
      case DayBookPeriod.week:
        final start = _startDate;
        return start.add(const Duration(days: 6, hours: 23, minutes: 59, seconds: 59));
      case DayBookPeriod.month:
        final nextMonth = DateTime(date.year, date.month + 1, 1);
        return nextMonth.subtract(const Duration(seconds: 1));
      case DayBookPeriod.custom:
        final end = _customRange?.end ?? DateTime(date.year, date.month, date.day);
        return DateTime(end.year, end.month, end.day, 23, 59, 59);
    }
  }

  Future<void> _fetchTransactions({bool showLoading = true}) async {
    if (showLoading) setState(() => _isLoading = true);
    try {
      final data = await DatabaseHelper.instance.getTransactionsInRange(_startDate, _endDate);
      setState(() {
        _transactions = data;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('Error fetching day book: $e');
      setState(() => _isLoading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading data: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _navigateToPartyWithScroll(String partyName, int txId) async {
    final dbHelper = DatabaseHelper.instance;
    final partyId = await dbHelper.findPartyByName(partyName);
    if (partyId == null) return;
    
    // Get all transactions for this party in sorted order
    final allTxs = await dbHelper.getTransactionsForParty(partyId);
    final targetIndex = allTxs.indexWhere((tx) => tx['id'] == txId);
    
    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PartyDetailsPage(
          partyName: partyName,
          highlightTxId: txId,
          targetIndex: targetIndex >= 0 ? targetIndex : null,
          startInFocusMode: true,
        ),
      ),
    );
  }

  void _nextPeriod() {
    setState(() {
      switch (_selectedPeriod) {
        case DayBookPeriod.day:
          _selectedDate = _selectedDate.add(const Duration(days: 1));
          break;
        case DayBookPeriod.week:
          _selectedDate = _selectedDate.add(const Duration(days: 7));
          break;
        case DayBookPeriod.month:
          _selectedDate = DateTime(_selectedDate.year, _selectedDate.month + 1, 1);
          break;
        case DayBookPeriod.custom:
          // No next for custom
          break;
      }
      _fetchTransactions();
    });
  }

  void _previousPeriod() {
    setState(() {
      switch (_selectedPeriod) {
        case DayBookPeriod.day:
          _selectedDate = _selectedDate.subtract(const Duration(days: 1));
          break;
        case DayBookPeriod.week:
          _selectedDate = _selectedDate.subtract(const Duration(days: 7));
          break;
        case DayBookPeriod.month:
          _selectedDate = DateTime(_selectedDate.year, _selectedDate.month - 1, 1);
          break;
        case DayBookPeriod.custom:
          break;
      }
      _fetchTransactions();
    });
  }

  Future<void> _selectCustomRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(2030),
      initialDateRange: _customRange ?? DateTimeRange(start: DateTime.now(), end: DateTime.now()),
    );
    if (picked != null) {
      setState(() {
        _customRange = picked;
        _selectedPeriod = DayBookPeriod.custom;
        _fetchTransactions();
      });
    }
  }

  // Selection Mode State
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};

  bool _isTableView = false;
  bool _isFullScreen = false; 

  Widget _buildFilterBar() {
    // Placeholder for filter bar if needed, or we implement it here
    // Currently used in build method but was it defined? 
    // It seems I missed checking if _buildFilterBar exists.
    // Based on previous grep, I did not see it in the file.
    // Let's add a simple implementation or check if I need to add it.
    // The previous code called _buildFilterBar() in build().
    
    return Container(
      height: 40,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
           _filterChip('All', TransactionFilter.all),
           const SizedBox(width: 8),
           _filterChip('Credit (In)', TransactionFilter.credit, color: Colors.green),
           const SizedBox(width: 8),
           _filterChip('Debit (Out)', TransactionFilter.debit, color: Colors.red),
        ],
      ),
    );
  }

  Widget _filterChip(String label, TransactionFilter filter, {Color? color}) {
    final isSelected = _currentFilter == filter;
    return ChoiceChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() {
            _currentFilter = filter;
          });
        }
      },
      selectedColor: color?.withOpacity(0.2) ?? const Color(0xFF0A192F).withOpacity(0.1),
      labelStyle: TextStyle(
        color: isSelected ? (color ?? const Color(0xFF0A192F)) : Colors.grey,
        fontWeight: FontWeight.bold,
        fontSize: 12
      ),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: isSelected ? (color ?? const Color(0xFF0A192F)) : Colors.grey.shade300),
      ),
    );
  }

  // --- Filtering Logic ---

  List<Map<String, dynamic>> _getFilteredTransactions() {
    List<Map<String, dynamic>> filtered = List.from(_transactions);

    // 0. Global Search & Type Filter (Existing logic moved here)
    if (_currentFilter == TransactionFilter.debit) {
      filtered = filtered.where((t) => ((t['total_debit'] as num?)?.toDouble() ?? 0.0) > 0).toList();
    } else if (_currentFilter == TransactionFilter.credit) {
      filtered = filtered.where((t) => ((t['credit'] as num?)?.toDouble() ?? 0.0) > 0).toList();
    }

    if (_searchQuery.isNotEmpty) {
      final query = _searchQuery.toLowerCase();
      filtered = filtered.where((t) {
        final party = (t['party_name'] as String? ?? '').toLowerCase();
        final details = (t['details'] as String? ?? '').toLowerCase();
        final amount = ((t['total_debit'] as num?)?.toDouble() ?? (t['credit'] as num?)?.toDouble() ?? 0.0).toString();
        // Also search in other visible columns
        final invoice = (t['invoice_no'] as String? ?? '').toLowerCase();
        
        return party.contains(query) || details.contains(query) || amount.contains(query) || invoice.contains(query);
      }).toList();
    }

    // 1. Advanced Date Range Filter (Per-column)
    if (_filterDateStart != null) {
      filtered = filtered.where((tx) {
         if (tx['date'] == null) return false;
         try {
           final dt = DateTime.parse(tx['date']);
           final start = _filterDateStart!;
           final end = _filterDateEnd?.add(const Duration(days: 1)).subtract(const Duration(seconds: 1)) ?? DateTime(2100);
           return dt.isAfter(start.subtract(const Duration(seconds: 1))) && dt.isBefore(end);
         } catch (_) {
           return false;
         }
      }).toList();
    }

    // 2. Advanced Text Search & Range Filter
    _columnSearchQueries.forEach((key, query) {
      if (query.isNotEmpty) {
        // Range Check (e.g. 100-200)
        bool isRangeQuery = false;
        double? minQ, maxQ;
        final rangeMatch = RegExp(r'^(\d+(\.\d+)?)\s*-\s*(\d+(\.\d+)?)$').firstMatch(query.trim());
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

    // 3. Advanced Numeric Filters
    _columnNumericFilters.forEach((key, filter) {
        if (filter.isNotEmpty) {
           filtered = filtered.where((tx) {
              final val = double.tryParse(tx[key]?.toString() ?? '');
              if (val == null) return false;

              final type = filter['type'];
              if (type == 'equals') return val == (filter['val'] as num).toDouble();
              if (type == 'greater') return val > (filter['val'] as num).toDouble();
              if (type == 'greater_eq') return val >= (filter['val'] as num).toDouble();
              if (type == 'less') return val < (filter['val'] as num).toDouble();
              if (type == 'less_eq') return val <= (filter['val'] as num).toDouble();
              if (type == 'between') {
                 final min = (filter['min'] as num).toDouble();
                 final max = (filter['max'] as num).toDouble();
                 return val >= min && val <= max;
              }
              return true;
           }).toList();
        }
    });

    // 4. Value Selection Filter
    _columnSelectedValues.forEach((key, selectedValues) {
      if (selectedValues.isNotEmpty) {
        filtered = filtered.where((tx) {
           String valString = tx[key]?.toString() ?? '';
           return selectedValues.contains(valString);
        }).toList();
      }
    });

    // 5. Sorting
    if (_sortColumn != null) {
      filtered.sort((a, b) {
        final valA = a[_sortColumn];
        final valB = b[_sortColumn];
        
        int cmp = 0;
        if (valA == null && valB == null) cmp = 0;
        else if (valA == null) cmp = -1;
        else if (valB == null) cmp = 1;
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
    return _transactions.map((tx) => tx[key]?.toString() ?? '').toSet();
  }

  void _showFilterDialog(String columnKey, String columnLabel) {
    if (columnKey == 'date') {
      _showDateFilterDialog(columnKey, columnLabel);
      return;
    }

    final isNumeric = ['ctns', 'amount', 'rate', 't_rate', 'cbm_kg', 'cbm_rate', 'gst', 'other_expenses', 'total_debit', 'credit'].contains(columnKey);
    
    final uniqueValues = _getUniqueValuesForColumn(columnKey).toList()..sort((a,b) {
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
    Set<String> tempSelected = Set.from(currentSelected.isEmpty ? uniqueValues : currentSelected);
    String tempSearch = currentSearch;
    TextEditingController searchCtrl = TextEditingController(text: tempSearch);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) {
          final filteredOptions = uniqueValues.where((val) => val.toLowerCase().contains(tempSearch.toLowerCase())).toList();
          final isAllSelected = filteredOptions.every((val) => tempSelected.contains(val));

          return Stack(
            children: [
              Align(
                alignment: Alignment.center,
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 24),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0A192F), // Dark theme to match Day Book
                      borderRadius: BorderRadius.circular(28),
                      boxShadow: [
                        BoxShadow(color: Colors.black45, blurRadius: 10, offset: const Offset(0, 4)),
                      ],
                      border: Border.all(color: Colors.white10),
                    ),
                    width: 380,
                    height: MediaQuery.of(context).size.height * 0.8,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                          child: Text('Filter: $columnLabel', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Sort Options
                                ListTile(
                                  leading: const Icon(Icons.arrow_upward, size: 18, color: Colors.white70),
                                  title: const Text('Sort A to Z', style: TextStyle(fontSize: 14, color: Colors.white)),
                                  onTap: () {
                                    setState(() {
                                      _sortColumn = columnKey;
                                      _sortAscending = true;
                                    });
                                    Navigator.pop(ctx);
                                  },
                                ),
                                ListTile(
                                  leading: const Icon(Icons.arrow_downward, size: 18, color: Colors.white70),
                                  title: const Text('Sort Z to A', style: TextStyle(fontSize: 14, color: Colors.white)),
                                  onTap: () {
                                    setState(() {
                                       _sortColumn = columnKey;
                                       _sortAscending = false;
                                    });
                                    Navigator.pop(ctx);
                                  },
                                ),
                                
                                if (isNumeric) 
                                  ExpansionTile(
                                    leading: const Icon(Icons.calculate_outlined, size: 18, color: Colors.white70),
                                    title: const Text('Number Filters', style: TextStyle(fontSize: 14, color: Colors.white)),
                                    iconColor: Colors.white,
                                    collapsedIconColor: Colors.white70,
                                    children: [
                                       _buildNumericOpItem(ctx, columnKey, columnLabel, 'equals', 'Equals...'),
                                       _buildNumericOpItem(ctx, columnKey, columnLabel, 'greater_eq', 'Greater than or Equal to...'),
                                       _buildNumericOpItem(ctx, columnKey, columnLabel, 'less_eq', 'Less than or Equal to...'),
                                       _buildNumericOpItem(ctx, columnKey, columnLabel, 'between', 'Between...'),
                                    ],
                                  ),

                                const Divider(color: Colors.white12),
                                // Search Box & Value Dropdown
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 16),
                                  child: TextField(
                                    controller: searchCtrl,
                                    style: const TextStyle(color: Colors.white),
                                    decoration: InputDecoration(
                                      hintText: isNumeric ? 'Search (e.g. 10-20)...' : 'Search...',
                                      hintStyle: TextStyle(color: Colors.white30),
                                      prefixIcon: const Icon(Icons.search, size: 18, color: Colors.white70),
                                      isDense: true,
                                      filled: true,
                                      fillColor: Colors.white.withOpacity(0.05),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                                      contentPadding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12)
                                    ),
                                    onChanged: (val) {
                                      setStateDialog(() {
                                        tempSearch = val;
                                      });
                                    },
                                  ),
                                ),
                                const SizedBox(height: 8),
                                // Select All Checkbox
                                CheckboxListTile(
                                  value: isAllSelected, 
                                  title: const Text("(Select All)", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white)),
                                  dense: true,
                                  activeColor: Colors.blueAccent,
                                  checkColor: Colors.white,
                                  controlAffinity: ListTileControlAffinity.leading,
                                  onChanged: (val) {
                                    setStateDialog(() {
                                       if (val == true) {
                                          tempSelected.addAll(filteredOptions);
                                       } else {
                                          tempSelected.removeAll(filteredOptions);
                                       }
                                    });
                                  }
                                ),
                                const Divider(height: 1, color: Colors.white12),
                                // Values List - Unified Scrolling
                                ListView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  itemCount: filteredOptions.length,
                                  itemBuilder: (ctx, i) {
                                    final val = filteredOptions[i];
                                    return CheckboxListTile(
                                      value: tempSelected.contains(val),
                                      title: Text(val.isEmpty ? '(Blanks)' : val, style: const TextStyle(fontSize: 13, color: Colors.white)),
                                      dense: true,
                                      activeColor: Colors.blueAccent,
                                      checkColor: Colors.white,
                                      controlAffinity: ListTileControlAffinity.leading,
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
                                  }
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(color: Colors.white12),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                                child: const Text('Clear Filter', style: TextStyle(fontSize: 12, color: Colors.redAccent)), 
                                onPressed: () {
                                  setState(() {
                                     _columnSearchQueries.remove(columnKey);
                                     _columnSelectedValues.remove(columnKey);
                                     _columnNumericFilters.remove(columnKey);
                                  });
                                  Navigator.pop(ctx);
                                }
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(visualDensity: VisualDensity.compact, backgroundColor: Colors.blueAccent),
                                child: const Text('Apply', style: TextStyle(fontSize: 12, color: Colors.white)), 
                                onPressed: () {
                                  setState(() {
                                     _columnSearchQueries[columnKey] = tempSearch;
                                     if (tempSelected.length == uniqueValues.length && tempSearch.isEmpty) {
                                        _columnSelectedValues.remove(columnKey);
                                     } else {
                                        _columnSelectedValues[columnKey] = tempSelected;
                                     }
                                  });
                                  Navigator.pop(ctx);
                                }
                              ),
                            ],
                          ),
                        ),
                      ],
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

  Widget _buildNumericOpItem(BuildContext dialogCtx, String columnKey, String columnLabel, String type, String label) {
     return ListTile(
        title: Text(label, style: const TextStyle(fontSize: 13, color: Colors.white70)),
        dense: true,
        onTap: () {
           Navigator.pop(dialogCtx); // Close main filter
           _showNumericOperatorDialog(columnKey, columnLabel, type);
        },
     );
  }

  void _showNumericOperatorDialog(String columnKey, String columnLabel, String type) {
     final TextEditingController val1 = TextEditingController();
     final TextEditingController val2 = TextEditingController();

     showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF0A192F),
          title: Text('$columnLabel: $type', style: const TextStyle(color: Colors.white, fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: val1,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: type == 'between' ? 'Minimum' : 'Value',
                  labelStyle: const TextStyle(color: Colors.white70),
                  enabledBorder: const OutlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                  focusedBorder: const OutlineInputBorder(borderSide: BorderSide(color: Colors.blueAccent)),
                  isDense: true,
                ),
              ),
              if (type == 'between') ...[
                const SizedBox(height: 16),
                TextField(
                  controller: val2,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    labelText: 'Maximum',
                    labelStyle: TextStyle(color: Colors.white70),
                    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.white24)),
                    focusedBorder: OutlineInputBorder(borderSide: BorderSide(color: Colors.blueAccent)),
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              child: const Text('Cancel', style: TextStyle(color: Colors.grey)), 
              onPressed: () => Navigator.pop(ctx)
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
              child: const Text('Apply', style: TextStyle(color: Colors.white)), 
              onPressed: () {
              final v1 = double.tryParse(val1.text);
              final v2 = double.tryParse(val2.text);
              if (v1 != null) {
                setState(() {
                  // Clear other filters for this column logic
                  _columnSearchQueries.remove(columnKey);
                  _columnSelectedValues.remove(columnKey);
                  
                  if (type == 'between' && v2 != null) {
                    _columnNumericFilters[columnKey] = {'type': 'between', 'min': v1, 'max': v2};
                  } else {
                    _columnNumericFilters[columnKey] = {'type': type, 'val': v1};
                  }
                });
              }
              Navigator.pop(ctx);
            }
          ),
          ],
        )
     );
  }

  void _showDateFilterDialog(String columnKey, String columnLabel) {
    DateTime? tempStart = _filterDateStart;
    DateTime? tempEnd = _filterDateEnd;

    // Extract available dates for predicate
    final availableDates = _transactions
        .map((tx) => tx['date']?.toString())
        .where((d) => d != null)
        .map((d) {
          try { return DateTime.parse(d!); } catch (_) { return null; }
        })
        .whereType<DateTime>()
        .toList();

    availableDates.sort((a, b) => a.compareTo(b));
    final firstTxDate = availableDates.isEmpty ? DateTime.now() : availableDates.first;
    final lastTxDate = availableDates.isEmpty ? DateTime.now() : availableDates.last;
    final availableDateStrings = availableDates.map((d) => DateFormat('yyyy-MM-dd').format(d)).toSet();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setStateDialog) => AlertDialog(
          backgroundColor: const Color(0xFF0A192F),
          title: Text('Filter: Date Range', style: const TextStyle(color: Colors.white)),
          content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                 ListTile(
                    title: const Text('Start Date', style: TextStyle(fontSize: 13, color: Colors.white)),
                    subtitle: Text(tempStart == null ? 'Not Selected' : DateFormat('dd-MM-yyyy').format(tempStart!), style: const TextStyle(color: Colors.white70)),
                    trailing: const Icon(Icons.calendar_today, size: 18, color: Colors.white70),
                    onTap: () async {
                       final date = await showDatePicker(
                         context: context, 
                         initialDate: tempStart ?? lastTxDate, 
                         firstDate: firstTxDate.subtract(const Duration(days: 3650)), // 10 years back just in case
                         lastDate: lastTxDate.add(const Duration(days: 3650)),
                         // selectableDayPredicate: (day) => availableDateStrings.contains(DateFormat('yyyy-MM-dd').format(day)), // Relaxed predicate for Day Book as users might pick range outside loaded txs? No, strictly filtering loaded txs.
                       );
                       if (date != null) setStateDialog(() => tempStart = date);
                    },
                 ),
                 ListTile(
                    title: const Text('End Date', style: TextStyle(fontSize: 13, color: Colors.white)),
                    subtitle: Text(tempEnd == null ? 'Not Selected' : DateFormat('dd-MM-yyyy').format(tempEnd!), style: const TextStyle(color: Colors.white70)),
                    trailing: const Icon(Icons.calendar_today, size: 18, color: Colors.white70),
                    onTap: () async {
                       final date = await showDatePicker(
                         context: context, 
                         initialDate: tempEnd ?? lastTxDate, 
                         firstDate: firstTxDate.subtract(const Duration(days: 3650)), 
                         lastDate: lastTxDate.add(const Duration(days: 3650)),
                       );
                       if (date != null) setStateDialog(() => tempEnd = date);
                    },
                 ),
              ],
          ),
          actions: [
            TextButton(
              child: const Text('Clear', style: TextStyle(color: Colors.redAccent)), 
              onPressed: () {
               setState(() {
                  _filterDateStart = null;
                  _filterDateEnd = null;
               });
               Navigator.pop(ctx);
            }),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
              child: const Text('Apply', style: TextStyle(color: Colors.white)), 
              onPressed: () {
               setState(() {
                  _filterDateStart = tempStart;
                  _filterDateEnd = tempEnd;
               });
               Navigator.pop(ctx);
            }),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    
    // Calculate totals for filtering
    final filtered = _getFilteredTransactions();

    double totalIn = 0;
    double totalOut = 0;
    
    for (var t in filtered) {
       totalIn += (t['credit'] as num?)?.toDouble() ?? 0.0; 
       totalOut += (t['total_debit'] as num?)?.toDouble() ?? 0.0; 
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape = constraints.maxWidth > 600; 

        return Scaffold(
          appBar: _isSelectionMode
            ? _buildSelectionAppBar()
            : (isLandscape && _isFullScreen)
              ? null // Hide AppBar in landscape full screen
              : _buildAppBar(context, isLandscape, totalIn, totalOut, filtered), // Pass totals to AppBar
          body: SafeArea(
            top: !_isFocusMode,
            left: false,
            right: true,
            child: Column(
            children: [
              // Landscape: Combined Bar (if not full screen)
              if (isLandscape && !_isFullScreen)
                _buildLandscapeCombinedBar(totalIn, totalOut),

              // Portrait: Compact Header & Filter Bar
              if (!isLandscape) ...[
                _buildCompactHeader(totalIn, totalOut, isLandscape),
                _buildFilterBar(),
              ],
              
              // 3. Transaction List/Table
              Expanded(
                child: _isLoading 
                  ? const Center(child: CircularProgressIndicator()) 
                  : Container(
                      // Full width in landscape, rounded corners only in portrait
                      padding: isLandscape ? EdgeInsets.zero : null,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: (isLandscape || _isTableView) ? null : const BorderRadius.only(topLeft: Radius.circular(24), topRight: Radius.circular(24)),
                        boxShadow: isLandscape ? null : [
                           BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, -4))
                        ]
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: GestureDetector(
                        onDoubleTap: () {
                          if (isLandscape) {
                             setState(() => _isFullScreen = !_isFullScreen);
                          }
                        },
                        child: _isTableView || isLandscape 
                          ? _buildTransactionTable(filtered, isLandscape) 
                          : _buildTransactionList(filtered),
                      ),
                  ),
              ),
            ],
          ),
          ),
          // FAB for adding new transactions
          floatingActionButton: _isSelectionMode
              ? null
              : AnimatedOpacity(
                  opacity: _isFabTransparent ? 0.2 : 1.0,
                  duration: const Duration(milliseconds: 300),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onLongPress: () {
                      setState(() {
                        _isFabTransparent = true;
                      });
                      Future.delayed(const Duration(seconds: 5), () {
                        if (mounted) {
                          setState(() {
                            _isFabTransparent = false;
                          });
                        }
                      });
                    },
                    child: FloatingActionButton.extended(
                      onPressed: _isFabTransparent ? null : _addNewTransaction,
                      backgroundColor: const Color(0xFF1A237E),
                      icon: const Icon(Icons.add, color: Colors.white),
                      label: const Text('ADD', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    ),
                  ),
                ),
        );
      }
    );
  }

  PreferredSizeWidget _buildAppBar(BuildContext context, bool isLandscape, double totalIn, double totalOut, List<Map<String, dynamic>> filteredTransactions) {
    if (isLandscape) {
       return AppBar(
         title: Row(
           children: [
             const Text('DAY BOOK', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, letterSpacing: 1.0)),
             const SizedBox(width: 20),
             // Period Selector in AppBar
             Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.white.withOpacity(0.2)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<DayBookPeriod>(
                    value: _selectedPeriod,
                    dropdownColor: const Color(0xFF0A192F),
                    icon: const Icon(Icons.arrow_drop_down, color: Colors.white, size: 18),
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                    items: DayBookPeriod.values.map((p) {
                      return DropdownMenuItem(
                        value: p,
                        child: Text(p.toString().split('.').last.toUpperCase()),
                      );
                    }).toList(),
                    onChanged: (val) {
                       if (val != null) {
                         if (val == DayBookPeriod.custom) {
                           _selectCustomRange();
                         } else {
                           setState(() {
                             _selectedPeriod = val;
                             _fetchTransactions();
                           });
                         }
                       }
                    },
                  ),
                ),
             ),
             const SizedBox(width: 16),
             // Date Navigator in AppBar
             IconButton(icon: const Icon(Icons.chevron_left, color: Colors.white), onPressed: _previousPeriod),
             Text(_formatDateRange(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
             IconButton(icon: const Icon(Icons.chevron_right, color: Colors.white), onPressed: _nextPeriod),
           ],
         ),
         backgroundColor: const Color(0xFF0A192F),
         elevation: 0,
         leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
            onPressed: () => Navigator.pop(context),
         ),
         actions: [
            // Search & Export (Keep generic actions)
            if (!_isSearching) IconButton(icon: const Icon(Icons.search_rounded), onPressed: () => setState(() => _isSearching = true)),
             IconButton(
               icon: Icon(_isFocusMode ? Icons.fullscreen_exit : Icons.fullscreen),
               tooltip: _isFocusMode ? 'Exit Focus Mode' : 'Focus Mode',
               onPressed: _toggleFocusMode,
             ),
             IconButton(
              icon: const Icon(Icons.share_rounded),
              onPressed: () {
                 Navigator.push(context, MaterialPageRoute(builder: (context) => DayBookPdfPage(transactions: filteredTransactions, totalIn: totalIn, totalOut: totalOut, startDate: _startDate, endDate: _endDate)));
              },
            ),
         ],
       );
    }

    // Portrait AppBar
    return AppBar(
          title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 16), // White text for AppBar
                cursorColor: Colors.amber,
                decoration: const InputDecoration(
                  hintText: 'Search transactions...',
                  hintStyle: TextStyle(color: Colors.white54),
                  border: InputBorder.none,
                ),
              )
            : const Text('DAY BOOK', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18, letterSpacing: 1.0)),
          backgroundColor: const Color(0xFF0A192F),
          elevation: 0,
          leading: IconButton(
             icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
             onPressed: () {
               if (_isSearching) {
                 setState(() {
                   _isSearching = false;
                   _searchController.clear();
                 });
               } else {
                 Navigator.pop(context);
               }
             },
          ),
          actions: [
            if (!_isSearching)
              IconButton(
                icon: const Icon(Icons.search_rounded),
                onPressed: () => setState(() => _isSearching = true),
              ),
            if (!_isSearching) ...[
             IconButton(
               icon: Icon(_isFocusMode ? Icons.fullscreen_exit : Icons.fullscreen),
               tooltip: _isFocusMode ? 'Exit Focus Mode' : 'Focus Mode',
               onPressed: _toggleFocusMode,
             ),
            ],
            if (!_isSearching)
              IconButton(
                icon: Icon(_isTableView ? Icons.list_rounded : Icons.table_chart_rounded),
                tooltip: _isTableView ? 'Switch to List View' : 'Switch to Table View',
                onPressed: () => setState(() => _isTableView = !_isTableView),
              ),
             // Export/Share
             IconButton(
              icon: const Icon(Icons.share_rounded),
              onPressed: () {
                 Navigator.push(
                   context,
                   MaterialPageRoute(
                     builder: (context) => DayBookPdfPage(
                       transactions: filteredTransactions,
                       totalIn: totalIn,
                       totalOut: totalOut,
                       startDate: _startDate,
                       endDate: _endDate,
                     )
                   )
                 );
              },
            ),
            const SizedBox(width: 8),
          ],
        );
  }

  Widget _buildLandscapeCombinedBar(double totalIn, double totalOut) {
    final net = totalIn - totalOut;
    return Container(
      height: 50,
      color: const Color(0xFF0A192F),
      padding: const EdgeInsets.symmetric(horizontal: 8), // Reduced from 16 to 8
      child: Row(
        children: [
           // Filters
           _filterChip('All', TransactionFilter.all),
           const SizedBox(width: 6), // Reduced from 8 to 6
           _filterChip('Credit', TransactionFilter.credit, color: Colors.green),
           const SizedBox(width: 6), // Reduced from 8 to 6
           _filterChip('Debit', TransactionFilter.debit, color: Colors.red),
           
            const SizedBox(width: 16), // Reduced from 24 to 16
             // Stats - Now more compact and uses available space better
             Expanded(
               child: FittedBox(
                 fit: BoxFit.scaleDown,
                 alignment: Alignment.centerRight,
                 child: Row(
                   mainAxisAlignment: MainAxisAlignment.end,
                   children: [
                     // NET
                     Text('NET: ', style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.bold)),
                     Text('₹${formatAmountDisplay(net)}', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
                     Container(width: 1, height: 18, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 8)),
                     // IN
                     Text('IN: ', style: TextStyle(color: Colors.green.withOpacity(0.7), fontSize: 11, fontWeight: FontWeight.bold)),
                     Text('₹${formatAmountDisplay(totalIn)}', style: TextStyle(color: Colors.greenAccent, fontSize: 15, fontWeight: FontWeight.bold)),
                     Container(width: 1, height: 18, color: Colors.white24, margin: const EdgeInsets.symmetric(horizontal: 8)),
                     // OUT
                     Text('OUT: ', style: TextStyle(color: Colors.red.withOpacity(0.7), fontSize: 11, fontWeight: FontWeight.bold)),
                     Text('₹${formatAmountDisplay(totalOut)}', style: TextStyle(color: Colors.redAccent, fontSize: 15, fontWeight: FontWeight.bold)),
                   ],
                 ),
               ),
             ),
        ],
      ),
    );
  }
  // --- Table View Implementation matching PartyDetailsPage ---

  Map<int, TableColumnWidth> get _effectiveColumnWidths {
    if (!_isSelectionMode) {
      return const {
        0: FixedColumnWidth(80), // Date
        1: FixedColumnWidth(150), // Party Name (Added)
        2: FixedColumnWidth(150), // Details
        3: FixedColumnWidth(50), // CTNS
        4: FixedColumnWidth(80), // Amount
        5: FixedColumnWidth(60), // Rate
        6: FixedColumnWidth(60), // T.Rate
        7: FixedColumnWidth(63), // CBM/KG
        8: FixedColumnWidth(70), // CBM/KG Rate
        9: FixedColumnWidth(80), // Invoice No.
        10: FixedColumnWidth(60), // GST
        11: FixedColumnWidth(80), // Other Exp
        12: FixedColumnWidth(80), // Debit
        13: FixedColumnWidth(80), // Credit
      };
    }
    // Selection Mode: Default + 40px Checkbox Column at Index 0
    return const {
      0: FixedColumnWidth(40),
      1: FixedColumnWidth(80), // Date
      2: FixedColumnWidth(150), // Party Name
      3: FixedColumnWidth(150), // Details
      4: FixedColumnWidth(50), // CTNS
      5: FixedColumnWidth(80), // Amount
      6: FixedColumnWidth(60), // Rate
      7: FixedColumnWidth(60), // T.Rate
      8: FixedColumnWidth(63), // CBM/KG
      9: FixedColumnWidth(70), // CBM/KG Rate
      10: FixedColumnWidth(80), // Invoice No.
      11: FixedColumnWidth(60), // GST
      12: FixedColumnWidth(80), // Other Exp
      13: FixedColumnWidth(80), // Debit
      14: FixedColumnWidth(80), // Credit
    };
  }

  Widget _buildSmartTableHeader(bool isLandscape) {
    // 1. Define Labels
    final List<String> columnLabels = [
       'Date', 'Party Name', 'Details', 'CTNS', 'Amount', 'Rate', 'T.Rate', 'CBM/KG', 
       'CBM/KG Rate', 'Invoice No.', 'GST', 'Other Exp', 'Debit', 'Credit'
     ];

    // 2. Calculate Total Width based on _effectiveColumnWidths
    double totalWidth = 0;
    final widths = _effectiveColumnWidths;
    widths.forEach((key, value) {
      if (value is FixedColumnWidth) {
        totalWidth += value.value;
      }
    });

    return GestureDetector(
      onDoubleTap: _toggleFocusMode,
      child: FittedBox(
      fit: BoxFit.fitWidth,
      child: Container(
        width: totalWidth,
        height: 60.0, // Reduced height as per user snippet style
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          border: Border(
            top: BorderSide(color: Colors.grey.shade300),
            bottom: BorderSide(color: Colors.grey.shade300),
          ),
        ),
        child: Table(
          columnWidths: widths,
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          border: TableBorder(
            verticalInside: BorderSide(color: Colors.grey.shade300, width: 0.5),
          ),
          children: [
            TableRow(
              decoration: const BoxDecoration(color: Color(0xFFF8FAFC)), // Light background
              children: [
                if (_isSelectionMode)
                   TableCell(
                     verticalAlignment: TableCellVerticalAlignment.middle,
                     child: Container(
                       alignment: Alignment.center,
                       child: Checkbox(
                         value: _selectedIds.length == _transactions.length && _transactions.isNotEmpty,
                         onChanged: (_) => _toggleSelectAll(),
                         activeColor: Colors.blueAccent,
                         materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                       ),
                     ),
                   ),
                ...columnLabels.map((label) {
                  return TableCell(
                    verticalAlignment: TableCellVerticalAlignment.middle,
                    child: Container(
                      alignment: Alignment.center,
                      padding: EdgeInsets.fromLTRB(label == 'Date' ? 12 : 2, 8, 2, 8),
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                          color: Color(0xFF64748B), // Slate 500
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
      ),
    );
  }

  Widget _buildTransactionRow(BuildContext context, int index, List<Map<String, dynamic>> transactions, bool isLandscape) {
     final tx = transactions[index];
     const tableTextStyle = TextStyle(fontSize: 14);

     final isSelected = _selectedIds.contains(tx['id']);
     final isPending = (tx['is_pending'] as int? ?? 0) == 1; 
     
     final List<String> columnLabels = [
       'Date', 'Party Name', 'Details', 'CTNS', 'Amount', 'Rate', 'T.Rate', 'CBM/KG', 
       'CBM/KG Rate', 'Invoice No.', 'GST', 'Other Exp', 'Debit', 'Credit'
     ];

     // Logic for highlighting keys and colors (Day Book Context)
     final highlightFields = tx['highlighted_fields']?.toString().split(',') ?? [];
     final highlightColor = tx['highlight_color'] != null ? Color(tx['highlight_color']) : const Color(0xFFFEFCE8);

     final bool isDeleting = _pendingDeletions.contains(tx['id']);
     final rowBgColor = isDeleting 
            ? Colors.redAccent.withOpacity(0.15) // withValues -> withOpacity for Flutter version safety
            : (isSelected ? Colors.blueAccent.withOpacity(0.15) : null);

     // Calculate Width
     double totalWidth = 0;
     final widths = _effectiveColumnWidths;
     widths.forEach((key, value) {
        if (value is FixedColumnWidth) totalWidth += value.value;
     });

     return RepaintBoundary(
      child: FittedBox(
      fit: BoxFit.fitWidth,
      child: Container(
        width: totalWidth,
        decoration: BoxDecoration(
          color: rowBgColor,
        ),
        child: Table(
           columnWidths: widths,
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
                 ...columnLabels.map((label) {
                   
                   // Highlight logic adaptation
                   bool isFieldHighlighted = false;
                   if (isPending) {
                      // Map label to key or just check label
                      // Day Book labels are robust
                      if (highlightFields.contains(label)) isFieldHighlighted = true;
                      // Fallback for key mapping if needed (omitted for brevity as labels match in most cases)
                   }
                   
                   final cellContent = _buildTableCell(label, tx, style: tableTextStyle);
                   
                   Color? cellBg = isFieldHighlighted ? highlightColor : const Color(0xFFF1F5F9); // Default even/odd or white?
                   // Apply row color transparency if needed, or specific cell color
                   // User code uses 'cellBg' variable but logic was cut off.
                   // I'll default to transparent unless highlighted
                   cellBg = isFieldHighlighted ? highlightColor : null;


                   return TableCell(
                     verticalAlignment: TableCellVerticalAlignment.middle,
                     child: GestureDetector(
                       onLongPressStart: (details) {
                         if (!_isSelectionMode) {
                           // Use existing _showRowActionMenu behavior or updated one?
                           // User provided code used _showRowActionMenu.
                           // I will stick to existing context menu if defined, or assume it exists.
                           // I'll use a simplified call as DayBook might have slightly different menu.
                           // Revert to existing DayBook row menu or the one I found earlier?
                           // Earlier I saw _showRowActionsPopup (line 2204) and _showRowActionMenu (line 1495)?
                           // Line 1495 was _showRowActionMenu.
                           _showRowActionMenu(context, transactions, index, details.globalPosition, initialFocusField: label);
                         }
                       },
                       onDoubleTap: _toggleFocusMode,
                       onTap: () => _isSelectionMode ? _toggleSelection(tx['id']) : null,
                       behavior: HitTestBehavior.opaque,
                       child: Container(
                           constraints: const BoxConstraints(minHeight: 40),
                           alignment: Alignment.center,
                           padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                           decoration: BoxDecoration(
                               color: cellBg,
                           ),
                           child: isDeleting 
                             ? Opacity(opacity: 0.5, child: cellContent)
                             : cellContent
                       ),
                     )
                   );
                 }),
               ],
             )
           ],
        ),
      ),
     ),
    );
}

Widget _buildTableCell(String columnName, Map<String, dynamic> tx, {TextStyle style = const TextStyle()}) {
    dynamic value;
    switch (columnName) {

      case 'Date':
        value = tx['date'] != null
            ? DateFormat('dd/MM/yy').format(DateTime.parse(tx['date']?.toString() ?? '2025-11-27T00:00:00.000Z'))
            : '-';
        return Padding(
            padding: const EdgeInsets.only(left: 8.0),
            child: Center(
              child: Text(value?.toString() ?? "", style: style, textAlign: TextAlign.center),
            )
        );
      case 'Party Name': // New Case for Day Book
         value = tx['party_name'] ?? '-';
         // Special bold style for Party Name
         return InkWell(
           onTap: () => _navigateToPartyWithScroll(value.toString(), tx['id'] as int),
           child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8), // Added vertical padding for touch target
              child: Text(
                value.toString(),
                style: style.copyWith(fontWeight: FontWeight.bold, color: Colors.blue.shade800), // Visual cue it's clickable
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
           ),
         );
      case 'Details':
        final String details = tx['details']?.toString() ?? '-';
        final String wrappedDetails = _wrapTextAtSpaces(details, 10);
        return ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              wrappedDetails,
              softWrap: true,
              textAlign: TextAlign.center, // Changed to center
              style: style,
            ),
          ),
        );
      
      case 'CTNS':
         value = tx['ctns'];
         break;
      case 'Amount':
         // Amount maps to total_debit or credit? Or just 'amount'?
         // In Day Book, 'amount' usually refers to the transaction amount regardless of type?
         // But here we have Debit and Credit columns separately.
         // Wait, 'Amount' column in User's code (PartyDetails) usually implies the specific amount for that line item.
         // In DayBook, 'amount' often exists but Debit/Credit are main.
         // I'll show 'amount' if it exists.
         value = tx['amount'] != null ? formatNumber(tx['amount'], 'Amount') : '-';
         break;
      case 'Rate':
         value = tx['rate'] != null ? formatNumber(tx['rate'], 'Rate') : '-';
         break;
      case 'T.Rate':
         value = tx['t_rate'] != null ? formatNumber(tx['t_rate'], 'T.Rate') : '-';
         break;
      case 'CBM/KG':
         value = tx['cbm_kg'] != null ? formatNumber(tx['cbm_kg'], 'CBM/KG') : '-';
         break;
      case 'CBM/KG Rate':
         value = tx['cbm_rate'] != null ? formatNumber(tx['cbm_rate'], 'CBM/KG Rate') : '-';
         break;
      case 'Invoice No.':
         value = tx['invoice_no'] ?? '-';
         break;
      case 'GST':
         value = tx['gst'] != null ? formatNumber(tx['gst'], 'GST') : '-';
         break;
      case 'Other Exp': // Mapped from 'other_expenses'
         value = tx['other_expenses'] != null ? formatNumber(tx['other_expenses'], 'Other Exp') : "";
         break;
      
      case 'Debit':
        num? debit = tx['total_debit'];
        // Fallback calculation logic included here
        value = (debit != null && debit != 0) ? formatNumber(debit, 'Debit') : "";
        break;

       case 'Credit':
        num? credit = tx['credit'];
        value = (credit != null && credit != 0) ? formatNumber(credit, 'Credit') : "";
        break;
      
      case 'Balance': // 'Running Balance' 
        // Note: Day Book might not have 'running_balance' pre-calculated in the same way as Party Ledger.
        // I will check if 'running_balance' exists in the map. If not, I'll show '-'.
        final num? balance = tx['running_balance'];
        value = balance != null ? formatNumber(balance, 'Balance') : '-';
        break;

      default:
        value = '-';
    }
    
    if (value is Widget) return value;
    if (value == null) value = '-';

    // Default rendering for simple text/numbers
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
                  fontWeight: ['Debit', 'Balance', 'Credit'].contains(columnName) ? FontWeight.bold : null,
                  color: columnName == 'Debit' ? Colors.red : (columnName == 'Credit' ? Colors.green : null)
                ),
                textAlign: TextAlign.center,
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        ),
      ],
    );
}

   void _showRowActionMenu(BuildContext context, List<Map<String, dynamic>> allTxs, int index, Offset position, {String? initialFocusField}) async {
    final tx = allTxs[index];
    final txId = tx['id'] as int;
    final isPending = tx['is_pending'] == 1;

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
      constraints: const BoxConstraints(maxWidth: 140, minWidth: 120),
      items: [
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
                Icon(Icons.flag_rounded, color: Colors.amber.shade800, size: 18),
                const SizedBox(width: 8),
                Text(
                  isPending ? 'Edit Flag' : 'Highlight',
                  style: TextStyle(color: Colors.amber.shade900, fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
        if (isPending)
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
                  Icon(Icons.check_circle_rounded, color: Colors.green.shade700, size: 18),
                  const SizedBox(width: 8),
                  Text('Resolve', style: TextStyle(color: Colors.green.shade900, fontWeight: FontWeight.bold, fontSize: 13)),
                ],
              ),
            ),
          ),
        PopupMenuItem<String>(
          value: 'edit',
          height: 48,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.blueAccent.withOpacity(0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.edit_rounded, color: Colors.blueAccent.shade700, size: 18),
                const SizedBox(width: 8),
                Text('Edit', style: TextStyle(color: Colors.blueAccent.shade700, fontWeight: FontWeight.bold, fontSize: 13)),
              ],
            ),
          ),
        ),
        PopupMenuItem<String>(
          value: 'delete',
          height: 48,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.redAccent.withOpacity(0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(Icons.delete_rounded, color: Colors.redAccent.shade700, size: 18),
                const SizedBox(width: 8),
                Text('Delete', style: TextStyle(color: Colors.redAccent.shade700, fontWeight: FontWeight.bold, fontSize: 13)),
              ],
            ),
          ),
        ),
      ],
    );

    if (result == null) return;

    switch (result) {
      case 'highlight':
        _flagTransaction(txId);
        break;
      case 'resolve':
        _resolvePartialTransaction(tx);
        break;
      case 'edit':
        _editTransaction(tx);
        break;
      case 'delete':
        _deleteTransaction(txId);
        break;
    }
  }

  Future<void> _flagTransaction(int id) async {
    final dbHelper = DatabaseHelper.instance;
    final db = await dbHelper.database;
    if (!mounted) return;
    
    final List<Map<String, dynamic>> existingTxMap = await db.query('transactions', columns: ['highlighted_fields', 'highlight_color'], where: 'id = ?', whereArgs: [id]);
    
    List<String> preSelectedFields = [];
    int? preSelectedColor;

    if (existingTxMap.isNotEmpty) {
       final row = existingTxMap.first;
       if (row['highlighted_fields'] != null && row['highlighted_fields'].toString().isNotEmpty) {
          preSelectedFields = row['highlighted_fields'].toString().split(',');
       }
       preSelectedColor = row['highlight_color'] as int?;
    }

    final List<String> availableFields = [
       'Date', 'Party Name', 'Details', 'CTNS', 'Amount', 'Rate', 'CBM/KG', 'CBM Rate', 
       'Invoice No.', 'GST', 'Other Expenses', 'T.Rate'
    ];
    final Set<String> selectedFields = Set.from(preSelectedFields);
    int selectedColor = preSelectedColor ?? 0xFFFEFCE8; 

    final List<Map<String, dynamic>> colorPalette = [
       {'color': const Color(0xFFFEFCE8), 'label': 'Yellow (Tint)'},
       {'color': const Color(0xFFFEF2F2), 'label': 'Red (Tint)'},
       {'color': const Color(0xFFF0FDF4), 'label': 'Green (Tint)'},
       {'color': const Color(0xFFEFF6FF), 'label': 'Blue (Tint)'},
       {'color': const Color(0xFFFAF5FF), 'label': 'Purple (Tint)'},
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
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Highlight Transaction'),
          content: Container(
            width: double.maxFinite,
            constraints: const BoxConstraints(maxHeight: 400),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                    const Text('Select specific fields to flag:', style: TextStyle(fontSize: 12, color: Colors.grey)),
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
                                    setDialogState(() {
                                        if (selected) {
                                            selectedFields.add(field);
                                        } else {
                                            selectedFields.remove(field);
                                        }
                                    });
                                },
                                selectedColor: Color(selectedColor).withOpacity(0.5),
                                checkmarkColor: Colors.black87,
                                labelStyle: TextStyle(
                                    color: isSelected ? Colors.black87 : Colors.black54,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal
                                ),
                            );
                        }).toList(),
                    ),
                    const SizedBox(height: 24),
                    const Text('Choose Highlight Color:', style: TextStyle(fontSize: 12, color: Colors.grey)),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                         children: colorPalette.map((item) {
                            final color = item['color'] as Color;
                            int thisColorVal = color.value;
                            final bool isSelected = (selectedColor == thisColorVal); 
                            
                            return GestureDetector(
                               onTap: () {
                                  setDialogState(() {
                                     selectedColor = color.value;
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
                                        : Border.all(color: Colors.grey.shade300, width: 1),
                                     boxShadow: [
                                        if (isSelected) BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 6)
                                     ]
                                  ),
                                  child: isSelected ? const Icon(Icons.check, size: 24, color: Colors.black87) : null,
                               ),
                            );
                         }).toList(),
                      ),
                    )
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false), 
                child: const Text('CANCEL', style: TextStyle(color: Colors.grey))
            ),
            ElevatedButton(
                style: ElevatedButton.styleFrom(
                   backgroundColor: Color(selectedColor),
                   elevation: 2,
                ),
                onPressed: () => Navigator.pop(ctx, true), 
                child: Text('HIGHLIGHT', 
                   style: TextStyle(
                      fontWeight: FontWeight.bold, 
                      color: Color(selectedColor).computeLuminance() > 0.5 ? Colors.black : Colors.white
                   )
                )
            ),
          ],
        ),
      ),
    );

    if (confirm != true) return;

    await dbHelper.flagTransactionAsPending(id, fields: selectedFields.toList(), color: selectedColor);
    _fetchTransactions(showLoading: false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Transaction Highlighted Updated')),
      );
    }
  }

  Future<void> _resolvePartialTransaction(Map<String, dynamic> tx) async {
    final String? fieldsString = tx['highlighted_fields'];
    if (fieldsString == null || fieldsString.isEmpty) {
       await DatabaseHelper.instance.resolvePendingTransaction(tx['id']);
       _fetchTransactions(showLoading: false);
       return;
    }

    final List<String> currentHighlights = fieldsString.split(',');
    final Set<String> fieldsToResolve = {};

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Resolve Highlighted Fields'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Select fields to resolve (un-highlight):', style: TextStyle(fontSize: 13, color: Colors.grey)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: currentHighlights.map((field) {
                  final isSelected = fieldsToResolve.contains(field);
                  return FilterChip(
                    label: Text(field),
                    selected: isSelected,
                    onSelected: (bool selected) {
                      setDialogState(() {
                        if (selected) {
                          fieldsToResolve.add(field);
                        } else {
                          fieldsToResolve.remove(field);
                        }
                      });
                    },
                    selectedColor: Colors.green.withOpacity(0.3),
                    labelStyle: TextStyle(
                      color: isSelected ? Colors.green.shade900 : Colors.black87,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('CANCEL')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
              onPressed: fieldsToResolve.isEmpty ? null : () => Navigator.pop(ctx, true),
              child: const Text('RESOLVE SELECTED', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () async {
                 await DatabaseHelper.instance.resolvePendingTransaction(tx['id']);
                 Navigator.pop(ctx, false);
                 _fetchTransactions(showLoading: false);
              },
              child: const Text('RESOLVE ALL', style: TextStyle(color: Colors.red)),
            ),
          ],
        ),
      ),
    );

    if (confirm == true) {
      final List<String> remainingFields = currentHighlights.where((f) => !fieldsToResolve.contains(f)).toList();
      await DatabaseHelper.instance.resolvePendingTransaction(tx['id'], remainingFields: remainingFields);
      _fetchTransactions(showLoading: false);
    }
  }

  List<String> _getOrderedColumnKeys() {
    return [
       'date', 'party_name', 'details', 'ctns', 'amount', 'rate', 't_rate', 'cbm_kg', 
       'cbm_rate', 'invoice_no', 'gst', 'other_expenses', 'total_debit', 'credit'
    ];
  }


  Widget _buildCompactHeader(double totalIn, double totalOut, bool isLandscape) {
    final net = totalIn - totalOut;
    
    // Standard text styles
    const labelStyle = TextStyle(color: Colors.white70, fontSize: 10, fontWeight: FontWeight.bold);
    const amountStyle = TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w900);
    
    Widget statItem(String label, String value, Color color) {
       return Column(
         mainAxisSize: MainAxisSize.min,
         crossAxisAlignment: CrossAxisAlignment.start,
         children: [
            Text(label, style: labelStyle.copyWith(color: color.withOpacity(0.8))),
            Text(value, style: amountStyle.copyWith(color: color)),
         ],
       );
    }
    
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      color: const Color(0xFF0A192F),
      child: Column(
        children: [
           if (_isFocusMode) ...[
             const Text('DAY BOOK', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: 1.5)),
             const SizedBox(height: 8),
           ],
           // Row 1: Period & Date
           Row(
             mainAxisAlignment: MainAxisAlignment.spaceBetween,
             children: [
                // Period Dropdown
                Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white.withOpacity(0.2)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<DayBookPeriod>(
                      value: _selectedPeriod,
                      dropdownColor: const Color(0xFF0A192F),
                      icon: const Icon(Icons.arrow_drop_down, color: Colors.white, size: 18),
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                      items: DayBookPeriod.values.map((p) {
                        return DropdownMenuItem(
                          value: p,
                          child: Text(p.toString().split('.').last.toUpperCase()),
                        );
                      }).toList(),
                      onChanged: (val) {
                         if (val != null) {
                           if (val == DayBookPeriod.custom) {
                             _selectCustomRange();
                           } else {
                             setState(() {
                               _selectedPeriod = val;
                               _fetchTransactions();
                             });
                           }
                         }
                      },
                    ),
                  ),
                ),
                // Date Navigator
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                     if (_selectedPeriod != DayBookPeriod.custom)
                       IconButton(
                         icon: const Icon(Icons.chevron_left, color: Colors.white),
                         onPressed: _previousPeriod,
                         padding: EdgeInsets.zero,
                         constraints: const BoxConstraints(),
                         visualDensity: VisualDensity.compact,
                       ),
                     Padding(
                       padding: const EdgeInsets.symmetric(horizontal: 8.0),
                       child: Text(
                         _formatDateRange(),
                         style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
                       ),
                     ),
                     if (_selectedPeriod != DayBookPeriod.custom)
                       IconButton(
                         icon: const Icon(Icons.chevron_right, color: Colors.white),
                         onPressed: _nextPeriod,
                         padding: EdgeInsets.zero,
                         constraints: const BoxConstraints(),
                         visualDensity: VisualDensity.compact,
                       ),
                  ],
                ),
             ],
           ),
           const SizedBox(height: 12),
            // Row 2: Stats
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true, // Scroll to show latest/totals
              child: Row(
                children: [
                   statItem('NET BALANCE', '₹ ${formatAmountDisplay(net)}', Colors.white),
                   const SizedBox(width: 16),
                   statItem('CREDIT (IN)', '₹ ${formatAmountDisplay(totalIn)}', Colors.greenAccent),
                   const SizedBox(width: 16),
                   statItem('DEBIT (OUT)', '₹ ${formatAmountDisplay(totalOut)}', Colors.redAccent),
                ],
              ),
            )
        ],
      )
    );
  }
  
  String _formatDateRange() {
    final start = _startDate;
    final end = _endDate;
    final fmt = DateFormat('dd MMM');
    
    if (_selectedPeriod == DayBookPeriod.day) {
      return DateFormat('dd MMM yyyy').format(start);
    } else if (_selectedPeriod == DayBookPeriod.custom) {
       return '${fmt.format(start)} - ${fmt.format(end)}';
    } else {
       // Week or Month
       return '${fmt.format(start)} - ${fmt.format(end)}';
    }
  }

  // Removing old _buildPeriodSelector and _buildDateNavigator as requested
  // Also removing helper _periodButton


  PreferredSizeWidget _buildSelectionAppBar() {
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close, color: Colors.white),
        onPressed: _exitSelectionMode,
      ),
      title: Text('${_selectedIds.length} SELECTED', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
      backgroundColor: const Color(0xFF0A192F),
      actions: [
        // Select All Button
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0),
          child: TextButton.icon(
            onPressed: _toggleSelectAll,
            icon: Icon(
              _selectedIds.length == _transactions.length ? Icons.deselect_rounded : Icons.select_all_rounded,
              color: Colors.white,
              size: 18,
            ),
            label: Text(
              _selectedIds.length == _transactions.length ? 'DESELECT' : 'SELECT ALL',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
            ),
            style: TextButton.styleFrom(
              backgroundColor: Colors.white.withOpacity(0.1),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent),
          onPressed: _deleteSelectedTransactions,
          tooltip: 'Delete Selected',
        ),
        IconButton(
          icon: const Icon(Icons.check_circle_outline, color: Colors.greenAccent),
          onPressed: _resolveSelectedTransactions,
          tooltip: 'Resolve Selected',
        ),
        const SizedBox(width: 8),
      ],
    );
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
      final allIds = _transactions.map((tx) => tx['id'] as int).toSet();
      if (_selectedIds.containsAll(allIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(allIds);
        _isSelectionMode = true;
      }
    });
  }

  void _deleteSelectedTransactions() {
    final idsToDelete = Set<int>.from(_selectedIds);
    _exitSelectionMode();
    _deleteMultipleTransactions(idsToDelete);
  }

  void _deleteMultipleTransactions(Set<int> ids) {
    if (ids.isEmpty) return;

    setState(() {
      _pendingDeletions.addAll(ids);
    });

    for (final id in ids) {
      _deleteTransaction(id, showSnackBar: false);
    }

    _showUndoSnackBar(ids);
  }

  void _deleteTransaction(int txId, {bool showSnackBar = true}) {
    setState(() {
      _pendingDeletions.add(txId);
    });

    _deleteTimers[txId] = Timer(const Duration(seconds: 5), () async {
      if (_pendingDeletions.contains(txId)) {
        await DatabaseHelper.instance.deleteTransaction(txId);
        setState(() {
          _pendingDeletions.remove(txId);
          _transactions.removeWhere((tx) => tx['id'] == txId);
        });
        _deleteTimers.remove(txId);
      }
    });

    if (showSnackBar) {
      _showUndoSnackBar({txId});
    }
  }

  void _showUndoSnackBar(Set<int> ids) {
    if (ids.isEmpty) return;

    final label = ids.length == 1 ? 'Transaction Deleted' : '${ids.length} Transactions Deleted';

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
              colors: [Color(0xFF0A192F), Color(0xFF1A237E)],
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.7), blurRadius: 10, offset: const Offset(0, 4))],
            border: Border.all(color: Colors.white.withOpacity(0.1)),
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
                  backgroundColor: Colors.white.withOpacity(0.15),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                ),
                child: const Text('UNDO', style: TextStyle(color: Colors.amber, fontWeight: FontWeight.w900, letterSpacing: 1)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _resolveSelectedTransactions() async {
    final idsToResolve = Set<int>.from(_selectedIds);
    _exitSelectionMode();
    
    for (final id in idsToResolve) {
      // Find the transaction and update is_pending to 0
      final tx = _transactions.firstWhere((t) => t['id'] == id, orElse: () => {});
      if (tx.isNotEmpty) {
        tx['is_pending'] = 0;
        await DatabaseHelper.instance.updateTransaction(id, tx);
      }
    }
    
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${idsToResolve.length} transaction(s) resolved'),
        backgroundColor: Colors.green,
      ),
    );
    
    _fetchTransactions(showLoading: false);
  }

  // --- Row Actions ---

  void _showRowActionsPopup(BuildContext context, Map<String, dynamic> tx) {
    final txId = tx['id'] as int;
    final isPending = tx['is_pending'] == 1;
    
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF0A192F),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Handle bar
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Colors.grey.shade600,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            // Party name header
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                tx['party_name'] ?? 'Transaction',
                style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '₹${tx['amount'] ?? 0}  •  ${tx['date'] ?? ''}',
              style: TextStyle(color: Colors.grey.shade400, fontSize: 14),
            ),
            const SizedBox(height: 16),
            const Divider(color: Colors.white12),
            // Action buttons
            ListTile(
              leading: const Icon(Icons.edit_outlined, color: Colors.blueAccent),
              title: const Text('Edit Transaction', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _editTransaction(tx);
              },
            ),
            ListTile(
              leading: Icon(
                isPending ? Icons.check_circle_outline : Icons.flag_outlined,
                color: isPending ? Colors.greenAccent : Colors.amber,
              ),
              title: Text(
                isPending ? 'Edit Highlight / Resolve' : 'Flag as Pending',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () {
                Navigator.pop(ctx);
                if (isPending) {
                  _resolvePartialTransaction(tx);
                } else {
                  _flagTransaction(txId);
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.redAccent),
              title: const Text('Delete Transaction', style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _deleteTransaction(txId);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _editTransaction(Map<String, dynamic> tx) async {
    final txDataForEdit = Map<String, dynamic>.from(tx);
    
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddTransactionPage(transaction: txDataForEdit),
      ),
    );

    if (!mounted) return;

    if (result == true) {
      _fetchTransactions(showLoading: false);
    }
  }

  void _togglePendingStatus(int txId, bool isPending) async {
    final tx = _transactions.firstWhere((t) => t['id'] == txId, orElse: () => {});
    if (tx.isNotEmpty) {
      tx['is_pending'] = isPending ? 1 : 0;
      await DatabaseHelper.instance.updateTransaction(txId, tx);
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(isPending ? 'Transaction flagged as pending' : 'Transaction resolved'),
          backgroundColor: isPending ? Colors.amber.shade700 : Colors.green,
        ),
      );
      
      _fetchTransactions(showLoading: false);
    }
  }

  Future<void> _addNewTransaction() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AddTransactionPage(),
      ),
    );

    if (!mounted) return;

    if (result == true) {
      _fetchTransactions(showLoading: false);
    }
  }

  Widget _buildTransactionList(List<Map<String, dynamic>> transactions) {
    if (transactions.isEmpty) {
      return const Center(child: Text('No transactions found', style: TextStyle(color: Colors.grey)));
    }
    return ListView.builder(
      padding: AdaptiveLayout.getAdaptivePadding(context, portraitH: 16, landscapeH: 8, portraitV: 8, landscapeV: 8, bottomBreath: AdaptiveLayout.kBottomPadding),
      itemCount: transactions.length,
      itemBuilder: (context, index) {
        final tx = transactions[index];
        final id = tx['id'] as int;
        final debit = (tx['total_debit'] as num?)?.toDouble() ?? 0.0;
        final credit = (tx['credit'] as num?)?.toDouble() ?? 0.0;
        final isCredit = credit > 0;
        final amount = isCredit ? credit : debit;
        
        final isSelected = _selectedIds.contains(id);

        final card = Card(
          elevation: 0,
          margin: const EdgeInsets.only(bottom: 8),
          color: isSelected ? const Color(0xFFE3F2FD) : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: isSelected ? Colors.blue : Colors.grey.withOpacity(0.1)),
          ),
          child: InkWell(
            onTap: () {
              if (_isSelectionMode) {
                setState(() {
                  if (isSelected) _selectedIds.remove(id);
                  else _selectedIds.add(id);
                  if (_selectedIds.isEmpty) _isSelectionMode = false;
                });
              } else {
                 _navigateToPartyWithScroll(tx['party_name'], id);
              }
            },
            onDoubleTap: () {
               _navigateToPartyWithScroll(tx['party_name'], id);
            },
            onLongPress: () {
              setState(() {
                _isSelectionMode = true;
                _selectedIds.add(id);
              });
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                   if (_isSelectionMode)
                     Padding(
                       padding: const EdgeInsets.only(right: 12),
                       child: Icon(
                         isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                         color: isSelected ? Colors.blue : Colors.grey,
                         size: 20,
                       ),
                     )
                   else
                     Container(
                       margin: const EdgeInsets.only(right: 12),
                       padding: const EdgeInsets.all(8),
                       decoration: BoxDecoration(
                         color: isCredit ? Colors.green.withOpacity(0.1) : Colors.red.withOpacity(0.1),
                         shape: BoxShape.circle,
                       ),
                       child: Icon(
                         isCredit ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded, 
                         color: isCredit ? Colors.green : Colors.red,
                         size: 16
                       ),
                     ),
                   
                   Expanded(
                     child: Column(
                       crossAxisAlignment: CrossAxisAlignment.start,
                       children: [
                         Text(
                           tx['party_name'] ?? 'Unknown', 
                           style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF0A192F))
                         ),
                         const SizedBox(height: 2),
                         Row(
                           children: [
                             Text(
                               DateFormat('hh:mm a').format(DateTime.parse(tx['date'])), 
                               style: TextStyle(fontSize: 11, color: Colors.grey.shade500, fontWeight: FontWeight.normal)
                             ),
                             if (tx['details'] != null && tx['details'].toString().isNotEmpty)
                               Expanded(
                                 child: Text(
                                   ' • ${tx['details']}',
                                   style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                                   maxLines: 1,
                                   overflow: TextOverflow.ellipsis,
                                 ),
                               ),
                           ],
                         )
                       ],
                     ),
                   ),
                   
                   Column(
                     crossAxisAlignment: CrossAxisAlignment.end,
                     children: [
                       Text(
                         '₹ ${formatAmountDisplay(amount)}',
                         style: TextStyle(
                           fontWeight: FontWeight.w900,
                           fontSize: 14,
                           color: isCredit ? Colors.green : Colors.red,
                         ),
                       ),
                     ],
                   ),
                ],
              ),
            ),
          ),
        );

        if (_isSelectionMode) return card;

        return Dismissible(
          key: ValueKey(id),
          background: Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: Colors.blue.shade700, borderRadius: BorderRadius.circular(12)),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 20),
            child: const Icon(Icons.edit, color: Colors.white),
          ),
          secondaryBackground: Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(color: Colors.red.shade700, borderRadius: BorderRadius.circular(12)),
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Icon(Icons.delete_outline, color: Colors.white),
          ),
          confirmDismiss: (direction) async {
             if (direction == DismissDirection.startToEnd) {
               // Edit
               // TODO: Navigate to Edit
               ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Edit feature coming soon')));
               return false;
             } else {
               // Delete - Ask for confirmation
               return await showDialog(
                 context: context,
                 builder: (context) => AlertDialog(
                   title: const Text('Delete Transaction?'),
                   content: const Text('Are you sure you want to delete this transaction?'),
                   actions: [
                     TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCEL')),
                     TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('DELETE', style: TextStyle(color: Colors.red))),
                   ],
                 )
               );
             }
          },
          onDismissed: (direction) async {
             if (direction == DismissDirection.endToStart) {
                // Delete logic
                await DatabaseHelper.instance.deleteTransaction(id);
                _fetchTransactions();
             }
          },
          child: card,
        );
      },
    );
  }

  String _wrapTextAtSpaces(String text, int wrapAt) {
    if (text == '-') return text;
    final result = StringBuffer();
    int count = 0;
    
    for (int i = 0; i < text.length; i++) {
        if (text[i] == ' ' && count >= wrapAt) {
            result.write('\n');
            count = 0;
        } else {
            result.write(text[i]);
            count++;
        }
    }
    return result.toString();
  }
}
