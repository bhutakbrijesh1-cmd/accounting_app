import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import 'dart:io';
import 'database_helper.dart';
import 'utils/adaptive_layout.dart';

class PartyNotesPage extends StatefulWidget {
  final int partyId;
  final String partyName;
  final VoidCallback? onBack;

  const PartyNotesPage({
    super.key,
    required this.partyId,
    required this.partyName,
    this.onBack,
  });

  @override
  State<PartyNotesPage> createState() => _PartyNotesPageState();
}

class _PartyNotesPageState extends State<PartyNotesPage>
    with TickerProviderStateMixin {
  bool _isExcelMode = true;
  bool _isFocusMode = false;
  bool _isLoading = true;

  // Excel Mode State
  List<String> _headers = ['Item', 'Rate', 'Qty', 'Amount'];
  List<Map<String, String>> _rows = [];
  final ScrollController _horizontalController = ScrollController();
  final ScrollController _verticalController = ScrollController();

  // Word Mode State
  final TextEditingController _wordController = TextEditingController();

  Timer? _autoSaveTimer;
  final dbHelper = DatabaseHelper.instance;

  // Track focused cell for "Double-Tap to Edit"
  String? _editingCellKey; // e.g., "rowIdx_header"
  final Map<String, FocusNode> _focusNodes = {};
  final Map<String, GlobalKey> _cellKeys = {};
  final Map<String, TextEditingController> _cellControllers = {};

  @override
  void initState() {
    super.initState();
    _loadNotes();
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    _horizontalController.dispose();
    _verticalController.dispose();
    _wordController.dispose();
    for (var node in _focusNodes.values) {
      node.dispose();
    }
    for (var controller in _cellControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadNotes() async {
    final notes = await dbHelper.getPartyNotes(widget.partyId);
    if (notes != null) {
      setState(() {
        if (notes['excel_data'] != null) {
          final data = jsonDecode(notes['excel_data']);
          _headers = List<String>.from(
            data['headers'] ?? ['Item', 'Rate', 'Qty', 'Amount'],
          );
          _rows = (data['rows'] as List).map((r) {
            final Map<String, String> row = Map<String, String>.from(r);
            // Ensure all headers have a value (Null-Safe Initialization)
            for (var h in _headers) {
              row.putIfAbsent(h, () => '');
            }
            return row;
          }).toList();
        }
        if (notes['word_data'] != null) {
          _wordController.text = notes['word_data'] ?? '';
        }
        _isLoading = false;
      });
    } else {
      setState(() {
        _rows = [
          {'Item': '', 'Rate': '', 'Qty': '', 'Amount': ''},
        ];
        _isLoading = false;
      });
    }
  }

  void _triggerAutoSave() {
    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(milliseconds: 1000), () {
      _saveNotes();
    });
  }

  Future<void> _saveNotes() async {
    final excelData = jsonEncode({'headers': _headers, 'rows': _rows});
    await dbHelper.savePartyNotes(
      widget.partyId,
      excelData: excelData,
      wordData: _wordController.text,
    );
  }

  void _addColumn({int? at}) {
    showDialog(
      context: context,
      builder: (context) {
        final controller = TextEditingController();
        return AlertDialog(
          title: const Text('Add New Column'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Column Name'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final String name = controller.text.trim();
                if (name.isNotEmpty) {
                  if (_headers.contains(name)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Column name already exists'),
                      ),
                    );
                    return;
                  }
                  setState(() {
                    if (at != null && at <= _headers.length) {
                      _headers.insert(at, name);
                    } else {
                      _headers.add(name);
                    }
                    for (var row in _rows) {
                      row[name] = ''; // Null-Safe Initialization
                    }
                    _clearMetadata();
                  });
                  Navigator.pop(context);
                  _triggerAutoSave();
                }
              },
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
  }

  void _addRow({int? at}) {
    setState(() {
      final newRow = <String, String>{};
      for (var h in _headers) {
        newRow[h] = ''; // Null-Safe Initialization
      }
      if (at != null && at <= _rows.length) {
        _rows.insert(at, newRow);
        _clearMetadata(); // Reset metadata to prevent index mismatch
      } else {
        _rows.add(newRow);
      }
    });
    _triggerAutoSave();
  }

  void _clearAll() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear All Notes?'),
        content: const Text(
          'This will delete all content in both Excel and Word modes for this party.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _headers = ['Item', 'Rate', 'Qty', 'Amount'];
                _rows = [
                  {'Item': '', 'Rate': '', 'Qty': '', 'Amount': ''},
                ];
                _wordController.clear();
              });
              _saveNotes();
              Navigator.pop(context);
            },
            child: const Text('Clear', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Future<void> _exportToSheet() async {
    final xlsio.Workbook workbook = xlsio.Workbook();
    final xlsio.Worksheet sheet = workbook.worksheets[0];
    sheet.name = 'Notes';

    // Headers
    for (int i = 0; i < _headers.length; i++) {
      sheet.getRangeByIndex(1, i + 1).setText(_headers[i]);
      sheet.getRangeByIndex(1, i + 1).cellStyle.bold = true;
    }

    // Data
    for (int i = 0; i < _rows.length; i++) {
      for (int j = 0; j < _headers.length; j++) {
        sheet
            .getRangeByIndex(i + 2, j + 1)
            .setText(_rows[i][_headers[j]] ?? '');
      }
    }

    final List<int> bytes = workbook.saveAsStream();
    workbook.dispose();

    final String path = (await getTemporaryDirectory()).path;
    final String fileName =
        '${widget.partyName}_Notes_${DateFormat('ddMMyy_HHmm').format(DateTime.now())}.xlsx';
    final File file = File('$path/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    await OpenFilex.open(file.path);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    final bool isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return Scaffold(
      backgroundColor: Colors.white,
      resizeToAvoidBottomInset: true,
      appBar: (_isFocusMode || isLandscape)
          ? null
          : AppBar(
              title: Text(
                '${widget.partyName} - Notes',
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF333333),
                ),
              ),
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFF333333),
              elevation: 0,
              actions: [
                if (_isExcelMode)
                  IconButton(
                    onPressed: _exportToSheet,
                    icon: const Icon(
                      Icons.file_download_outlined,
                      color: Colors.blueAccent,
                    ),
                  ),
                IconButton(
                  onPressed: _clearAll,
                  icon: const Icon(Icons.delete_sweep, color: Colors.redAccent),
                ),
              ],
            ),
      body: OrientationBuilder(
        builder: (context, orientation) {
          return GestureDetector(
            onDoubleTap: () => setState(() => _isFocusMode = !_isFocusMode),
            onTap: () {
              if (_editingCellKey != null) {
                setState(() => _editingCellKey = null);
              }
            },
            child: SafeArea(
              left: false,
              right: true,
              child: Column(
                children: [
                  if (!_isFocusMode && !isLandscape) _buildToggleSwitch(),
                  Expanded(
                    child: _isExcelMode ? _buildExcelView() : _buildWordView(),
                  ),
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: _isExcelMode
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: _addColumn,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.blueAccent,
                    side: const BorderSide(
                      color: Colors.blueAccent,
                      width: 1.5,
                    ),
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(12),
                    backgroundColor: Colors.white,
                  ),
                  child: const Icon(Icons.view_column, size: 20),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: _addRow,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.blueAccent,
                    backgroundColor: Colors.white,
                    side: const BorderSide(
                      color: Colors.blueAccent,
                      width: 1.5,
                    ),
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(16),
                  ),
                  child: const Icon(Icons.add, size: 28),
                ),
              ],
            )
          : null,
    );
  }

  Widget _buildToggleSwitch() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      height: 40,
      decoration: BoxDecoration(
        color: const Color(0xFFEEEEEE),
        borderRadius: BorderRadius.circular(25),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeInOut,
            alignment: _isExcelMode
                ? Alignment.centerLeft
                : Alignment.centerRight,
            child: Container(
              margin: const EdgeInsets.all(2),
              width: MediaQuery.of(context).size.width / 2 - 18,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(25),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black12,
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _isExcelMode = true),
                  child: Center(
                    child: Text(
                      'SPREADSHEET',
                      style: TextStyle(
                        color: _isExcelMode
                            ? const Color(0xFF202124)
                            : Colors.black38,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => _isExcelMode = false),
                  child: Center(
                    child: Text(
                      'DOCUMENT',
                      style: TextStyle(
                        color: !_isExcelMode
                            ? const Color(0xFF202124)
                            : Colors.black38,
                        fontWeight: FontWeight.w700,
                        fontSize: 11,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildExcelView() {
    final bool isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double screenWidth = constraints.maxWidth;
        const double indexWidth = 52.0;
        final int colCount = _headers.isNotEmpty ? _headers.length : 4;

        // Calculate width to fit all headers if count <= 4, otherwise use a comfortable scrollable width
        final double columnWidth = colCount <= 4
            ? (screenWidth - indexWidth - 2) / colCount
            : 110.0;
        final double totalContentWidth =
            indexWidth + (colCount * columnWidth) + 40;

        return Container(
          margin: EdgeInsets.symmetric(
            horizontal: isLandscape ? 0 : 12,
            vertical: isLandscape ? 0 : 8,
          ),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: isLandscape
                ? BorderRadius.zero
                : BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFE0E0E0), width: 0.5),
          ),
          child: Column(
            children: [
              // Unified Horizontal Scroll for syncing Headers and Columns
              Expanded(
                child: SingleChildScrollView(
                  controller: _horizontalController,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: SizedBox(
                    width: totalContentWidth,
                    child: Column(
                      children: [
                        // Professional Sticky Headers
                        Container(
                          decoration: const BoxDecoration(
                            color: Color(0xFFF5F5F5),
                            border: Border(
                              bottom: BorderSide(
                                color: Color(0xFFE0E0E0),
                                width: 0.5,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              const SizedBox(width: 52), // Index Column Space
                              ..._headers.asMap().entries.map((entry) {
                                final int idx = entry.key;
                                final String h = entry.value;
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onLongPress: () => _showColumnOptions(idx, h),
                                  child: Container(
                                    key: ValueKey('header_col_$h'),
                                    width: columnWidth,
                                    height: 40,
                                    decoration: const BoxDecoration(
                                      color: Color(
                                        0xFFF5F5F5,
                                      ), // Explicit Solid Background
                                      border: Border(
                                        right: BorderSide(
                                          color: Color(0xFFE0E0E0),
                                          width: 0.5,
                                        ),
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        h.toUpperCase(),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(
                                          color: Color(0xFF333333),
                                          fontWeight: FontWeight.w800,
                                          fontSize: 10,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                              const SizedBox(width: 40), // Tail space
                            ],
                          ),
                        ),
                        // Main Grid Data
                        Expanded(
                          child: Scrollbar(
                            controller: _verticalController,
                            child: ListView.builder(
                              padding: const EdgeInsets.only(
                                bottom: AdaptiveLayout.kBottomPadding,
                              ),
                              controller: _verticalController,
                              physics: const BouncingScrollPhysics(),
                              itemCount: _rows.length,
                              itemBuilder: (context, rowIdx) {
                                return IntrinsicHeight(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      // Row Index
                                      GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onLongPress: () =>
                                            _showRowOptions(rowIdx),
                                        child: Container(
                                          width: 52,
                                          constraints: const BoxConstraints(
                                            minHeight: 45,
                                          ),
                                          alignment: Alignment.center,
                                          decoration: const BoxDecoration(
                                            color: Color(0xFFF5F5F5),
                                            border: Border(
                                              right: BorderSide(
                                                color: Color(0xFFE0E0E0),
                                                width: 0.5,
                                              ),
                                              bottom: BorderSide(
                                                color: Color(0xFFE0E0E0),
                                                width: 0.5,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            '${rowIdx + 1}',
                                            style: const TextStyle(
                                              color: Color(0xFF666666),
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ),
                                      ..._headers.map((h) {
                                        final cellKey = '${rowIdx}_$h';
                                        _focusNodes.putIfAbsent(
                                          cellKey,
                                          () => FocusNode(),
                                        );
                                        _cellKeys.putIfAbsent(
                                          cellKey,
                                          () => GlobalKey(),
                                        );
                                        _cellControllers.putIfAbsent(
                                          cellKey,
                                          () => TextEditingController(
                                            text: _rows[rowIdx][h] ?? '',
                                          ),
                                        );

                                        final bool isEditing =
                                            _editingCellKey == cellKey;
                                        final String cellValue =
                                            _rows[rowIdx][h] ??
                                            ''; // Null-Safe Fallback

                                        return GestureDetector(
                                          key: ValueKey('cell_${rowIdx}_$h'),
                                          behavior: HitTestBehavior.opaque,
                                          onLongPress: () {
                                            setState(
                                              () => _editingCellKey = cellKey,
                                            );
                                            FocusScope.of(context).requestFocus(
                                              _focusNodes[cellKey],
                                            );
                                            _cellControllers[cellKey]?.text =
                                                _rows[rowIdx][h] ?? '';
                                            final cellContext =
                                                _cellKeys[cellKey]
                                                    ?.currentContext;
                                            if (cellContext != null) {
                                              Scrollable.ensureVisible(
                                                cellContext,
                                                duration: const Duration(
                                                  milliseconds: 300,
                                                ),
                                                alignment: 0.5,
                                              );
                                            }
                                          },
                                          child: Container(
                                            width: columnWidth,
                                            constraints: const BoxConstraints(
                                              minHeight: 45,
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: isEditing
                                                  ? const Color(0xFFE8F0FE)
                                                  : Colors.white,
                                              border: const Border(
                                                right: BorderSide(
                                                  color: Color(0xFFE0E0E0),
                                                  width: 0.5,
                                                ),
                                                bottom: BorderSide(
                                                  color: Color(0xFFE0E0E0),
                                                  width: 0.5,
                                                ),
                                              ),
                                            ),
                                            child:
                                                isEditing || cellValue.isEmpty
                                                ? TextFormField(
                                                    key: ValueKey(
                                                      'input_${rowIdx}_$h',
                                                    ),
                                                    controller:
                                                        _cellControllers[cellKey],
                                                    focusNode:
                                                        _focusNodes[cellKey],
                                                    cursorColor:
                                                        Colors.blueAccent,
                                                    maxLines: null, // Auto-Wrap
                                                    keyboardType:
                                                        TextInputType.multiline,
                                                    style: const TextStyle(
                                                      color: Color(0xFF333333),
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.normal,
                                                    ),
                                                    decoration:
                                                        const InputDecoration(
                                                          border:
                                                              InputBorder.none,
                                                          contentPadding:
                                                              EdgeInsets.symmetric(
                                                                horizontal: 8,
                                                              ),
                                                        ),
                                                    onChanged: (val) {
                                                      _rows[rowIdx][h] = val;
                                                      _triggerAutoSave();
                                                    },
                                                    onFieldSubmitted: (_) =>
                                                        setState(
                                                          () =>
                                                              _editingCellKey =
                                                                  null,
                                                        ),
                                                  )
                                                : Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 8,
                                                        ),
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child: Text(
                                                      cellValue,
                                                      style: const TextStyle(
                                                        color: Color(
                                                          0xFF333333,
                                                        ),
                                                        fontSize: 13,
                                                      ),
                                                      softWrap: true,
                                                      overflow:
                                                          TextOverflow.visible,
                                                    ),
                                                  ),
                                          ),
                                        );
                                      }),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _clearMetadata() {
    for (var node in _focusNodes.values) {
      node.dispose();
    }
    for (var controller in _cellControllers.values) {
      controller.dispose();
    }
    _focusNodes.clear();
    _cellControllers.clear();
    _cellKeys.clear();
  }

  void _showColumnOptions(int idx, String h) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'COLUMN OPTIONS',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: Colors.grey,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(
                  Icons.edit_outlined,
                  color: Colors.blueAccent,
                ),
                title: const Text('Rename Column'),
                onTap: () {
                  Navigator.pop(context);
                  _renameColumn(idx);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.keyboard_arrow_left,
                  color: Colors.blueAccent,
                ),
                title: const Text('Insert Column Left'),
                onTap: () {
                  Navigator.pop(context);
                  _addColumn(at: idx);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.keyboard_arrow_right,
                  color: Colors.blueAccent,
                ),
                title: const Text('Insert Column Right'),
                onTap: () {
                  Navigator.pop(context);
                  _addColumn(at: idx + 1);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.swap_horiz,
                  color: Colors.orangeAccent,
                ),
                title: const Text('Shift Column (Move Left)'),
                enabled: idx > 0,
                onTap: () {
                  Navigator.pop(context);
                  _shiftColumn(idx, true);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.swap_horiz,
                  color: Colors.orangeAccent,
                ),
                title: const Text('Shift Column (Move Right)'),
                enabled: idx < _headers.length - 1,
                onTap: () {
                  Navigator.pop(context);
                  _shiftColumn(idx, false);
                },
              ),

              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Delete Column',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                enabled: (h != 'Item' && h != 'Rate'),
                onTap: () {
                  Navigator.pop(context);
                  _confirmDeletion(
                    title: 'Delete Column: $h?',
                    content:
                        'This will permanently remove this column and all its associated data.',
                    onConfirm: () {
                      setState(() {
                        _headers.removeAt(idx);
                        for (var row in _rows) {
                          row.remove(h);
                        }
                        _clearMetadata();
                      });
                      _saveNotes();
                    },
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _renameColumn(int idx) {
    final controller = TextEditingController(text: _headers[idx]);
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rename Column'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'New Column Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final newName = controller.text.trim();
              if (newName.isNotEmpty) {
                setState(() {
                  final String oldName = _headers[idx];
                  _headers[idx] = newName;
                  // Update row keys to match new header name
                  for (var row in _rows) {
                    if (row.containsKey(oldName)) {
                      row[newName] = row[oldName]!;
                      row.remove(oldName);
                    }
                  }
                  _clearMetadata();
                });
                Navigator.pop(context);
                _saveNotes();
              }
            },
            child: const Text('Rename'),
          ),
        ],
      ),
    );
  }

  void _showRowOptions(int rowIdx) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  'ROW OPTIONS',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: Colors.grey,
                    letterSpacing: 1.2,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(
                  Icons.add_to_home_screen_outlined,
                  color: Colors.green,
                ),
                title: const Text('Insert Row Above'),
                onTap: () {
                  Navigator.pop(context);
                  _addRow(at: rowIdx);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.add_to_home_screen_outlined,
                  color: Colors.blueAccent,
                ),
                title: const Text('Insert Row Below'),
                onTap: () {
                  Navigator.pop(context);
                  _addRow(at: rowIdx + 1);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Delete Row',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  _confirmDeletion(
                    title: 'Delete Row?',
                    content:
                        'Are you sure you want to delete Row ${rowIdx + 1}? This action cannot be undone.',
                    onConfirm: () {
                      setState(() {
                        if (rowIdx < _rows.length) {
                          _rows.removeAt(rowIdx);
                          _clearMetadata();
                        }
                      });
                      _saveNotes();
                    },
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _shiftColumn(int fromIdx, bool left) {
    setState(() {
      final int toIdx = left ? fromIdx - 1 : fromIdx + 1;
      if (toIdx >= 0 && toIdx < _headers.length) {
        final String header = _headers.removeAt(fromIdx);
        _headers.insert(toIdx, header);
        _clearMetadata();
      }
    });
    _saveNotes();
  }

  void _confirmDeletion({
    required String title,
    required String content,
    String cancelLabel = 'Cancel',
    required VoidCallback onConfirm,
  }) {
    showDialog(
      context: context,
      barrierColor: Colors.black54,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        title: Text(
          title,
          style: const TextStyle(
            color: Color(0xFF333333),
            fontWeight: FontWeight.bold,
          ),
        ),
        content: Text(
          content,
          style: const TextStyle(color: Color(0xFF666666)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              cancelLabel,
              style: const TextStyle(color: Colors.grey),
            ),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              onConfirm();
            },
            child: const Text(
              'Delete',
              style: TextStyle(
                color: Colors.redAccent,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWordView() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      padding: const EdgeInsets.fromLTRB(
        24,
        24,
        24,
        AdaptiveLayout.kBottomPadding,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Basic Formatting Bar
          if (!_isFocusMode)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              height: 40,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE0E0E0), width: 0.5),
              ),
              child: Row(
                children: [
                  _formatButton(Icons.format_bold, Colors.black87, () {}),
                  _formatButton(Icons.format_list_bulleted, Colors.black87, () {
                    final text = _wordController.text;
                    final selection = _wordController.selection;
                    final newText = text.replaceRange(
                      selection.start,
                      selection.end,
                      '\n• ',
                    );
                    _wordController.text = newText;
                    _triggerAutoSave();
                  }),
                  _formatButton(Icons.check_box_outlined, Colors.black87, () {
                    final text = _wordController.text;
                    final selection = _wordController.selection;
                    final newText = text.replaceRange(
                      selection.start,
                      selection.end,
                      '\n[ ] ',
                    );
                    _wordController.text = newText;
                    _triggerAutoSave();
                  }),
                  const Spacer(),
                  const Text(
                    'DOCUMENT MODE',
                    style: TextStyle(
                      color: Color(0xFF5F6368),
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _wordController,
            maxLines: null,
            cursorColor: Colors.blueAccent,
            cursorWidth: 1.5,
            style: const TextStyle(
              color: Color(0xFF202124),
              fontSize: 16,
              height: 1.6,
              fontFamily: 'Inter',
            ),
            decoration: InputDecoration(
              hintText: 'Start typing...',
              hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 16),
              border: InputBorder.none,
            ),
            onChanged: (val) => _triggerAutoSave(),
          ),
        ],
      ),
    );
  }

  Widget _formatButton(IconData icon, Color color, VoidCallback onTap) {
    return IconButton(
      icon: Icon(icon, color: color, size: 20),
      onPressed: onTap,
      visualDensity: VisualDensity.compact,
    );
  }
}
