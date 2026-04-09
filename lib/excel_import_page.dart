import 'dart:async';
import 'dart:ui';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:excel/excel.dart' as excel_lib;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'database_helper.dart';
import 'number_formatting.dart';
import 'utils/excel_color_parser.dart'; // Still used for fallback/types
import 'utils/advanced_excel_parser.dart'; // <--- NEW
import 'utils/adaptive_layout.dart';

// --- MODELS & ENUMS ---
enum RowStatus { valid, partyNotFound, validationError }

class StagedTransaction {
  Map<String, dynamic> data;
  final Map<String, dynamic> originalData;
  RowStatus status;
  String errorMessage;
  int originalIndex;
  Set<String> errorColumns;
  int? highlightColor;
  Map<String, int> cellColors; // Hex color for each column header

  StagedTransaction({
    required this.data,
    required this.originalData,
    required this.originalIndex,
    this.status = RowStatus.valid,
    this.errorMessage = '',
    Set<String>? errorColumns,
    this.highlightColor,
    Map<String, int>? cellColors,
  }) : errorColumns = errorColumns ?? {},
       cellColors = cellColors ?? {};
}

// --- BACKGROUND PARSING FUNCTION ---
Map<String, dynamic> _parseExcelInBackground(List<int> bytes) {
  print('EXCEL_PARSER_VERSION: 13.0 (Advanced Theme Support)');

  // 1. Run Advanced Color Parser FIRST
  Map<String, int> advancedColors = {};
  final List<String> debugLogs = [];
  try {
    advancedColors = AdvancedColorParser.parse(bytes);
    debugLogs.add(
      'Advanced Parser found ${advancedColors.length} colored cells.',
    );
  } catch (e) {
    debugLogs.add('Advanced Parser Failed: $e');
  }

  // 2. Standard Parse
  final excel = excel_lib.Excel.decodeBytes(bytes);
  final sheet = excel.tables[excel.tables.keys.first]!;
  final headers = sheet.rows.first
      .map((cell) => cell?.value.toString().trim().toUpperCase() ?? '')
      .toList();
  final List<Map<String, dynamic>> rows = [];

  for (var i = 1; i < sheet.maxRows; i++) {
    final row = sheet.rows[i];
    if (row.isEmpty ||
        row.every((cell) => cell == null || cell.value == null)) {
      continue;
    }

    final Map<String, dynamic> rowData = {};
    int? firstCellColor;

    // Row Index in Excel (1-based usually, library uses 0-based for list but Data has rowIndex)
    // Excel XML rows are 1-based (A1).
    // The library `sheet.rows` is 0-indexed list where `rows[0]` is the first row of data.
    // If headers are `rows[0]`, then data starts at `rows[1]` which is Excel Row 2.
    final excelRowIndex = i + 1;

    for (var j = 0; j < headers.length; j++) {
      if (j < row.length && row[j] != null) {
        // row[j] is Data?
        final cell = row[j];
        if (cell != null) {
          rowData[headers[j]] = cell.value;

          // Resolve Column Letter (0 -> A, 1 -> B, 26 -> AA)
          final String colLetter = _getColumnIndexToLetter(j);
          final String cellAddress = '$colLetter$excelRowIndex';

          // Check Advanced Color
          if (advancedColors.containsKey(cellAddress)) {
            final colorCode = advancedColors[cellAddress]!;
            rowData['__color_${headers[j]}'] = colorCode;
            if (j == 0) firstCellColor = colorCode;
          } else {
            // Fallback to basic (though advanced should cover all if working)
            try {
              final color = ExcelColorParser.parseCellColor(cell);
              if (color != Colors.transparent && color != Colors.white) {
                final colorCode = color.value;
                rowData['__color_${headers[j]}'] = colorCode;
                if (j == 0) {
                  firstCellColor =
                      colorCode; // Prefer advanced if exists, but here advanced failed
                }
              }
            } catch (_) {}
          }
        }
      } else {
        rowData[headers[j]] = null;
      }
    }
    if (firstCellColor != null) rowData['__color'] = firstCellColor;
    rows.add(rowData);
  }
  return {'headers': headers, 'rows': rows, 'debug': debugLogs};
}

String _getColumnIndexToLetter(int index) {
  if (index < 0) return '';
  String result = '';
  int i = index;
  while (i >= 0) {
    result = String.fromCharCode((i % 26) + 65) + result;
    i = (i / 26).floor() - 1;
  }
  return result;
}

// --- PAGE WIDGET ---
enum ImportAction { resume, newFile }

class ExcelImportPage extends StatefulWidget {
  final ImportAction initialAction;
  final int? draftId;
  const ExcelImportPage({
    super.key,
    this.initialAction = ImportAction.resume,
    this.draftId,
  });

  @override
  State<ExcelImportPage> createState() => _ExcelImportPageState();
}

class _ExcelImportPageState extends State<ExcelImportPage>
    with SingleTickerProviderStateMixin {
  List<StagedTransaction> _stagedTransactions = [];
  List<String> _headers = [];
  bool _isLoading = false;
  final dbHelper = DatabaseHelper.instance;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  bool _isSearchExpanded = false;
  Timer? _undoTimer;
  int _undoCountdown = 3;
  StagedTransaction? _lastDeletedRow;

  int? _lastDeletedIndex;

  // Debug Logs
  List<String> _debugLogs = [];

  // State for re-mapping
  List<Map<String, dynamic>> _lastRawRows = [];
  List<String> _lastExcelHeaders = [];
  Map<String, String?> _lastMapping = {};
  OverlayEntry? _mixedErrorOverlayEntry;

  // State for visibility
  bool _showAllColumns = false;
  bool _fitToWidth =
      true; // Default to true as per user request for "fit on one screen"
  bool _isSumMode = false;
  Set<String> _selectedCells = {}; // Format: "originalIndex|header"

  // Drag-to-Select state
  bool _isDragging = false;
  Offset? _dragLastGlobalOffset;
  Timer? _selectionDelayTimer;

  // Cache for column widths to prevent lag during scroll
  Map<String, double>? _cachedColumnWidths;

  // Offset? _lastSumPopupOffset; // REMOVED
  final bool _showSumDetails = false; // Toggle for TAB button
  Timer? _autoScrollTimer;
  // String? _dragStartCellKey; // REMOVED unused field
  Offset? _dragStartGlobalOffset; // Initial touch point for threshold check
  String?
  _errorFilterColumn; // Column header to filter by errort for threshold check
  String _activeFooterMetric = 'SUM'; // 'SUM', 'COUNT', 'NUM'

  // Draft Persistence State
  bool _isInitializing = true;
  bool _isDraftSaving = false;
  Timer? _autoSaveTimer;
  DateTime? _lastDraftSave;

  int? _activeDraftId;
  bool _isFullScreen = false;

  // Scroll Controllers for 2D Sticky Header
  final ScrollController _verticalControllerLeft = ScrollController();
  final ScrollController _verticalControllerRight = ScrollController();
  final ScrollController _horizontalController = ScrollController();

  final GlobalKey _gridKey =
      GlobalKey(); // Outer container for display/auto-scroll
  final GlobalKey _dataAreaKey =
      GlobalKey(); // Inner data column for accurate mapping
  String?
  _dragLockedHeader; // Used to lock selection to a single column during drag
  int _activePointers = 0;
  Set<String> _gestureSelectedCells = {}; // Temporary set for current gesture
  int? _gestureStartRow; // To handle range interpolation
  bool _isScrollingGesture = false; // To distinguish scroll from select
  bool?
  _gestureIsRemoveMode; // true = unselecting, false = selecting, null = not determined yet

  void _syncScroll(ScrollController source, ScrollController target) {
    if (target.hasClients && source.offset != target.offset) {
      target.jumpTo(source.offset);
    }
  }

  static const List<String> _standardColumns = [
    'PARTY NAME',
    'DATE',
    'DETAILS',
    'CTNS',
    'AMOUNT',
    'RATE',
    'CBM/KG',
    'CBM/KG RATE',
    'T.RATE',
    'INVOICE NO.',
    'GST',
    'OTHER EXPENSES',
    'TOTAL DEBIT',
    'CREDIT',
  ];

  @override
  void initState() {
    super.initState();
    // Ensure standard system UI mode (nav bar visible) to prevent overlap in landscape
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.toUpperCase();
      });
    });

    // Link vertical scroll controllers
    _verticalControllerLeft.addListener(
      () => _syncScroll(_verticalControllerLeft, _verticalControllerRight),
    );
    _verticalControllerRight.addListener(
      () => _syncScroll(_verticalControllerRight, _verticalControllerLeft),
    );

    // Load Draft if requested
    if (widget.initialAction == ImportAction.resume) {
      _loadDraft(widget.draftId);
    } else {
      // Trigger pick immediately for new file
      setState(() {
        _isInitializing = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _pickAndParseExcel();
      });
    }
  }

  void _triggerAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(seconds: 2), () {
      _saveDraft();
    });
  }

  Future<void> _saveDraft() async {
    if (_stagedTransactions.isEmpty && _lastRawRows.isEmpty) return;

    setState(() {
      _isDraftSaving = true;
    });

    try {
      // Find a suitable party name for the draft label
      String draftPartyName = 'UNKNOWN PARTY';
      if (_stagedTransactions.isNotEmpty) {
        final firstValid = _stagedTransactions.firstWhere(
          (tx) => tx.data['PARTY NAME'] != null,
          orElse: () => _stagedTransactions.first,
        );
        draftPartyName =
            firstValid.data['PARTY NAME']?.toString() ?? 'MULTIPLE PARTIES';
      }

      final draftData = {
        'stagedTransactions': _stagedTransactions
            .map(
              (tx) => {
                'data': tx.data.map(
                  (k, v) => MapEntry(
                    k,
                    v is String || v is num || v == null ? v : v.toString(),
                  ),
                ),
                'originalData': tx.originalData.map(
                  (k, v) => MapEntry(
                    k,
                    v is String || v is num || v == null ? v : v.toString(),
                  ),
                ),
                'status': tx.status.index,
                'errorMessage': tx.errorMessage,
                'originalIndex': tx.originalIndex,
                'errorColumns': tx.errorColumns.toList(),
                'highlightColor': tx.highlightColor,
                'cellColors': tx.cellColors,
              },
            )
            .toList(),
        'headers': _headers,
        'excelHeaders': _lastExcelHeaders,
        'rawRows': _lastRawRows
            .map(
              (row) => row.map(
                (k, v) => MapEntry(
                  k,
                  v is String || v is num || v == null ? v : v.toString(),
                ),
              ),
            )
            .toList(),
        'mapping': _lastMapping,
      };

      final String importDate = DateFormat('dd/MM/yy').format(DateTime.now());

      final savedId = await dbHelper.saveExcelDraft(
        id: _activeDraftId,
        partyName: draftPartyName,
        importDate: importDate,
        rowCount: _stagedTransactions.length,
        data: draftData,
      );

      // Update persistent flag for Choice Popup
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('has_excel_draft', true);

      if (mounted) {
        setState(() {
          _activeDraftId = savedId;
          _isDraftSaving = false;
          _lastDraftSave = DateTime.now();
        });

        // inform the user if it was a manual save
        if (_autoSaveTimer == null || !_autoSaveTimer!.isActive) {
          _showDraftSavedDialog();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isDraftSaving = false;
        });
      }
      debugPrint('Draft Save Error: $e');
    }
  }

  Future<void> _loadDraft(int? id) async {
    try {
      Map<String, dynamic>? draft;
      if (id != null) {
        final fullDraft = await dbHelper.getExcelDraftById(id);
        if (fullDraft != null) {
          draft = jsonDecode(fullDraft['data'] as String);
          _activeDraftId = id;
        }
      } else {
        // Fallback to legacy/last draft if no ID
        final drafts = await dbHelper.getExcelDrafts();
        if (drafts.isNotEmpty) {
          final lastDraftId = drafts.first['id'] as int;
          final lastDraftFull = await dbHelper.getExcelDraftById(lastDraftId);
          if (lastDraftFull != null) {
            draft = jsonDecode(lastDraftFull['data'] as String);
            _activeDraftId = lastDraftId;
          }
        }
      }

      if (draft != null && mounted) {
        final List<dynamic> txsJson = draft['stagedTransactions'] ?? [];
        final List<StagedTransaction> transactions = txsJson
            .map(
              (json) => StagedTransaction(
                data: Map<String, dynamic>.from(json['data']),
                originalData: Map<String, dynamic>.from(json['originalData']),
                originalIndex: json['originalIndex'],
                status: RowStatus.values[json['status'] as int],
                errorMessage: json['errorMessage'] ?? '',
                errorColumns: Set<String>.from(json['errorColumns'] ?? []),
                highlightColor: json['highlightColor'],
                cellColors: Map<String, int>.from(json['cellColors'] ?? {}),
              ),
            )
            .toList();

        setState(() {
          _stagedTransactions = transactions;
          _headers = List<String>.from(draft!['headers'] ?? []);
          _lastExcelHeaders = List<String>.from(draft['excelHeaders'] ?? []);
          _lastRawRows =
              (draft['rawRows'] as List<dynamic>?)
                  ?.map((e) => Map<String, dynamic>.from(e))
                  .toList() ??
              [];
          _lastMapping = Map<String, String?>.from(draft['mapping'] ?? {});
          _cachedColumnWidths = null;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('⚡ Draft Restored Successfully'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Color(0xFF1E3A8A),
            duration: Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      debugPrint('Draft Load Error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isInitializing = false;
        });
      }
    }
  }

  Future<void> _clearDraft() async {
    await dbHelper.clearDraft('excel_import_current');
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('has_excel_draft');

    setState(() {
      _lastDraftSave = null;
    });
    debugPrint('DRAFT_STATUS_DEBUG: Draft cleared, flag set to FALSE');
  }

  void _showDraftSavedDialog() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        Future.delayed(const Duration(seconds: 1), () {
          if (Navigator.canPop(context)) Navigator.pop(context);
        });
        return Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 20,
                  spreadRadius: 5,
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_done, color: Colors.green, size: 28),
                  const SizedBox(width: 16),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'DRAFT SAVED',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF0A192F),
                          fontSize: 13,
                          letterSpacing: 1.0,
                        ),
                      ),
                      Text(
                        'Stored in local database',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.grey.shade600,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _toggleFullScreen(bool enable) {
    if (!mounted) return;
    if (_isFullScreen == enable) return;

    setState(() {
      _isFullScreen = enable;
      if (_isFullScreen) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: SystemUiOverlay.values,
        );
      }
    });
  }

  @override
  void dispose() {
    if (_isFullScreen) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.manual,
        overlays: SystemUiOverlay.values,
      );
    }
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
    _undoTimer?.cancel();
    _searchController.dispose();
    _mixedErrorOverlayEntry?.remove();
    _mixedErrorOverlayEntry = null;
    _verticalControllerLeft.dispose();
    _verticalControllerRight.dispose();
    _horizontalController.dispose();
    _autoScrollTimer?.cancel();
    _autoSaveTimer?.cancel();
    super.dispose();
  }

  // --- CORE LOGIC ---

  Map<String, double> _getCalculatedWidths(
    List<StagedTransaction> transactions,
    List<String> visibleHeaders,
  ) {
    final Map<String, double> widths = {};
    for (final h in visibleHeaders) {
      final double headerBase =
          (h.length * 8.0) / (h.contains(' ') ? 1.5 : 1.0) + 16;
      final double minFromConfig = _getColumnWidth(h);
      widths[h] = headerBase > minFromConfig ? headerBase : minFromConfig;
    }
    widths['ACT'] = _getColumnWidth('ACT');

    for (final tx in transactions) {
      for (final h in visibleHeaders) {
        String val = tx.data[h]?.toString() ?? '';

        // Use formatted value for better width estimation
        if ([
          'AMOUNT',
          'RATE',
          'CBM/KG',
          'CBM/KG RATE',
          'T.RATE',
          'GST',
          'OTHER EXPENSES',
          'CREDIT',
          'TOTAL DEBIT',
        ].contains(h.toUpperCase())) {
          if (h == 'TOTAL DEBIT' &&
              (val.isEmpty || val == '0' || val == '0.00')) {
            final calc = _calculateDisplayTotalDebit(tx);
            if (calc != 0) val = formatNumber(calc, h);
          } else {
            val = formatNumber(tx.data[h], h);
          }
        } else if (h == 'DATE' && tx.data[h] != null) {
          // Basic date length approximation
          val = '00-00-0000';
        }

        double currentContentWidth = (val.length * 8.5) + 20;
        if (h == 'DATE') currentContentWidth = 90;
        if (currentContentWidth > widths[h]!) {
          final double maxW = (h == 'DETAILS' || h == 'PARTY NAME') ? 300 : 180;
          widths[h] = currentContentWidth > maxW ? maxW : currentContentWidth;
        }
      }
    }
    return widths;
  }

  void _startAutoScrollTimer() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = Timer.periodic(const Duration(milliseconds: 50), (
      timer,
    ) {
      if (!_isDragging || _dragLastGlobalOffset == null) {
        _stopAutoScrollTimer();
        return;
      }

      final RenderBox? box =
          _gridKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) return;

      final localOffset = box.globalToLocal(_dragLastGlobalOffset!);
      final size = box.size;

      double scrollV = 0;
      double scrollH = 0;

      if (localOffset.dy < 80) {
        scrollV = -25;
      } else if (localOffset.dy > size.height - 80) {
        scrollV = 25;
      }

      if (localOffset.dx < 80) {
        scrollH = -25;
      } else if (localOffset.dx > size.width - 80) {
        scrollH = 25;
      }

      bool moved = false;
      if (scrollV != 0) {
        if (_verticalControllerRight.hasClients) {
          final newOffset = (_verticalControllerRight.offset + scrollV).clamp(
            0.0,
            _verticalControllerRight.position.maxScrollExtent,
          );
          _verticalControllerRight.jumpTo(newOffset);
          if (_verticalControllerLeft.hasClients) {
            _verticalControllerLeft.jumpTo(newOffset);
          }
          moved = true;
        }
      }

      if (scrollH != 0 && _horizontalController.hasClients) {
        final newOffset = (_horizontalController.offset + scrollH).clamp(
          0.0,
          _horizontalController.position.maxScrollExtent,
        );
        _horizontalController.jumpTo(newOffset);
        moved = true;
      }

      if (moved) {
        _updateSelectionFromOffset(_dragLastGlobalOffset!);
      }
    });
  }

  void _stopAutoScrollTimer() {
    _autoScrollTimer?.cancel();
    _autoScrollTimer = null;
  }

  void _updateSelectionFromOffset(Offset globalOffset) {
    if (!_isSumMode) return;

    // 2. Get cell selection relative to the data area (data-space pixels)
    final RenderBox? dataBox =
        _dataAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (dataBox == null) return;

    final dataLocalOffset = dataBox.globalToLocal(globalOffset);

    // Horizontal (already full width due to SizedBox, so includes horizontal scroll)
    final double x = dataLocalOffset.dx;

    // Vertical (Visual top, needs scroll offset)
    final double scrolloffsetY = _verticalControllerRight.hasClients
        ? _verticalControllerRight.offset
        : 0;
    final double y = dataLocalOffset.dy + scrolloffsetY;

    // Ignore ACT column or negative
    if (x < 60) return;
    // if (y < 0) return; // Allow selecting from top even if slightly off? No.

    int rowIdx = (y / 45).floor(); // 45 is cell height
    if (y < 0) rowIdx = 0;

    final transactions = _getFilteredTransactions();
    // Clamp rowIdx
    if (rowIdx < 0) rowIdx = 0;
    if (rowIdx >= transactions.length) rowIdx = transactions.length - 1;

    final visibleHeaders = _headers
        .where((h) => _showAllColumns || _lastMapping[h] != null)
        .toList();

    // Recalculate widths to be safe or use cache
    final widths =
        _cachedColumnWidths ??
        _getCalculatedWidths(transactions, visibleHeaders);

    String? targetHeader;
    double currentX = 60; // START AFTER ACT COLUMN!

    for (final h in visibleHeaders) {
      final w = widths[h] ?? _getColumnWidth(h); // Fallback
      if (x >= currentX && x < currentX + w) {
        targetHeader = h;
        break;
      }
      currentX += w;
    }

    if (targetHeader != null) {
      // LOCK TO INITIAL COLUMN DURING DRAG
      if (_isDragging) {
        if (_dragLockedHeader == null) {
          _dragLockedHeader = targetHeader;
        } else if (targetHeader != _dragLockedHeader) {
          return; // Ignore selection in other columns
        }
      }

      // Range Selection Logic
      final int startRow = _gestureStartRow ?? rowIdx;
      // Interpolate from startRow to rowIdx
      final int minRow = startRow < rowIdx ? startRow : rowIdx;
      final int maxRow = startRow > rowIdx ? startRow : rowIdx;

      // Calculate temporary selection for this gesture
      final Set<String> currentGestureSet = {};
      for (int i = minRow; i <= maxRow; i++) {
        final tx = transactions[i];
        currentGestureSet.add('${tx.originalIndex}|$targetHeader');
      }

      // Determine mode if not yet set
      if (_gestureIsRemoveMode == null) {
        if (_gestureStartRow != null &&
            _gestureStartRow! < transactions.length) {
          final startTx = transactions[_gestureStartRow!];
          final startKey = '${startTx.originalIndex}|$targetHeader';
          _gestureIsRemoveMode = _gestureSelectedCells.contains(startKey);
        } else {
          _gestureIsRemoveMode = false;
        }
      }

      // Update Selection
      setState(() {
        // Reset to initial state before this gesture
        final baseSet = Set<String>.from(_gestureSelectedCells);

        if (_gestureIsRemoveMode == true) {
          baseSet.removeAll(currentGestureSet);
        } else {
          baseSet.addAll(currentGestureSet);
        }
        _selectedCells = baseSet;
      });
    }
  }

  void _initializeGestureStart(Offset globalOffset) {
    final RenderBox? dataBox =
        _dataAreaKey.currentContext?.findRenderObject() as RenderBox?;
    if (dataBox == null) return;
    final local = dataBox.globalToLocal(globalOffset);
    // Add Vertical Scroll Offset
    final double scrolloffsetY = _verticalControllerRight.hasClients
        ? _verticalControllerRight.offset
        : 0;
    final double y = local.dy + scrolloffsetY;

    _gestureStartRow = (y / 45).floor();
    if (_gestureStartRow! < 0) _gestureStartRow = 0;
  }

  void _updateSelectionFromOffsetInternal(Offset globalOffset) {
    _updateSelectionFromOffset(globalOffset);
  }

  Future<void> _pickAndParseExcel() async {
    // 0. Auto-Save current session as a new draft if it has data
    if (_stagedTransactions.isNotEmpty || _lastRawRows.isNotEmpty) {
      await _saveDraft();
      // Reset for new file
      _activeDraftId = null;
    }

    setState(() {
      _isLoading = true;
      _stagedTransactions = [];
      _headers = [];
      _cachedColumnWidths = null; // Clear cache
    });
    try {
      final FilePickerResult? result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['xlsx', 'xls'],
      );
      if (result != null) {
        final bytes = await File(result.files.single.path!).readAsBytes();
        final parsedData = await compute(_parseExcelInBackground, bytes);
        final List<String> headers = parsedData['headers'];
        final List<Map<String, dynamic>> rawRows = parsedData['rows'];

        // Save for Remap
        _lastExcelHeaders = headers;
        _lastRawRows = rawRows;
        _lastMapping = {}; // Reset mapping state

        // Prepare initial mapping for ALL standard columns
        // - If header exists in Excel, pre-map it
        // - If not, it's null (unmapped)
        final Map<String, String?> initialMapping = {};
        bool hasMissing = false;

        for (var col in _standardColumns) {
          if (headers.contains(col)) {
            initialMapping[col] = col;
          } else {
            initialMapping[col] = null;
            hasMissing = true;
          }
        }

        // Show dialog if there are missing columns OR just to confirm mapping if we want (currently only triggers if missing)
        // User asked to see ALL mapped columns "below" the missing ones.
        // So we should trigger this if there are *any* missing, passing the full mapping.

        Map<String, String> columnMapping = {};
        if (hasMissing) {
          // Calculate widely used headers (mapped by auto-match)
          final usedHeaders = _standardColumns
              .where((col) => headers.contains(col))
              .toSet();

          final userMapping = await _showColumnMappingDialog(
            initialMapping, // Pass the full map
            headers,
            rawRows.isNotEmpty ? rawRows.first : {},
            usedHeaders,
          );
          if (userMapping == null) {
            setState(() {
              _isLoading = false;
            });
            return; // User cancelled
          }
          columnMapping = userMapping;

          // Update history
          _lastMapping.addAll(columnMapping);
        } else {
          // Even if no missing, we should store the initial valid mapping for re-map
          _lastMapping.addAll(initialMapping);
        }

        // Store Debug Logs
        if (parsedData.containsKey('debug')) {
          _debugLogs = List<String>.from(parsedData['debug']);
          for (var log in _debugLogs) {
            print('EXCEL_LOG: $log');
          }
        } else {
          _debugLogs = [];
        }

        final List<StagedTransaction> transactions = [];
        for (int i = 0; i < rawRows.length; i++) {
          final Map<String, dynamic> mappedRow = {};

          // Apply mapping or direct copy
          for (var standardCol in _standardColumns) {
            if (headers.contains(standardCol)) {
              mappedRow[standardCol] = rawRows[i][standardCol];
            } else if (columnMapping.containsKey(standardCol)) {
              final mappedHeader = columnMapping[standardCol];
              if (mappedHeader != null && mappedHeader.isNotEmpty) {
                mappedRow[standardCol] = rawRows[i][mappedHeader];
              }
            }
          }

          // Also keep any extra columns if needed? Maybe not.
          // The app only uses standard columns.

          // Extract specific cell colors from rowData using the keys we added
          final Map<String, int> extractedCellColors = {};

          // We need to map the 'Excel Header' to the 'Standard Header' to assign color correctly
          // rowData contains keys as Excel Headers (initially)?
          // Wait, parsedData['rows'] keys are from `headers` list which are Uppercase Excel Headers.
          // mappedRow uses _standardColumns.

          for (var standardCol in _standardColumns) {
            // Find which Excel header maps to this standardCol
            String? excelHeader;
            if (headers.contains(standardCol)) {
              excelHeader = standardCol;
            } else if (columnMapping.containsKey(standardCol)) {
              excelHeader = columnMapping[standardCol];
            }

            if (excelHeader != null) {
              // Check if we have a color for this excel header
              final colorKey = '__color_$excelHeader';
              if (rawRows[i].containsKey(colorKey)) {
                final cVal = rawRows[i][colorKey];
                // IMPORTANT: Store using the STANDARD column key so editing works correctly downstream
                extractedCellColors[standardCol] = cVal;
                if (i < 5) {
                  print(
                    'EXCEL_MAP_SUCCESS: Row $i Col $standardCol -> 0x${cVal.toRadixString(16)}',
                  );
                }
              }
            }
          }

          // If we found colors, we must treat those specific fields as "Highlighted" (pseudo-error) so they appear in Pending
          final Set<String> activeErrorCols = {};
          if (extractedCellColors.isNotEmpty) {
            for (var k in extractedCellColors.keys) {
              activeErrorCols.add(k); // Uses standard Key e.g. 'AMOUNT'
            }
          }

          // Determine Initial Status
          // If we have colors, it implies "Pending Review", so we should NOT mark as fully valid if we want it to show in Pending Page?
          // Actually, if status is Valid, it imports directly. We need it to be Pending?
          // The user wants granular highlights.

          RowStatus initialStatus = RowStatus.valid;
          // Assuming 'errorMessage' is the variable that would hold an initial error message
          // If there's an existing error message from parsing, it should take precedence.
          const String initialErrorMessage =
              ''; // Initialize an empty error message

          // If we have colors, it implies "Pending Review", so we should NOT mark as fully valid if we want it to show in Pending Page?
          // Actually, if status is Valid, it imports directly. We need it to be Pending?
          // The user wants granular highlights.

          if (extractedCellColors.isNotEmpty) {
            // Treat colored rows as "Pseudo-Error" / "Pending" so they can be imported but flagged?
            // Or if Valid, does it import as Pending?
            // We'll trust the errorColumns to carry the info, but currently valid rows might lose this?

            // If we want it to be "Pending" in the main app, we usually need it to look "Staged".
            // But if we import, we construct the map.
            initialStatus = RowStatus.valid;
          }

          transactions.add(
            StagedTransaction(
              data: mappedRow,
              originalData: Map<String, dynamic>.from(mappedRow),
              originalIndex: i,
              status: initialStatus,
              errorMessage: initialErrorMessage, // Use the new variable
              errorColumns: activeErrorCols,
              highlightColor: rawRows[i]['__color'],
              cellColors: extractedCellColors,
            ),
          );
        }
        await _validateAllTransactions(transactions);

        setState(() {
          _headers = _standardColumns; // We now use standard headers
          _stagedTransactions = transactions;
          _cachedColumnWidths = null; // New data, clear cache
        });
        _triggerAutoSave();
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e'), backgroundColor: Colors.red),
      );
    }
    setState(() {
      _isLoading = false;
    });
    _showMixedErrorOverlay();
  }

  Future<void> _validateAllTransactions(
    List<StagedTransaction> transactions,
  ) async {
    await Future.wait(transactions.map((tx) => _validateSingleTransaction(tx)));
  }

  Future<void> _validateSingleTransaction(StagedTransaction tx) async {
    tx.status = RowStatus.valid;
    tx.errorMessage = '';
    tx.errorColumns.clear();

    final dateValue = tx.data['DATE'];
    if (dateValue == null || dateValue.toString().trim().isEmpty) {
      tx.status = RowStatus.validationError;
      tx.errorMessage = 'Date is missing.';
      tx.errorColumns.add('DATE');
      return;
    }

    // Strict Date Validation
    if (dateValue is DateTime) {
      // Ideally we store it as ISO string if we want consistency, but keeping object is fine for now until insertion
      // Actually, let's normalize to string to ensure consistency
      tx.data['DATE'] = dateValue.toIso8601String();
    } else {
      final strVal = dateValue.toString().trim();
      final ddMmYyyyRegex = RegExp(r'^\d{2}-\d{2}-\d{4}$');
      final yyyyMmDdRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');
      // Allow already normalized ISO strings
      final isoRegex = RegExp(r'^\d{4}-\d{2}-\d{2}T');

      if (isoRegex.hasMatch(strVal)) {
        // Already ISO, ensure it is parseable
        try {
          DateTime.parse(strVal);
          // It's valid, keep it
        } catch (e) {
          tx.status = RowStatus.validationError;
          tx.errorMessage = 'Invalid ISO Date.';
          tx.errorColumns.add('DATE');
        }
      } else if (ddMmYyyyRegex.hasMatch(strVal)) {
        // Parse dd-mm-yyyy
        try {
          final parts = strVal.split('-');
          final day = int.parse(parts[0]);
          final month = int.parse(parts[1]);
          final year = int.parse(parts[2]);
          final dt = DateTime(year, month, day);
          tx.data['DATE'] = dt.toIso8601String();
        } catch (e) {
          tx.status = RowStatus.validationError;
          tx.errorMessage = 'Invalid Date values.';
          tx.errorColumns.add('DATE');
          return;
        }
      } else if (yyyyMmDdRegex.hasMatch(strVal)) {
        // Parse yyyy-mm-dd
        try {
          final dt = DateTime.parse(strVal);
          tx.data['DATE'] = dt.toIso8601String();
        } catch (e) {
          tx.status = RowStatus.validationError;
          tx.errorMessage = 'Invalid Date values.';
          tx.errorColumns.add('DATE');
          return;
        }
      } else {
        tx.status = RowStatus.validationError;
        tx.errorMessage = 'Invalid format. Use dd-mm-yyyy or yyyy-mm-dd';
        tx.errorColumns.add('DATE');
        return;
      }
    }

    final partyName = tx.data['PARTY NAME']?.toString().trim() ?? '';
    if (partyName.isEmpty) {
      tx.status = RowStatus.validationError;
      tx.errorMessage = 'Party name is missing.';
      tx.errorColumns.add('PARTY NAME');
      return;
    }
    final partyExists = await dbHelper.findPartyByName(partyName);
    if (partyExists == null) {
      tx.status = RowStatus.partyNotFound;
      tx.errorMessage = 'Party not found. Tap to resolve.';
      tx.errorColumns.add('PARTY NAME');
    }

    const numericFields = [
      'AMOUNT',
      'RATE',
      'CBM/KG',
      'CBM/KG RATE',
      'T.RATE',
      'GST',
      'OTHER EXPENSES',
      'TOTAL DEBIT',
      'CREDIT',
    ];
    int errorCount = 0;
    for (var field in numericFields) {
      final value = tx.data[field]?.toString() ?? '';
      if (value.isNotEmpty && double.tryParse(value) == null) {
        tx.status = RowStatus.validationError;
        tx.errorColumns.add(field);
        errorCount++;
      }
    }

    // Check mutual exclusivity of Debit and Credit
    final double creditVal =
        double.tryParse(tx.data['CREDIT']?.toString() ?? '0') ?? 0;
    final double totalDebitVal =
        double.tryParse(tx.data['TOTAL DEBIT']?.toString() ?? '0') ?? 0;
    final bool hasOtherDebitFields =
        [
          'AMOUNT',
          'RATE',
          'CBM/KG',
          'CBM/KG RATE',
          'T.RATE',
          'GST',
          'OTHER EXPENSES',
        ].any((f) {
          final val = double.tryParse(tx.data[f]?.toString() ?? '0') ?? 0;
          return val != 0;
        });

    if (creditVal != 0 && (totalDebitVal != 0 || hasOtherDebitFields)) {
      tx.status = RowStatus.validationError;
      tx.errorMessage =
          'MIXED_TRANSACTION_ERROR'; // Internal key for specific UI
      tx.errorColumns.add('CREDIT');
      tx.errorColumns.add('TOTAL DEBIT');
      errorCount++;
    }

    if (errorCount > 0 && tx.errorMessage.isEmpty) {
      tx.errorMessage = '$errorCount invalid numeric fields';
    }
  }

  double _calculateDisplayTotalDebit(StagedTransaction tx) {
    final double credit =
        double.tryParse(tx.data['CREDIT']?.toString() ?? '0') ?? 0;
    if (credit != 0) return 0; // It's a credit transaction

    final double amt =
        double.tryParse(tx.data['AMOUNT']?.toString() ?? '0') ?? 0;
    final double rate =
        double.tryParse(tx.data['RATE']?.toString() ?? '0') ?? 0;
    final double cbmKg =
        double.tryParse(tx.data['CBM/KG']?.toString() ?? '0') ?? 0;
    final double cbmRate =
        double.tryParse(tx.data['CBM/KG RATE']?.toString() ?? '0') ?? 0;
    final double gst = double.tryParse(tx.data['GST']?.toString() ?? '0') ?? 0;
    final double other =
        double.tryParse(tx.data['OTHER EXPENSES']?.toString() ?? '0') ?? 0;

    return (amt * rate) + (cbmKg * cbmRate) + gst + other;
  }

  Map<String, dynamic> _calculateSumStats() {
    if (_selectedCells.isEmpty) {
      return {'sum': 0.0, 'count': 0, 'num': 0, 'equation': ''};
    }

    final List<double> values = [];
    double total = 0;

    // Sort keys to maintain some order (e.g., by row index)
    final sortedKeys = _selectedCells.toList()
      ..sort((a, b) {
        final rowA = int.tryParse(a.split('|')[0]) ?? 0;
        final rowB = int.tryParse(b.split('|')[0]) ?? 0;
        if (rowA != rowB) return rowA.compareTo(rowB);
        return a.compareTo(b); // then column
      });

    for (final key in sortedKeys) {
      final parts = key.split('|');
      if (parts.length < 2) continue;
      final int originalIdx = int.tryParse(parts[0]) ?? -1;
      final String header = parts[1];

      final tx = _stagedTransactions.firstWhere(
        (t) => t.originalIndex == originalIdx,
        orElse: () => StagedTransaction(
          originalIndex: -1,
          data: {},
          originalData: {},
          status: RowStatus.valid,
        ),
      );
      if (tx.originalIndex == -1) continue;

      final val = tx.data[header];
      if (val == null && header != 'TOTAL DEBIT') continue;

      // Check if it's numeric before adding to values/total
      double numericVal = 0;
      bool isNumeric = false;

      if (header == 'TOTAL DEBIT') {
        // Check if explicit value exists, otherwise calculate
        if (val == null ||
            val.toString().isEmpty ||
            val.toString() == '0' ||
            val.toString() == '0.00') {
          numericVal = _calculateDisplayTotalDebit(tx);
          isNumeric = true;
        } else {
          final d = double.tryParse(val.toString());
          if (d != null) {
            numericVal = d;
            isNumeric = true;
          }
        }
      } else {
        final d = double.tryParse(val.toString());
        if (d != null) {
          numericVal = d;
          isNumeric = true;
        }
      }

      if (isNumeric) {
        values.add(numericVal);
        total += numericVal;
      }
    }

    final totalCount = _selectedCells.length;
    final numericCount = values.length;
    final equation = values.map((v) => formatAmountDisplay(v)).join(' + ');

    return {
      'sum': total,
      'count': totalCount,
      'num': numericCount,
      'equation': equation,
    };
  }

  void _showFooterMetricMenu() async {
    final RenderBox? overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;

    // Calculate center bottom position or use a fixed offset from bottom
    final width = MediaQuery.of(context).size.width;
    final height = MediaQuery.of(context).size.height;

    final stats = _calculateSumStats();
    final double s = stats['sum'];
    final sumStr = formatAmountDisplay(s);

    final Map<String, String> displayValues = {
      'SUM': sumStr,
      'COUNT': stats['count'].toString(),
      'NUM': stats['num'].toString(),
    };

    final result = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        width / 2 - 80, // slightly wider
        height - 190,
        width / 2 + 80,
        0,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 8,
      color: Colors.white.withOpacity(0.95), // Slight transparency
      items: ['SUM', 'COUNT', 'NUM'].map((metric) {
        final isSelected = _activeFooterMetric == metric;
        final val = displayValues[metric] ?? '';

        return PopupMenuItem<String>(
          value: metric,
          height: 36, // Reduced height (was 48) to minimize space between items
          padding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 0,
          ), // Reduce internal padding
          child: Row(
            children: [
              Icon(
                isSelected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 18, // Slightly smaller icon
                color: isSelected ? Colors.blueAccent : Colors.grey,
              ),
              const SizedBox(width: 8), // Reduced gap
              Text(
                '$metric: $val',
                style: TextStyle(
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                  color: isSelected ? Colors.blueAccent : Colors.black87,
                  fontSize: 14, // Slightly smaller text
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );

    if (result != null) {
      setState(() {
        _activeFooterMetric = result;
      });
    }
  }

  String _getSumDisplayString() {
    final stats = _calculateSumStats();
    final double total = stats['sum'];
    final int count = stats['count'];
    final int num = stats['num'];
    final String equation = stats['equation'];

    final formattedTotal = formatAmountDisplay(total);

    if (_showSumDetails) {
      return '$formattedTotal = $equation';
    } else {
      return 'SUM: $formattedTotal   COUNT: $count   NUM: $num';
    }
  }

  Future<void> _handleImport() async {
    final hasErrors = _stagedTransactions.any(
      (tx) => tx.status != RowStatus.valid,
    );
    if (hasErrors) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Please resolve all issues (red and yellow rows) before importing.',
          ),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(
          'Confirm Import',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Are you sure you want to import ${_stagedTransactions.length} transactions?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: Colors.green.shade700),
            child: const Text(
              'IMPORT',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final List<Map<String, dynamic>> transactionsToInsert = [];

      // Infer Strict Mode from Mapped Columns
      bool strictCreditMode = false;
      bool strictDebitMode = false;

      final mappedKeys = _lastMapping.entries
          .where((e) => e.value != null && e.value!.isNotEmpty)
          .map((e) => e.key)
          .toSet();

      // Common fields ignored for mode detection
      final bool hasCreditMap = mappedKeys.contains('CREDIT');
      final bool hasDebitMap = mappedKeys.any(
        (k) =>
            k != 'CREDIT' && k != 'PARTY NAME' && k != 'DATE' && k != 'DETAILS',
      );

      if (hasCreditMap && !hasDebitMap) {
        strictCreditMode = true;
      } else if (!hasCreditMap && hasDebitMap) {
        strictDebitMode = true;
      }

      for (final stagedTx in _stagedTransactions) {
        final partyName = stagedTx.data['PARTY NAME'].toString().trim();
        final partyId = await dbHelper.findPartyByName(partyName);
        if (partyId == null) continue;
        final double creditVal =
            double.tryParse(stagedTx.data['CREDIT']?.toString() ?? '0') ?? 0.0;
        final double totalDebitVal =
            double.tryParse(stagedTx.data['TOTAL DEBIT']?.toString() ?? '0') ??
            0.0;

        bool isCredit = false;
        if (strictCreditMode) {
          isCredit = true;
        } else if (strictDebitMode) {
          isCredit = false;
        } else {
          isCredit = creditVal > 0;
        }

        double finalTotalDebit = totalDebitVal;
        if (!isCredit && finalTotalDebit == 0) {
          finalTotalDebit = _calculateDisplayTotalDebit(stagedTx);
        }

        final double finalAmount =
            double.tryParse(stagedTx.data['AMOUNT']?.toString() ?? '0') ?? 0.0;
        final double finalRate =
            double.tryParse(stagedTx.data['RATE']?.toString() ?? '0') ?? 0.0;
        double finalTRate =
            double.tryParse(stagedTx.data['T.RATE']?.toString() ?? '0') ?? 0.0;
        if (finalTRate == 0) finalTRate = finalRate;

        transactionsToInsert.add({
          'party_id': partyId,
          'date': stagedTx.data['DATE']?.toString(),
          'details': stagedTx.data['DETAILS'],
          'ctns': !isCredit ? stagedTx.data['CTNS']?.toString() : null,
          'amount': !isCredit ? finalAmount : null,
          'rate': !isCredit ? finalRate : null,
          'cbm_kg': !isCredit
              ? (double.tryParse(stagedTx.data['CBM/KG']?.toString() ?? '0') ??
                    0.0)
              : null,
          'highlight_color': stagedTx.cellColors.isNotEmpty
              ? stagedTx.cellColors.values.first
              : stagedTx.highlightColor,
          'is_pending':
              (stagedTx.highlightColor != null ||
                  stagedTx.cellColors.isNotEmpty)
              ? 1
              : 0,
          'highlighted_fields': stagedTx.cellColors.keys
              .map((k) {
                final upperK = k.toString().toUpperCase().trim();
                if (upperK == 'CBM/KG RATE' || upperK == 'CBM RATE') {
                  return 'CBM Rate';
                }
                if (upperK == 'OTHER EXPENSES' || upperK == 'OTHER EXP') {
                  return 'Other Expenses';
                }
                if (upperK == 'INVOICE NO.' || upperK == 'INVOICE NO') {
                  return 'Invoice No.';
                }
                if (upperK == 'T.RATE' || upperK == 'T RATE') return 'T.Rate';
                if (upperK == 'CBM/KG') return 'CBM/KG';
                if (upperK == 'AMOUNT') return 'Amount';
                if (upperK == 'RATE') return 'Rate';
                if (upperK == 'GST') return 'GST';
                if (upperK == 'CTNS') return 'CTNS';
                if (upperK == 'DETAILS') return 'Details';
                if (upperK == 'DATE') return 'Date';
                return k;
              })
              .toSet()
              .join(','),
          'cbm_rate': !isCredit
              ? (double.tryParse(
                      stagedTx.data['CBM/KG RATE']?.toString() ?? '0',
                    ) ??
                    0.0)
              : null,
          't_rate': !isCredit ? finalTRate : null,
          'invoice_no': !isCredit ? stagedTx.data['INVOICE NO.'] : null,
          'gst': !isCredit
              ? (double.tryParse(stagedTx.data['GST']?.toString() ?? '0') ??
                    0.0)
              : null,
          'other_expenses': !isCredit
              ? (double.tryParse(
                      stagedTx.data['OTHER EXPENSES']?.toString() ?? '0',
                    ) ??
                    0.0)
              : null,
          'total_debit': !isCredit ? finalTotalDebit : 0,
          'credit': isCredit ? creditVal : 0,
          'cell_colors': stagedTx.cellColors.isNotEmpty
              ? jsonEncode(stagedTx.cellColors)
              : null,
        });
      }

      if (transactionsToInsert.isNotEmpty) {
        await dbHelper.insertBatchTransactions(transactionsToInsert);
        await _clearDraft();
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Data imported successfully!'),
          backgroundColor: Colors.green,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        _isLoading = false;
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('An error occurred during import: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _handleRemap() async {
    if (_lastRawRows.isEmpty) return;

    // Ensure _lastMapping has ALL standard columns, even if null
    for (var col in _standardColumns) {
      if (!_lastMapping.containsKey(col)) {
        _lastMapping[col] = null;
      }
    }

    // Calculate used headers based on current mapping
    final usedHeaders = <String>{};
    _lastMapping.forEach((key, value) {
      if (value != null) usedHeaders.add(value);
    });

    final userMapping = await _showColumnMappingDialog(
      _lastMapping,
      _lastExcelHeaders,
      _lastRawRows.isNotEmpty ? _lastRawRows.first : {},
      usedHeaders,
    );

    if (userMapping == null) return; // Cancelled

    setState(() {
      _isLoading = true;
    });

    // Update global mapping with new choices
    _lastMapping.addAll(userMapping);

    // Re-process transactions
    // Note: We need to handle the case where user unmapped something (set to null)
    // The dialog returns only mapped values. So we should re-apply the logic.
    // Actually, _showColumnMappingDialog returns a Map of *changes* or *final state*?
    // It returns 'finalMapping' which contains only non-null values.
    // So any key NOT in userMapping should be considered UNMAPPED (null).

    // Let's reset _lastMapping to have nulls for keys not in userMapping
    for (var key in _standardColumns) {
      if (userMapping.containsKey(key)) {
        _lastMapping[key] = userMapping[key];
      } else {
        _lastMapping[key] = null;
      }
    }

    final List<StagedTransaction> transactions = [];
    // Convert RAW rows again
    for (int i = 0; i < _lastRawRows.length; i++) {
      final Map<String, dynamic> mappedRow = {};

      for (var standardCol in _standardColumns) {
        // Priority 1: Direct Match in Excel
        if (_lastExcelHeaders.contains(standardCol)) {
          mappedRow[standardCol] = _lastRawRows[i][standardCol];
        }
        // Priority 2: Mapped Column
        else if (_lastMapping.containsKey(standardCol)) {
          final mappedHeader = _lastMapping[standardCol];
          if (mappedHeader != null && mappedHeader.isNotEmpty) {
            mappedRow[standardCol] = _lastRawRows[i][mappedHeader];
          }
        }
      }

      final Map<String, int> cellColors = {};
      for (var standardCol in _standardColumns) {
        String? excelHeader;
        // 1. Check mapping first
        if (_lastMapping.containsKey(standardCol)) {
          excelHeader = _lastMapping[standardCol];
        }
        // 2. Fallback to direct match if no mapping or null mapping (but check headers exist)
        if ((excelHeader == null || excelHeader.isEmpty) &&
            _lastExcelHeaders.contains(standardCol)) {
          excelHeader = standardCol;
        }

        if (excelHeader != null && excelHeader.isNotEmpty) {
          final rawColorKey = '__color_$excelHeader';
          if (_lastRawRows[i].containsKey(rawColorKey)) {
            final val = _lastRawRows[i][rawColorKey];
            if (val is int) {
              // STORE WITH STANDARD KEY so downstream logic uses 'RATE', 'AMOUNT' etc.
              cellColors[standardCol] = val;
            }
          }
        }
      }

      transactions.add(
        StagedTransaction(
          data: mappedRow,
          originalData: Map<String, dynamic>.from(mappedRow),
          originalIndex: i,
          cellColors: cellColors,
        ),
      );
    }

    await _validateAllTransactions(transactions);
    if (!mounted) return;
    _showMixedErrorOverlay();

    setState(() {
      _stagedTransactions = transactions;
      _isLoading = false;
      _cachedColumnWidths = null; // Mapping changed, recalculate
      // The Grid uses _lastMapping to decide visibility.
      // We updated _lastMapping in place, so setState should be enough.
    });
    _triggerAutoSave();
  }

  void _deleteRow(int originalIndex) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('🗑️ Delete Row? 🗑️'),
        content: const Text(
          'Are you sure you want to remove this row from staging?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CANCEL'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _executeDeleteWithUndo(originalIndex);
            },
            child: const Text('DELETE', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _executeDeleteWithUndo(int originalIndex) {
    final indexInList = _stagedTransactions.indexWhere(
      (tx) => tx.originalIndex == originalIndex,
    );
    if (indexInList == -1) return;

    _undoTimer?.cancel();

    setState(() {
      _lastDeletedRow = _stagedTransactions[indexInList];
      _lastDeletedIndex = indexInList;
      _stagedTransactions.removeAt(indexInList);
      _cachedColumnWidths = null; // Content changed
      _undoCountdown = 3;
    });

    ScaffoldMessenger.of(context).clearSnackBars();

    _undoTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      if (_undoCountdown > 1) {
        setState(() => _undoCountdown--);
      } else {
        timer.cancel();
        setState(() {
          _lastDeletedRow = null;
          _lastDeletedIndex = null;
        });
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
      }
    });

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: StatefulBuilder(
          builder: (context, setSnackState) {
            return Row(
              children: [
                const Icon(Icons.delete_sweep, color: Colors.white70, size: 20),
                const SizedBox(width: 12),
                Text('Row removed (${_undoCountdown}s)'),
              ],
            );
          },
        ),
        action: SnackBarAction(
          label: 'UNDO',
          textColor: Colors.amber,
          onPressed: () {
            _undoTimer?.cancel();
            if (_lastDeletedRow != null && _lastDeletedIndex != null) {
              setState(() {
                _stagedTransactions.insert(
                  _lastDeletedIndex!,
                  _lastDeletedRow!,
                );
                _lastDeletedRow = null;
                _lastDeletedIndex = null;
                _cachedColumnWidths = null; // Content changed
              });
            }
          },
        ),
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        backgroundColor: const Color(0xFF323232),
      ),
    );
  }

  Future<void> _showPartyNotFoundDialog(StagedTransaction tx) async {
    final partyName = tx.data['PARTY NAME']?.toString().trim() ?? '';

    // Check if it exists in Bin
    final deletedParty = await dbHelper.findDeletedPartyByName(partyName);

    if (deletedParty != null) {
      if (!mounted) return;
      await showDialog(
        context: context,
        builder: (context) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            'RECENTLY DELETED',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
          content: Text(
            "A party with the name '$partyName' was recently deleted. Would you like to restore its history and use it?",
          ),
          actions: [
            TextButton(
              child: const Text('CANCEL', style: TextStyle(color: Colors.grey)),
              onPressed: () => Navigator.pop(context),
            ),
            TextButton(
              child: const Text(
                'RESTORE',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: Colors.green,
                ),
              ),
              onPressed: () async {
                await dbHelper.restoreFromBin(deletedParty['id']);
                await _refreshAllMatching(partyName);
                if (mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
      );
      return;
    }

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Resolve Party'),
        content: Text('Party "$partyName" not found.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            child: const Text('Create New Party'),
            onPressed: () async {
              await dbHelper.createParty(partyName);
              await _refreshAllMatching(partyName);
              if (!context.mounted) return;
              Navigator.pop(context);
            },
          ),
          TextButton(
            child: const Text('Edit'),
            onPressed: () {
              Navigator.pop(context);
              _showEditDialog(
                _stagedTransactions,
                _stagedTransactions.indexOf(tx),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _refreshAllMatching(String partyName) async {
    for (var otherTx in _stagedTransactions) {
      if (otherTx.data['PARTY NAME']?.toString().trim() == partyName) {
        await _validateSingleTransaction(otherTx);
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _showEditDialog(
    List<StagedTransaction> allTxs,
    int initialIndex, {
    String? initialHeader,
  }) async {
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return QuickEditDialogContent(
          allTxs: allTxs,
          initialIndex: initialIndex,
          headers: _headers,
          initialHeader: initialHeader,
          onValidate: _validateSingleTransaction,
          onRefreshParent: () {
            setState(() {
              _cachedColumnWidths = null;
            });
            _triggerAutoSave();
          },
        );
      },
    );
  }

  // --- UI WIDGETS ---
  @override
  Widget build(BuildContext context) {
    if (_isInitializing && widget.initialAction == ImportAction.resume) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircularProgressIndicator(color: Color(0xFF1E3A8A)),
              const SizedBox(height: 16),
              Text(
                'RESTORING DRAFT...',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  letterSpacing: 1.2,
                  color: Colors.blueGrey.shade700,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        if (_stagedTransactions.isEmpty && _lastRawRows.isEmpty) {
          Navigator.of(context).pop();
          return;
        }

        // 2. Show Exit Draft Dialog
        final bool shouldExit = await _showExitDraftDialog();
        if (shouldExit && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF0F2F5),
        resizeToAvoidBottomInset: true,
        floatingActionButton: _isReorderMode
            ? FloatingActionButton.extended(
                onPressed: () {
                  setState(() {
                    _isReorderMode = false;
                  });
                },
                icon: const Icon(Icons.check),
                label: const Text('DONE'),
                backgroundColor: Colors.green,
              )
            : null,
        floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
        body: SafeArea(
          left: false,
          right: false,
          child: GestureDetector(
            onScaleUpdate: (details) {
              // Prevent gesture if scrolling or dragging
              if (_isScrollingGesture || _isDragging) return;

              if (details.scale > 1.05) {
                // Reduced threshold for easier activation
                // Zoom In -> Full Screen
                _toggleFullScreen(true);
              } else if (details.scale < 0.95) {
                // Zoom Out -> Normal
                _toggleFullScreen(false);
              }
            },
            behavior: HitTestBehavior
                .translucent, // Allow events to pass through if needed, but here we want to catch the pinch.
            // Actually, for pinch over a scrollable, this might be tricky if the grid captures touches.
            // But Pointers are distinct. Scale events usually bubble up if not handled diff.
            child: Column(
              children: [
                if (!_isSumMode && !_isFullScreen) _buildQuickActionHeader(),
                if (_isLoading) const LinearProgressIndicator(),
                Expanded(child: _buildBody()),
                if (_stagedTransactions.isNotEmpty && !_isFullScreen)
                  _buildSummaryFooter(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // This method is now integrated into _buildQuickActionHeader

  Widget _buildSummaryFooter() {
    final filtered = _getFilteredTransactions();
    double totalDebit = 0;
    double totalCredit = 0;

    for (var tx in filtered) {
      final double rawDebit =
          double.tryParse(tx.data['TOTAL DEBIT']?.toString() ?? '0') ?? 0;
      totalDebit += (rawDebit != 0)
          ? rawDebit
          : _calculateDisplayTotalDebit(tx);
      totalCredit += double.tryParse(tx.data['CREDIT']?.toString() ?? '0') ?? 0;
    }

    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;

    // Calculate smart box value
    String smartBoxValue = '';
    if (_isSumMode) {
      final stats = _calculateSumStats();
      switch (_activeFooterMetric) {
        case 'COUNT':
          smartBoxValue = stats['count'].toString();
          break;
        case 'NUM':
          smartBoxValue = stats['num'].toString();
          break;
        case 'SUM':
        default:
          final double s = stats['sum'];
          smartBoxValue = formatAmountDisplay(s);
          break;
      }
    }

    return Container(
      constraints: BoxConstraints(
        minHeight: isPortrait && _isSumMode ? 44 : 30,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Colors.grey.shade200)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 4,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(
              Icons.functions,
              size: 20,
              color: _isSumMode ? Colors.orange.shade800 : Colors.grey,
            ),
            onPressed: () {
              setState(() {
                _isSumMode = !_isSumMode;
                if (_isSumMode) {
                  SystemChrome.setEnabledSystemUIMode(
                    SystemUiMode.immersiveSticky,
                  );
                } else {
                  SystemChrome.setEnabledSystemUIMode(
                    SystemUiMode.manual,
                    overlays: SystemUiOverlay.values,
                  );
                  _selectedCells.clear();
                }
              });
            },
            padding: const EdgeInsets.symmetric(horizontal: 8),
            constraints: const BoxConstraints(),
            tooltip: _isSumMode ? 'Exit Sum Mode' : 'Sum Mode',
          ),

          SizedBox(width: isPortrait ? 0 : 8),

          if (_isSumMode && isPortrait) ...[
            GestureDetector(
              onTap: _showFooterMetricMenu,
              child: Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Colors.blue.shade50, Colors.white],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.blue.shade200),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.blue.withOpacity(0.1),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$_activeFooterMetric: ',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.blueGrey.shade700,
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      smartBoxValue,
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        color: Colors.blue.shade800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_up_rounded,
                      size: 18,
                      color: Colors.blue.shade400,
                    ),
                  ],
                ),
              ),
            ),
          ] else if (_isSumMode) ...[
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Padding(
                  padding: const EdgeInsets.only(left: 8.0),
                  child: Text(
                    _getSumDisplayString(),
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: Colors.blueGrey,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ],

          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse:
                  true, // Key: Right-aligns content, grows to left, scrolls if overflow. Same for Landscape & Portrait now.
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Ensure spacing if smart box is present
                  SizedBox(width: _isSumMode ? 16 : 8),

                  if (!_isSumMode ||
                      (_isSumMode && !_showSumDetails) ||
                      isPortrait) ...[
                    _buildTotalText('DR: ', totalDebit, Colors.red.shade700),
                    const SizedBox(width: 12),
                    _buildTotalText('CR: ', totalCredit, Colors.green.shade700),
                    // Extra padding at the end for "left karo thoda" feel
                    const SizedBox(width: 16),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<bool> _showExitDraftDialog() async {
    final bool? result = await showDialog<bool?>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: const Text(
          'EXIT IMPORT',
          style: TextStyle(
            fontWeight: FontWeight.w900,
            letterSpacing: 1.0,
            fontSize: 16,
            color: Color(0xFF1E3A8A),
          ),
        ),
        content: const Text(
          'Would you like to save your progress to this draft before exiting?',
          style: TextStyle(fontWeight: FontWeight.w500, color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, null), // Cancel (Stay)
            child: Text(
              'CANCEL',
              style: TextStyle(
                color: Colors.grey.shade600,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(context, true), // Discard (Exit without saving)
            child: const Text(
              'DISCARD',
              style: TextStyle(color: Colors.red, fontWeight: FontWeight.w900),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, false), // Save & Exit
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              elevation: 0,
            ),
            child: const Text(
              'SAVE & EXIT',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
        ],
      ),
    );

    if (result == null) return false; // Canceled, stay on page
    if (result == true) return true; // Discarded, exit now

    // false = Save & Exit
    await _saveDraft();
    return true;
  }

  Widget _buildTotalText(String label, double amount, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w900,
            color: color.withValues(alpha: 0.7),
          ),
        ),
        Text(
          '₹${formatAmountDisplay(amount)}',
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w900,
            color: color,
          ),
        ),
      ],
    );
  }

  // This method is now integrated into _buildSummaryFooter

  List<StagedTransaction> _getFilteredTransactions() {
    List<StagedTransaction> transactions = _stagedTransactions;

    // 1. Error Column Filter
    if (_errorFilterColumn != null) {
      transactions = transactions
          .where((tx) => _isErrorCell(tx, _errorFilterColumn!))
          .toList();
    }

    // 2. Smart Search Query (Multi-token + Logical Operators)
    if (_searchQuery.isNotEmpty) {
      final queryParts = _searchQuery.toUpperCase().trim().split(
        RegExp(r'\s+'),
      );

      transactions = transactions.where((tx) {
        bool rowMatchesAllTokens = true;

        final name = tx.data['PARTY NAME']?.toString().toUpperCase() ?? '';
        final details = tx.data['DETAILS']?.toString().toUpperCase() ?? '';

        // Numeric fields for operator matching
        final rawDebit = tx.data['TOTAL DEBIT']?.toString() ?? '0';
        final rawCredit = tx.data['CREDIT']?.toString() ?? '0';
        final debit = double.tryParse(rawDebit.replaceAll(',', '')) ?? 0;
        final credit = double.tryParse(rawCredit.replaceAll(',', '')) ?? 0;

        for (var part in queryParts) {
          if (part.isEmpty) continue;

          bool tokenMatch = false;

          // Check for Operators (>, <, >=, <=)
          // Only simple > and < for now to keep it robust
          if (part.startsWith('>') && part.length > 1) {
            final val = double.tryParse(part.substring(1));
            if (val != null) {
              if (debit > val || credit > val) tokenMatch = true;
            }
          } else if (part.startsWith('<') && part.length > 1) {
            final val = double.tryParse(part.substring(1));
            if (val != null) {
              if ((debit > 0 && debit < val) || (credit > 0 && credit < val)) {
                tokenMatch = true;
              }
            }
          } else {
            // Standard Text Match (ANY field)
            final date = tx.data['DATE']?.toString().toUpperCase() ?? '';
            if (name.contains(part) ||
                details.contains(part) ||
                date.contains(part) ||
                rawDebit.contains(part) ||
                rawCredit.contains(part)) {
              tokenMatch = true;
            }
          }

          if (!tokenMatch) {
            rowMatchesAllTokens = false;
            break;
          }
        }

        return rowMatchesAllTokens;
      }).toList();
    }

    return transactions;
  }

  Widget _buildQuickActionHeader() {
    final bool hasErrors = _stagedTransactions.any(
      (tx) =>
          tx.status == RowStatus.partyNotFound ||
          (tx.status == RowStatus.validationError && tx.highlightColor == null),
    );
    final double screenWidth = MediaQuery.of(context).size.width;
    final bool isNarrow = screenWidth < 450;

    // Check for colors
    final bool hasColors = _stagedTransactions.any(
      (tx) => tx.highlightColor != null || tx.cellColors.isNotEmpty,
    );

    return Container(
      color: Colors.white,
      height: 50,
      padding: EdgeInsets.symmetric(horizontal: isNarrow ? 4 : 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(Icons.arrow_back, size: 20),
            onPressed: () => Navigator.pop(context),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
          ),
          SizedBox(width: isNarrow ? 4 : 8),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  if (!_isSearchExpanded) ...[
                    // Excel Toggle
                    SizedBox(
                      height: 32,
                      child: isNarrow
                          ? IconButton(
                              icon: const Icon(
                                Icons.file_upload,
                                size: 20,
                                color: Color(0xFF1E3A8A),
                              ),
                              onPressed: _isLoading ? null : _pickAndParseExcel,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                            )
                          : ElevatedButton.icon(
                              // Fixed type
                              onPressed: _isLoading ? null : _pickAndParseExcel,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1E3A8A),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                elevation: 0,
                              ),
                              icon: const Icon(Icons.file_upload, size: 16),
                              label: const Text(
                                'EXCEL',
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                    ),
                    SizedBox(width: isNarrow ? 4 : 8),
                    // Status Chips
                    if (_stagedTransactions.isNotEmpty) ...[
                      _buildStatusChip(
                        'T:${_stagedTransactions.length}',
                        Colors.blue,
                        isNarrow,
                      ),
                      SizedBox(width: isNarrow ? 2 : 4),
                      _buildStatusChip(
                        'E:${_stagedTransactions.where((t) => t.status != RowStatus.valid).length}',
                        Colors.red,
                        isNarrow,
                      ),
                      SizedBox(width: isNarrow ? 4 : 8),
                    ],
                    // Color Analysis Button
                    if (hasColors)
                      IconButton(
                        icon: const Icon(
                          Icons.pie_chart,
                          size: 20,
                          color: Colors.purple,
                        ),
                        onPressed: _showColorAnalysisDialog,
                        tooltip: 'Color Analysis',
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        constraints: const BoxConstraints(),
                      ),
                  ] else ...[
                    // Search Bar
                    SizedBox(
                      width: isNarrow ? 180 : 250,
                      height: 32,
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: 'Search...',
                          prefixIcon: const Icon(Icons.search, size: 16),
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: () {
                              setState(() {
                                _isSearchExpanded = false;
                                _searchController.clear();
                              });
                            },
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                          filled: true,
                          fillColor: Colors.grey.shade100,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        style: const TextStyle(fontSize: 13),
                        textCapitalization: TextCapitalization.characters,
                      ),
                    ),
                    SizedBox(width: isNarrow ? 8 : 12),
                  ],

                  if (!_isSearchExpanded && _stagedTransactions.isNotEmpty) ...[
                    IconButton(
                      icon: const Icon(
                        Icons.search,
                        color: Color(0xFF1E3A8A),
                        size: 20,
                      ),
                      onPressed: () => setState(() => _isSearchExpanded = true),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      constraints: const BoxConstraints(),
                    ),
                    SizedBox(width: isNarrow ? 4 : 8),
                  ],

                  // Action Icons
                  if ((_stagedTransactions.isNotEmpty ||
                      _lastRawRows.isNotEmpty)) ...[
                    // Draft Indicator
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isDraftSaving
                                ? Icons.sync
                                : Icons.cloud_done_outlined,
                            size: 14,
                            color: _isDraftSaving
                                ? Colors.orange
                                : Colors.green.shade600,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _isDraftSaving ? 'Saving...' : 'Draft',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _isDraftSaving
                                  ? Colors.orange
                                  : Colors.green.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Manual Save Button
                    IconButton(
                      icon: const Icon(
                        Icons.save_outlined,
                        size: 20,
                        color: Color(0xFF1E3A8A),
                      ),
                      onPressed: _isDraftSaving ? null : _saveDraft,
                      tooltip: 'Save Draft Now',
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints: const BoxConstraints(),
                    ),
                    SizedBox(width: isNarrow ? 2 : 4),
                    // Debug Toggle
                    IconButton(
                      icon: const Icon(
                        Icons.bug_report,
                        size: 20,
                        color: Colors.red,
                      ),
                      onPressed: _showDebugDialog,
                      tooltip: 'Show Debug Info',
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints: const BoxConstraints(),
                    ),
                    // Fit to Width Toggle
                    IconButton(
                      icon: Icon(
                        _fitToWidth ? Icons.fullscreen_exit : Icons.fullscreen,
                        size: 20,
                        color: _fitToWidth
                            ? const Color(0xFF1E3A8A)
                            : Colors.grey,
                      ),
                      onPressed: () =>
                          setState(() => _fitToWidth = !_fitToWidth),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints: const BoxConstraints(),
                      tooltip: _fitToWidth
                          ? 'Exit Fit to Screen'
                          : 'Fit all columns to screen',
                    ),
                    // Visibility Toggle
                    IconButton(
                      icon: Icon(
                        _showAllColumns
                            ? Icons.visibility
                            : Icons.visibility_off,
                        size: 20,
                        color: _showAllColumns
                            ? const Color(0xFF1E3A8A)
                            : Colors.grey,
                      ),
                      onPressed: () => setState(() {
                        _showAllColumns = !_showAllColumns;
                        _cachedColumnWidths = null;
                      }),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints: const BoxConstraints(),
                      tooltip: _showAllColumns
                          ? 'Showing All Columns'
                          : 'Showing Mapped Only',
                    ),
                    // Full Screen Toggle
                    IconButton(
                      icon: Icon(
                        _isFullScreen
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                        size: 22,
                        color: const Color(0xFF1E3A8A),
                      ),
                      onPressed: () => _toggleFullScreen(!_isFullScreen),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      constraints: const BoxConstraints(),
                      tooltip: _isFullScreen
                          ? 'Exit Full Screen'
                          : 'Full Screen',
                    ),
                    // REMAP Button
                    if (isNarrow)
                      IconButton(
                        icon: const Icon(
                          Icons.tune,
                          size: 20,
                          color: Color(0xFF1E3A8A),
                        ),
                        onPressed: _handleRemap,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        constraints: const BoxConstraints(),
                        tooltip: 'Remap Columns',
                      )
                    else
                      TextButton.icon(
                        icon: const Icon(Icons.tune, size: 16),
                        label: const Text(
                          'REMAP',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: _handleRemap,
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFF1E3A8A),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                      ),
                    SizedBox(width: isNarrow ? 4 : 8),
                    // IMPORT Button
                    if (_stagedTransactions.isNotEmpty)
                      isNarrow
                          ? IconButton(
                              icon: Icon(
                                Icons.check_circle_outline,
                                size: 22,
                                color: (hasErrors || _isSumMode)
                                    ? Colors.grey
                                    : Colors.green.shade700,
                              ),
                              onPressed: (hasErrors || _isSumMode)
                                  ? null
                                  : _handleImport,
                              padding: const EdgeInsets.only(right: 4),
                              constraints: const BoxConstraints(),
                            )
                          : TextButton.icon(
                              icon: const Icon(
                                Icons.check_circle_outline,
                                size: 18,
                              ),
                              label: const Text(
                                'IMPORT',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                              onPressed: (hasErrors || _isSumMode)
                                  ? null
                                  : _handleImport,
                              style: TextButton.styleFrom(
                                foregroundColor: (hasErrors || _isSumMode)
                                    ? Colors.grey
                                    : Colors.green.shade700,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                            ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showColorAnalysisDialog() {
    // 1. Group by Color
    final Map<int, int> colorCounts = {};
    for (var tx in _stagedTransactions) {
      final Set<int> rowColors = {};

      // 1. Check Row Highlight
      if (tx.highlightColor != null) {
        rowColors.add(tx.highlightColor!);
      }

      // 2. Check Cell Colors
      if (tx.cellColors.isNotEmpty) {
        rowColors.addAll(tx.cellColors.values);
      }

      // Increment counts (One row counts once per unique color it contains)
      for (final colorVal in rowColors) {
        colorCounts[colorVal] = (colorCounts[colorVal] ?? 0) + 1;
      }
    }

    // Sort by Count DESC
    final sortedKeys = colorCounts.keys.toList()
      ..sort((a, b) => colorCounts[b]!.compareTo(colorCounts[a]!));

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text(
          '🎨 Color Analysis',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: sortedKeys.isEmpty
              ? const Text('No colored rows detected.')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: sortedKeys.length,
                  itemBuilder: (context, index) {
                    final colorVal = sortedKeys[index];
                    final count = colorCounts[colorVal]!;
                    final Color color = Color(colorVal);

                    // Inference Logic
                    String label = 'Unknown Category';
                    // Note: Excel colors can be tricky, slight variations.
                    // We use checking ranges or specific common colors.
                    // Pure Red/Green/Yellow
                    if (color.value == 0xFFFF0000 ||
                        color.value == 0xFFE53935) {
                      label = 'Payment Due (Likely)';
                    }
                    if (color.value == 0xFF00FF00 ||
                        color.value == 0xFF43A047) {
                      label = 'Payment Done (Likely)';
                    }
                    if (color.value == 0xFFFFFF00 ||
                        color.value == 0xFFFDD835) {
                      label = 'Pending / Review';
                    }

                    // Common Excel Theme Colors (Light Blue, Light Green, etc)
                    // Just showing Hex for specific ident is often enough for user

                    return ListTile(
                      leading: CircleAvatar(backgroundColor: color),
                      title: Text(
                        '$count Rows',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '$label [0x${color.value.toRadixString(16).toUpperCase()}]',
                      ),
                      onTap: () {
                        // Future: Filter by color
                      },
                    );
                  },
                ),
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

  Widget _buildBody() {
    if (_stagedTransactions.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: GestureDetector(
            onTap: _isLoading ? null : _pickAndParseExcel,
            child: Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxWidth: 350),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF1E3A8A).withValues(alpha: 0.08),
                    blurRadius: 30,
                    offset: const Offset(0, 10),
                  ),
                ],
                border: Border.all(
                  color: const Color(0xFF1E3A8A).withValues(alpha: 0.1),
                  width: 1.5,
                ),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  vertical: 40,
                  horizontal: 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A8A).withValues(alpha: 0.05),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.file_upload_rounded,
                        size: 48,
                        color: Color(0xFF1E3A8A),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const Text(
                      'IMPORT EXCEL FILE',
                      style: TextStyle(
                        color: Color(0xFF0F172A),
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Select a spreadsheet to start editing and validating transactions',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.blueGrey.shade500,
                        fontSize: 13,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 32),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E3A8A),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(
                              0xFF1E3A8A,
                            ).withValues(alpha: 0.3),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            color: Colors.white,
                            size: 18,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'CHOOSE FILE',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 13,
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
      );
    }

    final filtered = _getFilteredTransactions();
    if (filtered.isEmpty) {
      return const Center(
        child: Icon(Icons.more_horiz, size: 16, color: Colors.blueGrey),
      );
    }
    return _buildSpreadsheetGrid(filtered);
  }

  double _getColumnWidth(String header) {
    switch (header.toUpperCase()) {
      case 'ACT':
        return 60; // Increased from 40 to fix overflow
      case 'PARTY NAME':
        return 80; // Aggressive minimum
      case 'DATE':
        return 85; // Tight fit for dd-mm-yyyy
      case 'DETAILS':
        return 100; // Minimal base
      case 'CTNS':
        return 40;
      case 'AMOUNT':
        return 70;
      case 'RATE':
        return 60;
      case 'CBM/KG':
        return 90;
      case 'CBM/KG RATE':
        return 80;
      case 'T.RATE':
        return 60;
      case 'INVOICE NO.':
        return 80;
      case 'GST':
        return 50;
      case 'OTHER EXPENSES':
        return 80;
      case 'TOTAL DEBIT':
        return 80;
      case 'CREDIT':
        return 70;
      default:
        return 80;
    }
  }

  Widget _buildHeaderCell(
    String text,
    double width, {
    Alignment alignment = Alignment.center,
  }) {
    // Check if column has errors
    final bool hasErrorInColumn = _stagedTransactions.any(
      (tx) => _isErrorCell(tx, text),
    );
    final bool isFiltered = _errorFilterColumn == text;

    return InkWell(
      onTap: hasErrorInColumn
          ? () {
              setState(() {
                if (_errorFilterColumn == text) {
                  _errorFilterColumn = null;
                } else {
                  _errorFilterColumn = text;
                }
              });
            }
          : null,
      child: Container(
        width: width,
        height: 45, // Reduced from 55
        // alignment: alignment, // REMOVE THIS to let Stack fill the container
        decoration: BoxDecoration(
          color: isFiltered
              ? const Color(0xFFFEF2F2)
              : const Color(0xFFF1F5F9), // Highlight if filtered
          border: Border(
            bottom: BorderSide(color: Colors.grey.shade400, width: 2),
            right: BorderSide(color: Colors.grey.shade300, width: 1),
            top: BorderSide(color: Colors.grey.shade300, width: 1),
          ),
        ),
        child: Stack(
          children: [
            // Text with Padding & Alignment
            Align(
              alignment: alignment,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  text,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: hasErrorInColumn
                        ? Colors.red.shade900
                        : const Color(0xFF1E293B),
                    fontSize: 12,
                  ),
                  maxLines: 2,
                  softWrap: true,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
            ),

            if (hasErrorInColumn)
              Positioned(
                top: 0,
                left: 0,
                child: Icon(
                  Icons.error_rounded,
                  size: 14,
                  color: Colors.red.withValues(alpha: 0.5),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDataCell(
    String text,
    double width, {
    bool isError = false,
    bool isPartyError = false,
    bool isMixedError = false,
    void Function(TapUpDetails details)? onTap,
    Alignment alignment = Alignment.center,
    Color? bgColor,
    bool isSelected = false,
    Widget? child,
  }) {
    return InkWell(
      onTapUp: onTap,
      child: Container(
        width: width,
        height: 45, // Reduced from 60
        padding: const EdgeInsets.symmetric(
          horizontal: 4,
          vertical: 2,
        ), // Tight padding
        decoration: BoxDecoration(
          color: isSelected
              ? Colors.orange.withValues(alpha: 0.3)
              : (isError
                    ? const Color(0xFFFEE2E2)
                    : (isPartyError
                          ? const Color(0xFFFFEDD5)
                          : (bgColor ?? Colors.white))),
          border: isSelected
              ? Border.all(color: Colors.orange.shade700, width: 2)
              : Border(
                  bottom: BorderSide(color: Colors.grey.shade300, width: 0.5),
                  right: BorderSide(color: Colors.grey.shade200, width: 1),
                ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: alignment == Alignment.centerRight
              ? MainAxisAlignment.end
              : (alignment == Alignment.center
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start),
          children: [
            if (isError && isMixedError)
              const Padding(
                padding: EdgeInsets.only(right: 6.0),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: Colors.red,
                  size: 16,
                ),
              ),
            Flexible(
              child:
                  child ??
                  Text(
                    text,
                    style: TextStyle(
                      color: isError
                          ? Colors.red.shade900
                          : (isPartyError
                                ? Colors.brown
                                : (bgColor != null &&
                                          bgColor.computeLuminance() < 0.5
                                      ? Colors.white
                                      : Colors.black87)),
                      fontWeight: isError || isPartyError
                          ? FontWeight.w900
                          : FontWeight.w600,
                      fontSize: 12.5, // Slightly smaller for more fit
                    ),
                    textAlign: alignment == Alignment.centerRight
                        ? TextAlign.right
                        : (alignment == Alignment.center
                              ? TextAlign.center
                              : TextAlign.left),
                    softWrap: !text.contains(
                      '-202',
                    ), // Simple check to avoid wrapping dates like 12-01-2026
                  ),
            ),
          ],
        ),
      ),
    );
  }

  void _addNewRow(int targetIndex, {bool isAbove = false}) {
    final newTx = StagedTransaction(
      data: {
        'PARTY NAME': '',
        'DATE': DateFormat(
          'dd-MM-yyyy',
        ).format(DateTime.now()), // Default to today
        'DETAILS': '',
        'CTNS': '',
        'AMOUNT': '',
        'RATE': '',
        'CBM/KG': '',
        'CBM/KG RATE': '',
        'T.RATE': '',
        'INVOICE NO.': '',
        'GST': '',
        'OTHER EXPENSES': '',
        'TOTAL DEBIT': '',
        'CREDIT': '',
      },
      originalData: {},
      originalIndex: -1, // Temporary, will need re-indexing
      status: RowStatus.validationError, // Starts invalid because empty
      errorMessage: 'New row',
    );

    setState(() {
      int insertAt = isAbove ? targetIndex : targetIndex + 1;
      // Clamp logic
      if (insertAt < 0) insertAt = 0;
      if (insertAt > _stagedTransactions.length) {
        insertAt = _stagedTransactions.length;
      }

      _stagedTransactions.insert(insertAt, newTx);
      _reindexTransactions();
      _cachedColumnWidths = null;
    });

    // Auto-validate the new row (it will likely fail, which is good visually)
    _validateSingleTransaction(newTx);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('New row added. Please fill in details.'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  // --- REORDER MODE STATE ---
  bool _isReorderMode = false;

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      if (oldIndex < newIndex) {
        newIndex -= 1;
      }
      final StagedTransaction item = _stagedTransactions.removeAt(oldIndex);
      _stagedTransactions.insert(newIndex, item);
      _reindexTransactions();
    });
    _triggerAutoSave();
  }

  void _reindexTransactions() {
    for (int i = 0; i < _stagedTransactions.length; i++) {
      _stagedTransactions[i].originalIndex = i;
    }
  }

  void _showRowActions(BuildContext context, StagedTransaction tx, int index) {
    final bool isFirst = index == 0;

    showDialog(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.all(24),
        child: Container(
          width: 280, // Slightly wider to fit side-by-side buttons
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
          constraints: const BoxConstraints(maxHeight: 400),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Center(
                  child: Column(
                    children: [
                      Text(
                        'Actions',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.blueGrey.shade800,
                        ),
                      ),
                      Text(
                        'Row #${index + 1}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // --- ROW 1: INSERT/ADD ---
                Row(
                  children: [
                    if (isFirst) ...[
                      Expanded(
                        child: _buildCompactAction(
                          icon: Icons.vertical_align_top,
                          color: Colors.green.shade600,
                          label: 'Insert Above',
                          onTap: () {
                            Navigator.pop(context);
                            _addNewRow(index, isAbove: true);
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: _buildCompactAction(
                        icon: Icons.add,
                        color: Colors.blue.shade600,
                        label: 'Add Below',
                        onTap: () {
                          Navigator.pop(context);
                          _addNewRow(index, isAbove: false);
                        },
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // --- ROW 2: PENDING / DELETE ---
                Row(
                  children: [
                    Expanded(
                      child: _buildCompactAction(
                        icon: tx.highlightColor != null
                            ? Icons.unpublished
                            : Icons.turned_in_not,
                        color: tx.highlightColor != null
                            ? Colors.grey
                            : Colors.amber.shade700,
                        label: tx.highlightColor != null
                            ? 'Unmark'
                            : 'Mark Pending',
                        onTap: () {
                          Navigator.pop(context);
                          setState(() {
                            if (tx.highlightColor != null) {
                              tx.highlightColor = null;
                            } else {
                              tx.highlightColor = 0xFFFFF176;
                            }
                          });
                        },
                      ),
                    ),
                    const SizedBox(width: 8),

                    Expanded(
                      child: _buildCompactAction(
                        icon: Icons.delete_outline_rounded,
                        color: Colors.red.shade600,
                        label: 'Delete Row',
                        onTap: () {
                          Navigator.pop(context);
                          _deleteRow(tx.originalIndex);
                        },
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // --- ROW 3: REORDER ---
                Row(
                  children: [
                    Expanded(
                      child: _buildCompactAction(
                        icon: Icons.drag_handle,
                        color: Colors.orange.shade800,
                        label: 'Reorder Row',
                        onTap: () {
                          Navigator.pop(context);
                          setState(() {
                            _isReorderMode = true;
                          });
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Reorder Mode Enabled'),
                              duration: Duration(seconds: 1),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactAction({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: color.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withOpacity(0.2)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.blueGrey.shade800,
              ),
              maxLines: 1, // Keep it single line
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActCell(StagedTransaction tx, double width, {Color? bgColor}) {
    return Container(
      width: width,
      height: 45, // Match data cell height for sync (reduced from 60)
      decoration: BoxDecoration(
        color: tx.highlightColor != null
            ? Color(tx.highlightColor!)
            : (tx.status == RowStatus.validationError
                  ? const Color(0xFFFEF2F2)
                  : (tx.status == RowStatus.partyNotFound
                        ? const Color(0xFFFFF7ED)
                        : (bgColor ?? Colors.white))),
        border: Border(
          bottom: BorderSide(color: Colors.grey.shade300, width: 0.5),
          right: BorderSide(
            color: Colors.grey.shade400,
            width: 2,
          ), // Stronger divider
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            icon: Icon(
              Icons.more_horiz,
              color: Colors.blueGrey.shade400,
              size: 20,
            ), // Three dots
            onPressed: () =>
                _showRowActions(context, tx, _stagedTransactions.indexOf(tx)),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            tooltip: 'Actions',
          ),
          if (tx.errorMessage == 'MIXED_TRANSACTION_ERROR')
            const Padding(
              padding: EdgeInsets.only(left: 2),
              child: Icon(Icons.warning_rounded, color: Colors.red, size: 14),
            ),
        ],
      ),
    );
  }

  Widget _buildSpreadsheetGrid(List<StagedTransaction> transactions) {
    final visibleHeaders = _headers.where((header) {
      if (_showAllColumns) return true;
      return _lastMapping[header] != null;
    }).toList();

    // --- HYPER-EFFICIENT DYNAMIC WIDTH CALCULATION (CACHED) ---
    Map<String, double> calculatedWidths;

    if (_cachedColumnWidths != null) {
      calculatedWidths = _cachedColumnWidths!;
    } else {
      calculatedWidths = {};
      // Base widths
      for (final h in visibleHeaders) {
        final double headerBase =
            (h.length * 8.0) / (h.contains(' ') ? 1.5 : 1.0) + 16;
        final double minFromConfig = _getColumnWidth(h);
        calculatedWidths[h] = headerBase > minFromConfig
            ? headerBase
            : minFromConfig;
      }
      calculatedWidths['ACT'] = _getColumnWidth('ACT');

      // Scan data
      for (final tx in transactions) {
        for (final h in visibleHeaders) {
          String val = tx.data[h]?.toString() ?? '';

          if ([
            'AMOUNT',
            'RATE',
            'CBM/KG',
            'CBM/KG RATE',
            'T.RATE',
            'GST',
            'OTHER EXPENSES',
            'CREDIT',
            'TOTAL DEBIT',
          ].contains(h.toUpperCase())) {
            if (h == 'TOTAL DEBIT' &&
                (val.isEmpty || val == '0' || val == '0.00')) {
              final calc = _calculateDisplayTotalDebit(tx);
              if (calc != 0) val = formatNumber(calc, h);
            } else {
              val = formatNumber(tx.data[h], h);
            }
          }

          double currentContentWidth = (val.length * 8.5) + 20;
          if (h == 'DATE') currentContentWidth = 90;
          if (currentContentWidth > calculatedWidths[h]!) {
            final double maxW = (h == 'DETAILS' || h == 'PARTY NAME')
                ? 300
                : 180;
            calculatedWidths[h] = currentContentWidth > maxW
                ? maxW
                : currentContentWidth;
          }
        }
      }
      _cachedColumnWidths = calculatedWidths;
    }

    const double actWidth = 60;
    // We now include Act in the main scrolling width
    final double dataWidth = visibleHeaders.fold<double>(
      0.0,
      (sum, h) => sum + calculatedWidths[h]!,
    );
    final double totalWidth = actWidth + dataWidth;

    // --- REORDER MODE UI ---
    if (_isReorderMode) {
      return Container(
        margin: AdaptiveLayout.isLandscape(context)
            ? const EdgeInsets.fromLTRB(4, 4, 4, 0)
            : const EdgeInsets.fromLTRB(12, 4, 12, 0),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: Colors.blue.shade200,
            width: 2,
          ), // Active Mode Border
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: totalWidth,
            child: ReorderableListView.builder(
              header: Container(
                height: 45,
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  border: Border(
                    bottom: BorderSide(color: Colors.blue.shade100),
                  ),
                ),
                child: Row(
                  children: [
                    _buildHeaderCell(
                      'ACT',
                      actWidth,
                      alignment: Alignment.center,
                    ),
                    ...visibleHeaders.map(
                      (h) => _buildHeaderCell(
                        h,
                        calculatedWidths[h]!,
                        alignment: Alignment.center,
                      ),
                    ),
                  ],
                ),
              ),
              itemCount: transactions.length,
              onReorder: _onReorder,
              itemBuilder: (context, index) {
                final tx = transactions[index];
                // Use ObjectKey to identify items regardless of index changes
                return Material(
                  key: ObjectKey(tx),
                  color: Colors.transparent,
                  child: Container(
                    decoration: BoxDecoration(
                      color: tx.highlightColor != null
                          ? Color(tx.highlightColor!)
                          : Colors.white,
                      border: Border(
                        bottom: BorderSide(color: Colors.grey.shade100),
                      ),
                    ),
                    child: Row(
                      children: [
                        // Act Cell (Static here, no button needed or maybe just drag handle)
                        const SizedBox(
                          width: actWidth,
                          height: 45,
                          child: Center(
                            child: Icon(Icons.drag_handle, color: Colors.grey),
                          ),
                        ),
                        ...visibleHeaders.map((header) {
                          final value = tx.data[header];
                          String displayValue = (value?.toString() ?? '-')
                              .toUpperCase();

                          if (header == 'DATE' && value != null) {
                            if (value is DateTime) {
                              displayValue = DateFormat(
                                'dd-MM-yyyy',
                              ).format(value);
                            } else {
                              try {
                                displayValue = DateFormat(
                                  'dd-MM-yyyy',
                                ).format(DateTime.parse(value.toString()));
                              } catch (_) {}
                            }
                          } else if ([
                            'AMOUNT',
                            'RATE',
                            'CBM/KG',
                            'CBM/KG RATE',
                            'T.RATE',
                            'GST',
                            'OTHER EXPENSES',
                            'CREDIT',
                            'TOTAL DEBIT',
                          ].contains(header.toUpperCase())) {
                            if (header == 'TOTAL DEBIT' &&
                                (value == null ||
                                    value.toString().isEmpty ||
                                    value.toString() == '0' ||
                                    value.toString() == '0.00')) {
                              final calc = _calculateDisplayTotalDebit(tx);
                              if (calc != 0) {
                                displayValue = formatNumber(calc, header);
                              } else {
                                displayValue = '-';
                              }
                            } else {
                              displayValue = formatNumber(value, header);
                            }
                          }

                          Widget? customChild;
                          if (header == 'CBM/KG' && displayValue != '-') {
                            final double rate =
                                double.tryParse(
                                  tx.data['CBM/KG RATE']?.toString() ?? '0',
                                ) ??
                                0;
                            customChild = Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Text(
                                  displayValue,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.black87,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (rate >= 50)
                                  Text(
                                    'cbm',
                                    style: TextStyle(
                                      fontSize: 9,
                                      color: Colors.grey.shade600,
                                      fontWeight: FontWeight.normal,
                                      height: 1.0,
                                    ),
                                  )
                                else
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        'kg',
                                        style: TextStyle(
                                          fontSize: 9,
                                          height: 1.0,
                                          color: Colors.grey.shade600,
                                          fontWeight: FontWeight.normal,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        'pcs',
                                        style: TextStyle(
                                          fontSize: 9,
                                          height: 1.0,
                                          color: Colors.grey.shade600,
                                          fontWeight: FontWeight.normal,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        'mtr',
                                        style: TextStyle(
                                          fontSize: 9,
                                          height: 1.0,
                                          color: Colors.grey.shade600,
                                          fontWeight: FontWeight.normal,
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            );
                          }

                          // Determine Cell Background Color for Reorder Mode with Row Fallback
                          Color? cellBg;
                          if (tx.cellColors.containsKey(header)) {
                            final cVal = tx.cellColors[header];
                            if (cVal != null) cellBg = Color(cVal);
                          } else if (tx.highlightColor != null) {
                            cellBg = Color(tx.highlightColor!);
                          }

                          return Container(
                            width: calculatedWidths[header],
                            height: 45,
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            decoration: BoxDecoration(
                              color: cellBg,
                              border: Border(
                                bottom: BorderSide(color: Colors.grey.shade100),
                              ),
                            ),
                            child:
                                customChild ??
                                Text(
                                  displayValue,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.black87,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          );
                        }),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    }

    return Container(
      margin: AdaptiveLayout.isLandscape(context)
          ? const EdgeInsets.fromLTRB(4, 4, 4, 0)
          : const EdgeInsets.fromLTRB(12, 4, 12, 0),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 15,
            offset: const Offset(0, 6),
          ),
        ],
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: ClipRRect(
        key: _gridKey,
        borderRadius: BorderRadius.circular(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            // MERGED TABLE CONTENT
            final Widget tableContent = Listener(
              onPointerDown: (event) {
                _activePointers++;
                if (_isSumMode && _activePointers == 1) {
                  _isScrollingGesture = false;
                  _selectionDelayTimer?.cancel();
                  _dragStartGlobalOffset = event.position;

                  _selectionDelayTimer = Timer(
                    const Duration(milliseconds: 150),
                    () {
                      if (!mounted ||
                          _activePointers >= 2 ||
                          _isScrollingGesture) {
                        return;
                      }
                      _selectionDelayTimer = null;

                      setState(() {
                        _gestureSelectedCells = Set.from(_selectedCells);
                        _isDragging = true;
                        _dragLastGlobalOffset = event.position;
                        _initializeGestureStart(event.position);
                        _gestureIsRemoveMode = null;
                      });
                      _updateSelectionFromOffsetInternal(event.position);
                      _startAutoScrollTimer();
                    },
                  );
                }
              },
              onPointerMove: (event) {
                if (_isSumMode) {
                  if (_activePointers >= 2) {
                    _selectionDelayTimer?.cancel();
                    _selectionDelayTimer = null;
                    if (!_isScrollingGesture) {
                      setState(() {
                        _isScrollingGesture = true;
                        if (_isDragging) {
                          _isDragging = false;
                          if (_gestureSelectedCells.isNotEmpty) {
                            _selectedCells = Set.from(_gestureSelectedCells);
                          }
                        }
                      });
                      _stopAutoScrollTimer();
                    }

                    // Manual 2-finger scroll
                    final double newH =
                        _horizontalController.offset - event.delta.dx;
                    final double newV =
                        _verticalControllerRight.offset - event.delta.dy;
                    if (_horizontalController.hasClients) {
                      _horizontalController.jumpTo(
                        newH.clamp(
                          0.0,
                          _horizontalController.position.maxScrollExtent,
                        ),
                      );
                    }
                    if (_verticalControllerRight.hasClients) {
                      _verticalControllerRight.jumpTo(
                        newV.clamp(
                          0.0,
                          _verticalControllerRight.position.maxScrollExtent,
                        ),
                      );
                    }
                  } else if (_activePointers == 1 && !_isScrollingGesture) {
                    if (_selectionDelayTimer != null &&
                        _dragStartGlobalOffset != null) {
                      final double dist =
                          (event.position - _dragStartGlobalOffset!).distance;
                      if (dist > 10) {
                        _selectionDelayTimer?.cancel();
                        _selectionDelayTimer = null;
                        setState(() {
                          _gestureSelectedCells = Set.from(_selectedCells);
                          _isDragging = true;
                          _dragLastGlobalOffset = event.position;
                          _initializeGestureStart(_dragStartGlobalOffset!);
                          _gestureIsRemoveMode = null;
                        });
                        _updateSelectionFromOffsetInternal(event.position);
                        _startAutoScrollTimer();
                      }
                    }

                    if (_isDragging) {
                      setState(() {
                        _dragLastGlobalOffset = event.position;
                      });
                      _updateSelectionFromOffsetInternal(event.position);
                    }
                  }
                } else if (_isDragging) {
                  setState(() {
                    _dragLastGlobalOffset = event.position;
                  });
                }
              },
              onPointerUp: (event) {
                _activePointers--;
                if (_activePointers < 0) _activePointers = 0;
                if (_activePointers == 0) {
                  if (_selectionDelayTimer != null) {
                    _selectionDelayTimer?.cancel();
                    _selectionDelayTimer = null;

                    if (_isSumMode && !_isScrollingGesture) {
                      setState(() {
                        _gestureSelectedCells = Set.from(_selectedCells);
                        _dragLastGlobalOffset = event.position;
                        _initializeGestureStart(event.position);
                        _gestureIsRemoveMode = null;
                        _isDragging = false;
                      });
                      _updateSelectionFromOffsetInternal(event.position);
                    }
                  }

                  setState(() {
                    _isDragging = false;
                    _dragLastGlobalOffset = null;
                    _dragLockedHeader = null;
                    _isScrollingGesture = false;
                    _gestureIsRemoveMode = null;
                    _gestureSelectedCells.clear();
                    _dragStartGlobalOffset = null;
                  });
                  _stopAutoScrollTimer();
                }
              },
              onPointerCancel: (_) {
                _activePointers--;
                if (_activePointers < 0) _activePointers = 0;
                if (_activePointers == 0) {
                  _selectionDelayTimer?.cancel();
                  _selectionDelayTimer = null;
                  setState(() {
                    _isDragging = false;
                    _dragLastGlobalOffset = null;
                    _dragLockedHeader = null;
                    _isScrollingGesture = false;
                    _gestureIsRemoveMode = null;
                  });
                  _stopAutoScrollTimer();
                }
              },
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                controller: _horizontalController,
                physics: (_isSumMode || _fitToWidth)
                    ? const NeverScrollableScrollPhysics()
                    : const BouncingScrollPhysics(),
                child: SizedBox(
                  width: totalWidth,
                  height: constraints.maxHeight,
                  child: Column(
                    children: [
                      // Fixed Header
                      Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.1),
                              blurRadius: 4,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            _buildHeaderCell(
                              'ACT',
                              actWidth,
                              alignment: Alignment.center,
                            ),
                            ...visibleHeaders.map(
                              (h) => _buildHeaderCell(
                                h,
                                calculatedWidths[h]!,
                                alignment: Alignment.center,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Virtualized Body
                      Expanded(
                        child: ListView.builder(
                          padding: AdaptiveLayout.getAdaptivePadding(
                            context,
                            portraitH: 0,
                            landscapeH: 0,
                            portraitV: 0,
                            landscapeV: 0,
                            bottomBreath: AdaptiveLayout.kBottomPadding,
                          ),
                          key: _dataAreaKey,
                          controller: _verticalControllerRight,
                          physics: _isSumMode
                              ? const NeverScrollableScrollPhysics()
                              : const ClampingScrollPhysics(),
                          itemCount: transactions.length,
                          itemBuilder: (context, rowIdx) {
                            final tx = transactions[rowIdx];
                            final isEven = rowIdx % 2 == 0;

                            // STRICT CELL COLORING:
                            // Keep rowBg simple (alternating).
                            Color? rowBg;
                            rowBg = isEven ? null : const Color(0xFFF8FAFC);

                            return Row(
                              children: [
                                // Use highlightColor for Act cell too if available
                                _buildActCell(
                                  tx,
                                  actWidth,
                                  bgColor: tx.highlightColor != null
                                      ? Color(tx.highlightColor!)
                                      : rowBg,
                                ),
                                ...visibleHeaders.map<Widget>((header) {
                                  final value = tx.data[header];
                                  String displayValue =
                                      (value?.toString() ?? '-').toUpperCase();

                                  if (header == 'DATE' && value != null) {
                                    if (value is DateTime) {
                                      displayValue = DateFormat(
                                        'dd-MM-yyyy',
                                      ).format(value);
                                    } else {
                                      try {
                                        displayValue = DateFormat('dd-MM-yyyy')
                                            .format(
                                              DateTime.parse(value.toString()),
                                            );
                                      } catch (_) {}
                                    }
                                  } else if ([
                                    'AMOUNT',
                                    'RATE',
                                    'CBM/KG',
                                    'CBM/KG RATE',
                                    'T.RATE',
                                    'GST',
                                    'OTHER EXPENSES',
                                    'CREDIT',
                                    'TOTAL DEBIT',
                                  ].contains(header.toUpperCase())) {
                                    if (header == 'TOTAL DEBIT' &&
                                        (value == null ||
                                            value.toString().isEmpty ||
                                            value.toString() == '0' ||
                                            value.toString() == '0.00')) {
                                      final calc = _calculateDisplayTotalDebit(
                                        tx,
                                      );
                                      if (calc != 0) {
                                        displayValue = formatNumber(
                                          calc,
                                          header,
                                        );
                                      } else {
                                        displayValue = '-';
                                      }
                                    } else {
                                      displayValue = formatNumber(
                                        value,
                                        header,
                                      );
                                    }
                                  }

                                  final bool isErrorColumn = _isErrorCell(
                                    tx,
                                    header,
                                  );
                                  final bool isPartyError =
                                      header == 'PARTY NAME' &&
                                      tx.status == RowStatus.partyNotFound;

                                  final bool isSelected = _selectedCells
                                      .contains('${tx.originalIndex}|$header');

                                  // Determine Cell Background Color with Row Fallback
                                  Color? cellBg = rowBg;
                                  if (tx.cellColors.containsKey(header)) {
                                    final cVal = tx.cellColors[header];
                                    if (cVal != null) cellBg = Color(cVal);
                                  } else if (tx.highlightColor != null) {
                                    // Fallback to row-level highlight if no cell-specific color
                                    cellBg = Color(tx.highlightColor!);
                                  }
                                  if (isErrorColumn) {
                                    cellBg = const Color(
                                      0xFFFEE2E2,
                                    ); // Error overrides everything
                                  }
                                  if (isPartyError) {
                                    cellBg = const Color(0xFFFFEDD5);
                                  }

                                  Widget? customChild;
                                  if (header == 'CBM/KG' &&
                                      displayValue != '-') {
                                    final double rate =
                                        double.tryParse(
                                          tx.data['CBM/KG RATE']?.toString() ??
                                              '0',
                                        ) ??
                                        0;
                                    customChild = Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Text(
                                          displayValue,
                                          style: TextStyle(
                                            color: isErrorColumn
                                                ? Colors.red.shade900
                                                : (isPartyError
                                                      ? Colors.brown
                                                      : Colors.black87),
                                            fontWeight:
                                                isErrorColumn || isPartyError
                                                ? FontWeight.w900
                                                : FontWeight.w600,
                                            fontSize: 12.5,
                                          ),
                                        ),
                                        if (rate >= 50)
                                          Text(
                                            'cbm',
                                            style: TextStyle(
                                              fontSize: 9,
                                              color: Colors.grey.shade600,
                                              fontWeight: FontWeight.normal,
                                              height: 1.0,
                                            ),
                                          )
                                        else
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                'kg',
                                                style: TextStyle(
                                                  fontSize: 9,
                                                  height: 1.0,
                                                  color: Colors.grey.shade600,
                                                  fontWeight: FontWeight.normal,
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              Text(
                                                'pcs',
                                                style: TextStyle(
                                                  fontSize: 9,
                                                  height: 1.0,
                                                  color: Colors.grey.shade600,
                                                  fontWeight: FontWeight.normal,
                                                ),
                                              ),
                                              const SizedBox(width: 2),
                                              Text(
                                                'mtr',
                                                style: TextStyle(
                                                  fontSize: 9,
                                                  height: 1.0,
                                                  color: Colors.grey.shade600,
                                                  fontWeight: FontWeight.normal,
                                                ),
                                              ),
                                            ],
                                          ),
                                      ],
                                    );
                                  }

                                  return _buildDataCell(
                                    displayValue,
                                    calculatedWidths[header]!,
                                    isError: isErrorColumn,
                                    isPartyError: isPartyError,
                                    isMixedError:
                                        tx.errorMessage ==
                                        'MIXED_TRANSACTION_ERROR',
                                    bgColor: cellBg, // Usage
                                    alignment: Alignment.center,
                                    isSelected: isSelected,
                                    child: customChild,
                                    onTap: (details) {
                                      if (_isSumMode) {
                                        setState(() {
                                          final key =
                                              '${tx.originalIndex}|$header';
                                          if (_selectedCells.contains(key)) {
                                            _selectedCells.remove(key);
                                          } else {
                                            _selectedCells.add(key);
                                          }
                                        });
                                      } else {
                                        if (isPartyError) {
                                          _showPartyNotFoundDialog(tx);
                                        } else {
                                          _showEditDialog(
                                            _stagedTransactions,
                                            _stagedTransactions.indexOf(tx),
                                            initialHeader: header,
                                          );
                                        }
                                      }
                                    },
                                  );
                                }),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );

            if (_fitToWidth) {
              return FittedBox(
                fit: BoxFit.fitWidth,
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: totalWidth,
                  height:
                      constraints.maxHeight *
                      (totalWidth / constraints.maxWidth),
                  child: tableContent,
                ),
              );
            } else {
              return tableContent;
            }
          },
        ),
      ),
    );
  }

  void _showDebugDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Debug Info (First 50 Rows)'),
        content: SizedBox(
          width: double.maxFinite,
          height: 400,
          child: SingleChildScrollView(
            child: SelectableText(
              _debugLogs.isNotEmpty
                  ? _debugLogs.join('\n')
                  : 'No debug logs found.',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CLOSE'),
          ),
          TextButton(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: _debugLogs.join('\n')));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Copied to Clipboard')),
              );
            },
            child: const Text('COPY'),
          ),
        ],
      ),
    );
  }

  Future<Map<String, String>?> _showColumnMappingDialog(
    Map<String, String?> initialMapping,
    List<String> excelHeaders,
    Map<String, dynamic> sampleRow,
    Set<String> alreadyUsedHeaders,
  ) async {
    final Map<String, String?> mapping = Map.from(initialMapping);

    // Sort logic: Unmapped items first
    final List<String> sortedKeys = mapping.keys.toList();
    void sortKeys() {
      sortedKeys.sort((a, b) {
        final aMapped = mapping[a] != null;
        final bMapped = mapping[b] != null;
        if (!aMapped && bMapped) return -1;
        if (aMapped && !bMapped) return 1;
        return 0;
      });
    }

    sortKeys();

    // Filter State
    String activeFilter = 'ALL'; // DEBIT, CREDIT, ALL

    return showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final isLandscape =
                MediaQuery.of(context).orientation == Orientation.landscape;

            // Apply filtering logic inside the builder to react to state changes
            final currentKeys = sortedKeys.where((key) {
              if (activeFilter == 'ALL') return true;
              if (activeFilter == 'CREDIT') {
                return [
                  'PARTY NAME',
                  'DATE',
                  'DETAILS',
                  'CREDIT',
                ].contains(key);
              }
              if (activeFilter == 'DEBIT') {
                // Exclude Credit
                return key != 'CREDIT';
              }
              return true;
            }).toList();

            Widget buildFilterButton(
              String label,
              bool isActive,
              VoidCallback onTap, {
              bool isHalf = false,
            }) {
              return SizedBox(
                width: isHalf ? null : double.infinity, // Flexible if half
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isActive ? Colors.blue.shade50 : Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isActive ? Colors.blue : Colors.grey.shade300,
                      ),
                      boxShadow: [
                        if (!isActive)
                          BoxShadow(
                            color: Colors.grey.withOpacity(0.05),
                            blurRadius: 2,
                            offset: const Offset(0, 1),
                          ),
                      ],
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isActive ? Colors.blue : Colors.black87,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ),
              );
            }

            final filterSection = Container(
              width: isLandscape ? 180 : null, // Reduced width
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                border: isLandscape
                    ? Border(right: BorderSide(color: Colors.grey.shade200))
                    : Border(bottom: BorderSide(color: Colors.grey.shade200)),
              ),
              padding: const EdgeInsets.all(16),
              child: isLandscape
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'FILTERS',
                          style: TextStyle(
                            color: Colors.grey,
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Row 1: DEBIT | CREDIT
                        Row(
                          children: [
                            Expanded(
                              child: buildFilterButton(
                                'DEBIT',
                                activeFilter == 'DEBIT',
                                () => setDialogState(
                                  () => activeFilter = 'DEBIT',
                                ),
                                isHalf: true,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: buildFilterButton(
                                'CREDIT',
                                activeFilter == 'CREDIT',
                                () => setDialogState(
                                  () => activeFilter = 'CREDIT',
                                ),
                                isHalf: true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        // Row 2: ALL | RESET
                        Row(
                          children: [
                            Expanded(
                              child: buildFilterButton(
                                'ALL',
                                activeFilter == 'ALL',
                                () =>
                                    setDialogState(() => activeFilter = 'ALL'),
                                isHalf: true,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: buildFilterButton('RESET', false, () {
                                setDialogState(() {
                                  for (var key in mapping.keys) {
                                    mapping[key] = null;
                                  }
                                  sortKeys();
                                });
                              }, isHalf: true),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Divider(),
                        const SizedBox(height: 16),

                        // Row 3: AUTO MAP
                        ElevatedButton.icon(
                          onPressed: () {
                            setDialogState(() {
                              for (var standardCol in mapping.keys) {
                                for (var excelHeader in excelHeaders) {
                                  if (excelHeader.toUpperCase() ==
                                      standardCol.toUpperCase()) {
                                    mapping[standardCol] = excelHeader;
                                    break;
                                  }
                                  if (excelHeader.toUpperCase().contains(
                                    standardCol.toUpperCase(),
                                  )) {
                                    mapping[standardCol] = excelHeader;
                                    break;
                                  }
                                }
                              }
                              sortKeys();
                            });
                          },
                          icon: const Icon(Icons.auto_fix_high, size: 16),
                          label: const Text(
                            'AUTO MAP',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue.shade50,
                            foregroundColor: Colors.blue.shade800,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Row 1: Filters
                        Row(
                          children: [
                            Expanded(
                              child: buildFilterButton(
                                'DEBIT',
                                activeFilter == 'DEBIT',
                                () => setDialogState(
                                  () => activeFilter = 'DEBIT',
                                ),
                                isHalf: true,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: buildFilterButton(
                                'CREDIT',
                                activeFilter == 'CREDIT',
                                () => setDialogState(
                                  () => activeFilter = 'CREDIT',
                                ),
                                isHalf: true,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: buildFilterButton(
                                'ALL',
                                activeFilter == 'ALL',
                                () =>
                                    setDialogState(() => activeFilter = 'ALL'),
                                isHalf: true,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        // Row 2: Actions
                        Row(
                          children: [
                            Expanded(
                              child: buildFilterButton('RESET', false, () {
                                setDialogState(() {
                                  for (var key in mapping.keys) {
                                    mapping[key] = null;
                                  }
                                  sortKeys();
                                });
                              }, isHalf: true),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2, // Give Auto Map more space
                              child: ElevatedButton.icon(
                                onPressed: () {
                                  setDialogState(() {
                                    for (var standardCol in mapping.keys) {
                                      for (var excelHeader in excelHeaders) {
                                        if (excelHeader.toUpperCase() ==
                                            standardCol.toUpperCase()) {
                                          mapping[standardCol] = excelHeader;
                                          break;
                                        }
                                        if (excelHeader.toUpperCase().contains(
                                          standardCol.toUpperCase(),
                                        )) {
                                          mapping[standardCol] = excelHeader;
                                          break;
                                        }
                                      }
                                    }
                                    sortKeys();
                                  });
                                },
                                icon: const Icon(Icons.auto_fix_high, size: 16),
                                label: const Text(
                                  'AUTO MAP',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.blue.shade50,
                                  foregroundColor: Colors.blue.shade800,
                                  elevation: 0,
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  side: BorderSide(
                                    color: Colors.blue.withOpacity(0.3),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
            );

            final listSection = Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(24),
                itemCount: currentKeys.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final requiredCol = currentKeys[index];
                  final selectedHeader = mapping[requiredCol];
                  final isMapped = selectedHeader != null;

                  return Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isMapped
                            ? Colors.green.withOpacity(0.3)
                            : Colors.grey.shade200,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.grey.withOpacity(0.03),
                          blurRadius: 4,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ListTile(
                      onTap: () async {
                        await _openSelectionSheet(
                          context,
                          requiredCol,
                          excelHeaders,
                          alreadyUsedHeaders,
                          mapping,
                          sampleRow,
                          setDialogState,
                        );
                        setDialogState(() => sortKeys());
                      },
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isMapped
                              ? Colors.green.shade50
                              : Colors.orange.shade50,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          isMapped ? Icons.check : Icons.priority_high,
                          color: isMapped ? Colors.green : Colors.orange,
                          size: 18,
                        ),
                      ),
                      title: Text(
                        requiredCol,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      subtitle: isMapped
                          ? Text(
                              selectedHeader,
                              style: TextStyle(
                                color: Colors.blue.shade700,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          : Text(
                              'Not mapped',
                              style: TextStyle(color: Colors.grey.shade400),
                            ),
                      trailing: const Icon(
                        Icons.chevron_right,
                        color: Colors.grey,
                        size: 18,
                      ),
                    ),
                  );
                },
              ),
            );

            return Dialog(
              backgroundColor: Colors.white,
              insetPadding: EdgeInsets.zero, // Full Screen
              child: Column(
                children: [
                  // --- TOP APP BAR ---
                  Container(
                    padding: EdgeInsets.only(
                      top: MediaQuery.of(context).padding.top + 8,
                      bottom: 12,
                      left: 16,
                      right: 16,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        bottom: BorderSide(color: Colors.grey.shade200),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(context, null),
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Column Mapping',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 18,
                                ),
                              ),
                              Text(
                                'Match excel fields to app data',
                                style: TextStyle(
                                  color: Colors.grey,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () {
                            final Map<String, String> finalMapping = {};
                            final creditKeys = [
                              'PARTY NAME',
                              'DATE',
                              'DETAILS',
                              'CREDIT',
                            ];

                            mapping.forEach((key, value) {
                              if (value != null && value.isNotEmpty) {
                                if (activeFilter == 'CREDIT') {
                                  if (creditKeys.contains(key)) {
                                    finalMapping[key] = value;
                                  }
                                } else if (activeFilter == 'DEBIT') {
                                  if (key != 'CREDIT') {
                                    finalMapping[key] = value;
                                  }
                                } else {
                                  finalMapping[key] = value;
                                }
                              }
                            });
                            Navigator.pop(context, finalMapping);
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Theme.of(context).primaryColor,
                            foregroundColor: Colors.white,
                            elevation: 0,
                          ),
                          child: const Text('CONFIRM'),
                        ),
                      ],
                    ),
                  ),

                  // --- BODY ---
                  Expanded(
                    child: isLandscape
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [filterSection, listSection],
                          )
                        : Column(children: [filterSection, listSection]),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openSelectionSheet(
    BuildContext context,
    String requiredCol,
    List<String> excelHeaders,
    Set<String> alreadyUsedHeaders,
    Map<String, String?> mapping,
    Map<String, dynamic> sampleRow,
    StateSetter setDialogState,
  ) async {
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent, // For custom decoration
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (context, scrollController) {
          // Sort: Unused items first
          final sortedHeaders = List<String>.from(excelHeaders);
          sortedHeaders.sort((a, b) {
            final isUsedA =
                alreadyUsedHeaders.contains(a) || mapping.containsValue(a);
            final isUsedB =
                alreadyUsedHeaders.contains(b) || mapping.containsValue(b);
            if (isUsedA && !isUsedB) return 1;
            if (!isUsedA && isUsedB) return -1;
            return 0; // Keep original order otherwise
          });

          return Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                // --- HANDLE BAR ---
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 12, bottom: 8),
                    width: 40,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),

                // --- HEADER ---
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                  child: Column(
                    children: [
                      Text(
                        'Select Column',
                        style: TextStyle(
                          color: Colors.grey.shade500,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        requiredCol,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 20,
                          color: Color(0xFF0A192F),
                        ),
                      ),
                    ],
                  ),
                ),

                // --- LIST ---
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    itemCount: sortedHeaders.length + 1, // +1 for "Ignore"
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      if (idx == 0) {
                        return ListTile(
                          leading: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.grey.shade100,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const Icon(
                              Icons.close,
                              color: Colors.grey,
                              size: 20,
                            ),
                          ),
                          title: const Text(
                            'Ignore / Leave Unmapped',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: Colors.grey,
                            ),
                          ),
                          onTap: () => Navigator.pop(context, ''),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          tileColor: Colors.grey.shade50,
                        );
                      }
                      final header = sortedHeaders[idx - 1];
                      final isUsed =
                          alreadyUsedHeaders.contains(header) ||
                          mapping.containsValue(header);
                      final sampleVal = sampleRow[header]?.toString() ?? '-';
                      final bool isCurrentSelection =
                          mapping[requiredCol] == header;

                      return Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: isUsed && !isCurrentSelection
                              ? () {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'Column already mapped. Long press to force select.',
                                      ),
                                      duration: Duration(seconds: 1),
                                    ),
                                  );
                                }
                              : () => Navigator.pop(context, header),
                          onLongPress: isUsed
                              ? () => Navigator.pop(context, header)
                              : null,
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: isCurrentSelection
                                    ? Theme.of(context).primaryColor
                                    : (isUsed
                                          ? Colors.transparent
                                          : Colors.grey.shade200),
                              ),
                              borderRadius: BorderRadius.circular(12),
                              color: isCurrentSelection
                                  ? Theme.of(
                                      context,
                                    ).primaryColor.withValues(alpha: 0.05)
                                  : (isUsed
                                        ? Colors.grey.shade50
                                        : Colors.white),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        header,
                                        style: TextStyle(
                                          color: isUsed
                                              ? Colors.grey
                                              : const Color(0xFF0A192F),
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Sample: $sampleVal',
                                        style: TextStyle(
                                          color: isUsed
                                              ? Colors.grey.shade400
                                              : Colors.grey.shade600,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (isCurrentSelection)
                                  Icon(
                                    Icons.check_circle,
                                    color: Theme.of(context).primaryColor,
                                  ),
                                if (isUsed && !isCurrentSelection)
                                  const Text(
                                    'Mapped',
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: Colors.grey,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                              ],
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
      ),
    );

    if (picked != null) {
      setDialogState(() {
        mapping[requiredCol] = picked.isEmpty ? null : picked;
      });
    }
  }

  void _showMixedErrorOverlay() {
    final hasMixedErrors = _stagedTransactions.any(
      (tx) => tx.errorMessage == 'MIXED_TRANSACTION_ERROR',
    );
    if (!hasMixedErrors) return;

    final overlayState = Overlay.of(context);

    // Remove existing if any
    _mixedErrorOverlayEntry?.remove();

    _mixedErrorOverlayEntry = OverlayEntry(
      builder: (context) {
        return _ProfessionalWarningOverlay(
          onFinished: () {
            _mixedErrorOverlayEntry?.remove();
            _mixedErrorOverlayEntry = null;
          },
        );
      },
    );

    overlayState.insert(_mixedErrorOverlayEntry!);
  }

  bool _isErrorCell(StagedTransaction tx, String header) {
    if (tx.status == RowStatus.validationError) {
      if (tx.errorColumns.contains(header)) return true;
    }
    return false;
  }
}

class _ProfessionalWarningOverlay extends StatefulWidget {
  final VoidCallback onFinished;
  const _ProfessionalWarningOverlay({required this.onFinished});

  @override
  State<_ProfessionalWarningOverlay> createState() =>
      _ProfessionalWarningOverlayState();
}

class _ProfessionalWarningOverlayState
    extends State<_ProfessionalWarningOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    );

    _scaleAnimation = Tween<double>(
      begin: 0.8,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));

    _fadeAnimation = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0, 0.5, curve: Curves.easeIn),
      ),
    );

    _controller.forward();
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) {
        _controller.reverse().then((_) => widget.onFinished());
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Stack(
        children: [
          // Glass Background with Redish Smoky Tint
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      Colors.red.withValues(alpha: 0.15),
                      Colors.black.withValues(alpha: 0.45),
                    ],
                    radius: 1.5,
                  ),
                ),
              ),
            ),
          ),
          Center(
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: ScaleTransition(
                scale: _scaleAnimation,
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 32),
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(32),
                    boxShadow: [
                      // Inner Shadow
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 40,
                        offset: const Offset(0, 15),
                      ),
                      // Outer Smoky Red Glow
                      BoxShadow(
                        color: Colors.red.withValues(alpha: 0.12),
                        blurRadius: 30,
                        spreadRadius: 10,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Alert Icon Section
                      Container(
                        width: 80,
                        height: 80,
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.warning_rounded,
                          color: Colors.red.shade600,
                          size: 40,
                        ),
                      ),
                      const SizedBox(height: 24),
                      // Title
                      const Text(
                        'CAUTION AHEAD',
                        style: TextStyle(
                          color: Color(0xFF1E293B),
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.0,
                        ),
                      ),
                      const SizedBox(height: 16),
                      // Subtitle
                      Text(
                        'Mixed transaction values detected. Debit and Credit cannot coexist in the same row.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          height: 1.5,
                        ),
                      ),
                      const SizedBox(height: 24),
                      // Action Label
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          'FIX HIGHLIGHTED CELLS',
                          style: TextStyle(
                            color: Colors.red.shade700,
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.0,
                          ),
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
}

class QuickEditDialogContent extends StatefulWidget {
  final List<StagedTransaction> allTxs;
  final int initialIndex;
  final List<String> headers;
  final String? initialHeader;
  final Future<void> Function(StagedTransaction) onValidate;
  final VoidCallback onRefreshParent;

  const QuickEditDialogContent({
    super.key,
    required this.allTxs,
    required this.initialIndex,
    required this.headers,
    this.initialHeader,
    required this.onValidate,
    required this.onRefreshParent,
  });

  @override
  State<QuickEditDialogContent> createState() => _QuickEditDialogContentState();
}

class _QuickEditDialogContentState extends State<QuickEditDialogContent> {
  late int currentIndex;
  final Map<String, TextEditingController> controllers = {};
  final Map<String, FocusNode> focusNodes = {};
  final ScrollController scrollController = ScrollController();
  String? focusedHeader;
  late List<String> validHeaders;

  @override
  void initState() {
    super.initState();
    currentIndex = widget.initialIndex;
    validHeaders = widget.headers.where((h) => h != 'TOTAL DEBIT').toList();
    _updateControllers(widget.allTxs[currentIndex]);

    // Auto-focus logic
    focusedHeader = widget.initialHeader;
    if (focusedHeader == null && validHeaders.isNotEmpty) {
      // focusedHeader = validHeaders.first; // Optional: auto-focus first field
    }
  }

  void _updateControllers(StagedTransaction tx) {
    for (var header in widget.headers) {
      String text = tx.data[header]?.toString() ?? '';
      if (header == 'DATE' && text.contains('T')) {
        text = text.split('T').first;
      } else if ([
        'AMOUNT',
        'RATE',
        'CBM/KG',
        'CBM/KG RATE',
        'T.RATE',
        'GST',
        'OTHER EXPENSES',
        'CREDIT',
        'TOTAL DEBIT',
      ].contains(header.toUpperCase())) {
        text = formatNumber(tx.data[header], header.toUpperCase());
      }

      // CLEANUP: If text is '-' or '0.00', show empty field for easier editing
      if (text == '-' || text == '0.00' || text == '0') {
        text = '';
      }

      if (!controllers.containsKey(header)) {
        controllers[header] = TextEditingController();
      }
      controllers[header]!.text = text;

      if (!focusNodes.containsKey(header)) {
        focusNodes[header] = FocusNode();
      }
    }
  }

  @override
  void dispose() {
    scrollController.dispose();
    for (var node in focusNodes.values) {
      node.dispose();
    }
    for (var controller in controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _focusNext() {
    if (focusedHeader == null && validHeaders.isNotEmpty) {
      setState(() => focusedHeader = validHeaders.first);
    } else if (focusedHeader != null) {
      final idx = validHeaders.indexOf(focusedHeader!);
      if (idx != -1 && idx < validHeaders.length - 1) {
        final nextHeader = validHeaders[idx + 1];
        setState(() => focusedHeader = nextHeader);
        scrollController.animateTo(
          (idx + 1) * 105.0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        );
        focusNodes[nextHeader]?.requestFocus();
      }
    }
  }

  Widget _buildHeader({required bool compact}) {
    final tx = widget.allTxs[currentIndex];
    return Padding(
      padding: EdgeInsets.only(
        left: compact ? 10 : 16,
        right: compact ? 10 : 16,
        top: compact ? 8 : 8,
        bottom: compact ? 4 : 0,
      ),
      child: Row(
        children: [
          Icon(
            Icons.edit_note_rounded,
            color: Colors.blueAccent,
            size: compact ? 24 : 24,
          ),
          const SizedBox(width: 8),
          if (!compact)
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

          // Nav Buttons
          TextButton.icon(
            onPressed: currentIndex > 0
                ? () async {
                    setState(() {
                      // Save current state to list
                      for (var h in widget.headers) {
                        if (controllers.containsKey(h)) {
                          final val = controllers[h]!.text;
                          tx.data[h] = val.isEmpty ? null : val;
                        }
                      }
                    });
                    setState(() {
                      currentIndex--;
                      _updateControllers(widget.allTxs[currentIndex]);
                    });
                  }
                : null,
            icon: Icon(Icons.chevron_left_rounded, size: compact ? 22 : 22),
            label: Text(
              compact ? 'PREV' : 'PREV',
              style: const TextStyle(fontSize: 10),
            ),
            style: TextButton.styleFrom(
              foregroundColor: currentIndex > 0
                  ? Colors.blueAccent
                  : Colors.white24,
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            onPressed: currentIndex < widget.allTxs.length - 1
                ? () async {
                    setState(() {
                      for (var h in widget.headers) {
                        if (controllers.containsKey(h)) {
                          final val = controllers[h]!.text;
                          tx.data[h] = val.isEmpty ? null : val;
                        }
                      }
                    });
                    setState(() {
                      currentIndex++;
                      _updateControllers(widget.allTxs[currentIndex]);
                    });
                  }
                : null,
            icon: Icon(Icons.chevron_right_rounded, size: compact ? 22 : 22),
            label: Text(
              compact ? 'NEXT' : 'NEXT',
              style: const TextStyle(fontSize: 10),
            ),
            style: TextButton.styleFrom(
              foregroundColor: currentIndex < widget.allTxs.length - 1
                  ? Colors.blueAccent
                  : Colors.white24,
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),

          const SizedBox(width: 8),
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'CANCEL',
              style: TextStyle(
                color: Colors.grey.shade400,
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: compact ? 30 : 32,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blueAccent,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                elevation: 0,
              ),
              onPressed: () async {
                setState(() {
                  for (var h in widget.headers) {
                    if (controllers.containsKey(h)) {
                      final val = controllers[h]!.text;
                      tx.data[h] = val.isEmpty ? null : val;
                    }
                  }
                });
                await widget.onValidate(widget.allTxs[currentIndex]);
                if (mounted) {
                  widget.onRefreshParent();
                  Navigator.pop(context);
                }
              },
              child: const Text(
                'SAVE',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 10),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final tx = widget.allTxs[currentIndex];

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          focusedHeader != null &&
          focusedHeader != 'DATE' &&
          focusNodes[focusedHeader]?.canRequestFocus == true) {
        if (!focusNodes[focusedHeader]!.hasFocus) {
          focusNodes[focusedHeader]!.requestFocus();
        }
      }
    });

    if (isLandscape) {
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        backgroundColor: const Color(0xFF1E293B),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        alignment: MediaQuery.of(context).viewInsets.bottom > 0
            ? Alignment.topCenter
            : Alignment.bottomCenter,
        clipBehavior: Clip.none,
        child: Container(
          width: double.infinity,
          clipBehavior: Clip.none,
          constraints: const BoxConstraints(maxHeight: 150),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
                ),
                child: _buildHeader(compact: true),
              ),
              Padding(
                padding: const EdgeInsets.only(
                  left: 10,
                  right: 10,
                  top: 0,
                  bottom: 6,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: validHeaders.map((header) {
                    final bool isFocused = header == focusedHeader;
                    TextInputType keyboardType = TextInputType.text;
                    final h = header.toUpperCase();
                    bool isNumeric = false;
                    // Explicit checks first
                    if (h == 'AMOUNT' ||
                        h == 'RATE' ||
                        h == 'GST' ||
                        h == 'CREDIT' ||
                        h == 'CBM/KG' ||
                        h == 'CBM/KG RATE' ||
                        h == 'T.RATE') {
                      isNumeric = true;
                    } else if (!h.contains('PARTY') &&
                        !h.contains('DETAILS') &&
                        !h.contains('INVOICE') &&
                        !h.contains('CTN')) {
                      if (h.contains('AMT') ||
                          h.contains('RATE') ||
                          h.contains('GST') ||
                          h.contains('EXP') ||
                          h.contains('CREDIT') ||
                          h.contains('DEBIT') ||
                          h.contains('TR') ||
                          h.contains('RT') ||
                          h.contains('C/K') ||
                          h.contains('CR') ||
                          h.contains('CBM')) {
                        isNumeric = true;
                      }
                    }
                    if (isNumeric) {
                      keyboardType = const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      );
                    }

                    return Expanded(
                      child: Container(
                        margin: const EdgeInsets.only(right: 4),
                        child: Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.bottomLeft,
                          children: [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  header,
                                  style: const TextStyle(
                                    color: Colors.grey,
                                    fontSize: 8,
                                    fontWeight: FontWeight.bold,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 3),
                                Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF334155),
                                    borderRadius: BorderRadius.circular(6),
                                    border: isFocused
                                        ? Border.all(
                                            color: Colors.blue,
                                            width: 2,
                                          )
                                        : Border.all(color: Colors.transparent),
                                  ),
                                  child: TextFormField(
                                    controller: controllers[header],
                                    focusNode: focusNodes[header],
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    keyboardType: keyboardType,
                                    inputFormatters: isNumeric
                                        ? [StrictNumericFormatter()]
                                        : [],
                                    decoration: const InputDecoration(
                                      contentPadding: EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 8,
                                      ),
                                      border: InputBorder.none,
                                      isDense: true,
                                    ),
                                    onChanged: (val) => setState(() {}),
                                    onTap: () async {
                                      setState(() => focusedHeader = header);
                                      if (header == 'DATE') {
                                        DateTime initialDate = DateTime.now();
                                        try {
                                          initialDate = DateTime.parse(
                                            controllers[header]!.text,
                                          );
                                        } catch (_) {}
                                        final originalDateRaw =
                                            tx.originalData['DATE'];
                                        String originalDateStr = 'Unknown';
                                        if (originalDateRaw != null) {
                                          if (originalDateRaw is DateTime) {
                                            originalDateStr = DateFormat(
                                              'yyyy-MM-dd',
                                            ).format(originalDateRaw);
                                          } else {
                                            originalDateStr = originalDateRaw
                                                .toString()
                                                .split('T')
                                                .first;
                                          }
                                        }

                                        SystemChannels.textInput.invokeMethod(
                                          'TextInput.hide',
                                        );
                                        FocusScope.of(context).unfocus();
                                        await Future.delayed(
                                          const Duration(milliseconds: 300),
                                        );
                                        if (!context.mounted) return;
                                        final DateTime?
                                        picked = await showDialog<DateTime>(
                                          context: context,
                                          barrierColor: Colors.transparent,
                                          builder: (context) => Theme(
                                            data: Theme.of(context).copyWith(
                                              dialogTheme:
                                                  const DialogThemeData(
                                                    shape:
                                                        RoundedRectangleBorder(
                                                          borderRadius:
                                                              BorderRadius.all(
                                                                Radius.circular(
                                                                  28,
                                                                ),
                                                              ),
                                                        ),
                                                  ),
                                            ),
                                            child: DatePickerDialog(
                                              initialDate: initialDate,
                                              firstDate: DateTime(2000),
                                              lastDate: DateTime(2100),
                                              helpText:
                                                  'EXCEL: $originalDateStr',
                                            ),
                                          ),
                                        );
                                        if (picked != null) {
                                          setState(
                                            () => controllers[header]!.text =
                                                DateFormat(
                                                  'yyyy-MM-dd',
                                                ).format(picked),
                                          );
                                        }
                                      }
                                    },
                                    onFieldSubmitted: (_) => _focusNext(),
                                  ),
                                ),
                              ],
                            ),
                            if (isFocused)
                              Positioned(
                                top: -45,
                                left: -150,
                                right: -150,
                                child: Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ), // Larger padding
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF3B82F6),
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.3,
                                              ),
                                              blurRadius: 4,
                                              offset: const Offset(0, 2),
                                            ),
                                          ],
                                        ),
                                        child: Text(
                                          controllers[header]?.text ?? '',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 14,
                                          ),
                                          maxLines: 1,
                                          softWrap: false,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      // --- PORTRAIT ---
      return Dialog(
        backgroundColor: const Color(0xFF1E293B),
        insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 20),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        alignment: MediaQuery.of(context).viewInsets.bottom > 0
            ? Alignment.topCenter
            : Alignment.center,
        clipBehavior: Clip.none,
        child: Container(
          width: double.infinity,
          clipBehavior: Clip.none,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                decoration: const BoxDecoration(
                  color: Color(0xFF0F172A),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                ),
                child: _buildHeader(compact: true),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: validHeaders.map((header) {
                      TextInputType keyboardType = TextInputType.text;
                      final h = header.toUpperCase();
                      bool isNumeric = false;
                      // Explicit checks first
                      if (h == 'AMOUNT' ||
                          h == 'RATE' ||
                          h == 'GST' ||
                          h == 'CREDIT' ||
                          h == 'CBM/KG' ||
                          h == 'CBM/KG RATE' ||
                          h == 'T.RATE') {
                        isNumeric = true;
                      } else if (!h.contains('PARTY') &&
                          !h.contains('DETAILS') &&
                          !h.contains('INVOICE') &&
                          !h.contains('CTN')) {
                        if (h.contains('AMT') ||
                            h.contains('RATE') ||
                            h.contains('GST') ||
                            h.contains('EXP') ||
                            h.contains('CREDIT') ||
                            h.contains('DEBIT') ||
                            h.contains('TR') ||
                            h.contains('RT') ||
                            h.contains('C/K') ||
                            h.contains('CR') ||
                            h.contains('CBM')) {
                          isNumeric = true;
                        }
                      }
                      if (isNumeric) {
                        keyboardType = const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        );
                      }

                      final double availableWidth =
                          MediaQuery.of(context).size.width - 20 - 20;
                      final double itemWidth = (availableWidth - 8) / 2;

                      return SizedBox(
                        width: itemWidth,
                        child: Stack(
                          clipBehavior: Clip.none,
                          alignment: Alignment.center,
                          children: [
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  header,
                                  style: const TextStyle(
                                    color: Colors.grey,
                                    fontSize: 9,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                header == 'DATE'
                                    ? TextFormField(
                                        controller: controllers[header],
                                        focusNode: focusNodes[header],
                                        readOnly: true,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        decoration: InputDecoration(
                                          suffixIcon: const Icon(
                                            Icons.calendar_today,
                                            size: 12,
                                            color: Colors.blueAccent,
                                          ),
                                          enabledBorder: UnderlineInputBorder(
                                            borderSide: BorderSide(
                                              color: Colors.grey.shade700,
                                            ),
                                          ),
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                vertical: 8,
                                              ),
                                        ),
                                        onTap: () async {
                                          setState(
                                            () => focusedHeader = header,
                                          );
                                          DateTime initialDate = DateTime.now();
                                          try {
                                            initialDate = DateTime.parse(
                                              controllers[header]!.text,
                                            );
                                          } catch (_) {}
                                          final originalDateRaw =
                                              tx.originalData['DATE'];
                                          String originalDateStr = 'Unknown';
                                          if (originalDateRaw != null) {
                                            if (originalDateRaw is DateTime) {
                                              originalDateStr = DateFormat(
                                                'yyyy-MM-dd',
                                              ).format(originalDateRaw);
                                            } else {
                                              originalDateStr = originalDateRaw
                                                  .toString()
                                                  .split('T')
                                                  .first;
                                            }
                                          }

                                          SystemChannels.textInput.invokeMethod(
                                            'TextInput.hide',
                                          );
                                          FocusScope.of(context).unfocus();
                                          await Future.delayed(
                                            const Duration(milliseconds: 300),
                                          );
                                          if (!context.mounted) return;
                                          final DateTime?
                                          picked = await showDialog<DateTime>(
                                            context: context,
                                            barrierColor: Colors.transparent,
                                            builder: (context) => Theme(
                                              data: Theme.of(context).copyWith(
                                                dialogTheme: const DialogThemeData(
                                                  shape: RoundedRectangleBorder(
                                                    borderRadius:
                                                        BorderRadius.all(
                                                          Radius.circular(28),
                                                        ),
                                                  ),
                                                ),
                                              ),
                                              child: DatePickerDialog(
                                                initialDate: initialDate,
                                                firstDate: DateTime(2000),
                                                lastDate: DateTime(2100),
                                                helpText:
                                                    'EXCEL: $originalDateStr',
                                              ),
                                            ),
                                          );
                                          if (picked != null) {
                                            setState(
                                              () => controllers[header]!.text =
                                                  DateFormat(
                                                    'yyyy-MM-dd',
                                                  ).format(picked),
                                            );
                                          }
                                        },
                                      )
                                    : TextFormField(
                                        controller: controllers[header],
                                        focusNode: focusNodes[header],
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                        ),
                                        keyboardType: keyboardType,
                                        inputFormatters: isNumeric
                                            ? [StrictNumericFormatter()]
                                            : [],
                                        decoration: InputDecoration(
                                          enabledBorder: UnderlineInputBorder(
                                            borderSide: BorderSide(
                                              color: Colors.grey.shade700,
                                            ),
                                          ),
                                          isDense: true,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                vertical: 8,
                                              ),
                                        ),
                                        textCapitalization:
                                            TextCapitalization.characters,
                                        onChanged: (val) => setState(() {}),
                                        onTap: () => setState(
                                          () => focusedHeader = header,
                                        ),
                                      ),
                              ],
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
  }
}

class StrictNumericFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;

    // Convert comma to minus immediately (Samsung keyboard workaround)
    final String newText = newValue.text.replaceAll(',', '-');

    if (RegExp(r'^-?[0-9]*\.?[0-9]*$').hasMatch(newText)) {
      return newValue.copyWith(
        text: newText,
        selection: TextSelection.collapsed(offset: newText.length),
      );
    }
    return oldValue;
  }
}
