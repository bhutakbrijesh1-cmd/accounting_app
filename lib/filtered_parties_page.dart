import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:typed_data';
import 'package:digital_accounts/marquee_widget.dart';
import 'package:digital_accounts/party_details_page.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:digital_accounts/database_helper.dart';
import 'utils/adaptive_layout.dart';
import 'number_formatting.dart';

class FilteredPartiesPage extends StatefulWidget {
  final String title;
  final String type;
  const FilteredPartiesPage({super.key, required this.title, required this.type});

  @override
  State<FilteredPartiesPage> createState() => _FilteredPartiesPageState();
}

class _FilteredPartiesPageState extends State<FilteredPartiesPage> {
  late Stream<List<Map<String, dynamic>>> _stream;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  
  bool _isSelectionMode = false;
  final Set<int> _selectedIds = {};
  final Set<int> _pendingDeletions = {};
  final Map<int, Timer> _deleteTimers = {};
  List<Map<String, dynamic>> _allFilteredCurrent = [];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    _stream = DatabaseHelper.instance.getPartiesWithBalanceStream().map((parties) {
      if (widget.type == 'debtors') {
        return parties.where((p) => (p['balance'] ?? 0.0) > 0).toList();
      } else if (widget.type == 'creditors') {
        return parties.where((p) => (p['balance'] ?? 0.0) < 0).toList();
      }
      return parties;
    });
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text.trim().toUpperCase();
      });
    });
  }

  void _openPdfPreview(List<Map<String, dynamic>> parties) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PdfViewerPage(parties: parties, title: widget.title),
      ),
    );
  }

  @override
  void dispose() {
    for (final timer in _deleteTimers.values) {
      timer.cancel();
    }
    _searchController.dispose();
    super.dispose();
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
        final db = await DatabaseHelper.instance.database;
        final parties = await db.query('parties', where: 'id = ?', whereArgs: [id]);
        if (parties.isNotEmpty) {
           await DatabaseHelper.instance.addToBin(
             itemType: 'deleted_party',
             description: 'Deleted party ${parties.first['name']}',
             partyName: parties.first['name'] as String?,
             oldData: parties.first,
           );
        }
      } catch (e) {
        debugPrint('Error backing up party: $e');
      }

      await DatabaseHelper.instance.deleteParty(id);
      if (mounted) {
        setState(() {
          _pendingDeletions.remove(id);
          _deleteTimers.remove(id);
        });
      }
    });
  }

  void _deleteMultiple(Set<int> ids) {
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
              colors: [Color(0xFF0A192F), Color(0xFF1E3A8A)],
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

  void _enterSelectionMode(int id) {
    setState(() {
      _isSelectionMode = true;
      _selectedIds.clear();
      _selectedIds.add(id);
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
        if (_selectedIds.isEmpty) _isSelectionMode = false;
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _toggleSelectAll() {
    setState(() {
      final allIds = _allFilteredCurrent.map((p) => p['id'] as int).toSet();
      if (_selectedIds.containsAll(allIds)) {
        _selectedIds.clear();
        _isSelectionMode = false;
      } else {
        _selectedIds.addAll(allIds);
        _isSelectionMode = true;
      }
    });
  }

  void _deleteSelectedAction() {
    final ids = Set<int>.from(_selectedIds);
    _exitSelectionMode();
    _deleteMultiple(ids);
  }

  PreferredSizeWidget _buildAppBar() {
    if (_isSelectionMode) {
      return AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, color: Colors.white),
          onPressed: _exitSelectionMode,
        ),
        title: Text('SELECTED: ${_selectedIds.length}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, letterSpacing: 1)),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: TextButton.icon(
              onPressed: _toggleSelectAll,
              icon: Icon(
                _selectedIds.containsAll(_allFilteredCurrent.map((e) => e['id'] as int)) ? Icons.deselect_rounded : Icons.select_all_rounded,
                color: Colors.white,
                size: 20,
              ),
              label: Text(
                _selectedIds.containsAll(_allFilteredCurrent.map((e) => e['id'] as int)) ? 'DESELECT' : 'SELECT ALL',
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
            onPressed: _deleteSelectedAction,
          ),
          const SizedBox(width: 8),
        ],
      );
    }
    return AppBar(
      title: Text(widget.title.toUpperCase(),
        style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: 2.0, fontSize: 18),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
           return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        final rawFiltered = snapshot.data ?? [];
        final allFiltered = rawFiltered.where((p) => !_pendingDeletions.contains(p['id'])).toList();
        
        final displayParties = _searchQuery.isEmpty
            ? allFiltered
            : allFiltered.where((p) => p['name'].toString().toUpperCase().contains(_searchQuery)).toList();
        
        _allFilteredCurrent = displayParties;

    return Scaffold(
      backgroundColor: const Color(0xFFF8F9FE),
      appBar: _buildAppBar(),
      body: SafeArea(
        left: false,
        right: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: _buildSearchBar(),
            ),
            Expanded(
              child: _buildPartiesList(displayParties),
            ),
          ],
        ),
      ),
      floatingActionButton: _isSelectionMode ? null : FloatingActionButton.extended(
        onPressed: () => _openPdfPreview(displayParties),
        label: const Text('Export PDF', style: TextStyle(fontWeight: FontWeight.bold)),
        icon: const Icon(Icons.picture_as_pdf_rounded),
        backgroundColor: const Color(0xFF1E3A8A),
        foregroundColor: Colors.white,
      ),
    );
      },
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
        controller: _searchController,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        decoration: InputDecoration(
          hintText: 'Search in results...',
          hintStyle: TextStyle(color: Colors.grey.withValues(alpha: 0.5), fontWeight: FontWeight.normal),
          prefixIcon: const Icon(Icons.search_rounded, color: Color(0xFF1A237E)),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        ),
        textCapitalization: TextCapitalization.characters,
      ),
    );
  }

  Widget _buildPartiesList(List<Map<String, dynamic>> parties) {
    if (parties.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.search_off_rounded, size: 64, color: Colors.grey.shade400),
            const SizedBox(height: 16),
            Text('No parties found matching criteria.', style: TextStyle(color: Colors.grey.shade600, fontSize: 16)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: AdaptiveLayout.getAdaptivePadding(context, portraitH: 16, landscapeH: 8, portraitV: 8, landscapeV: 8, bottomBreath: AdaptiveLayout.kBottomPadding),
      itemCount: parties.length,
      itemBuilder: (context, index) {
        final party = parties[index];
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
              color: isSelected ? const Color(0xFF1E3A8A).withValues(alpha: 0.5) : Colors.transparent, 
              width: 1.5
            ),
            boxShadow: [
              BoxShadow(
                color: isSelected ? const Color(0xFF1E3A8A).withValues(alpha: 0.05) : Colors.black.withValues(alpha: 0.02),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () async {
                if (_isSelectionMode) {
                  _toggleSelection(id);
                } else {
                  final result = await Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => PartyDetailsPage(partyName: party['name'])),
                  );
                  if (result == true && mounted) {
                    setState(() {
                       // Force stream rebuild or just set state to trigger update if stream is auto-updating
                       // Since stream is from DB, simple setState might not trigger re-fetch if not listening
                       // But the stream is a subscription to DB changes usually.
                       // Let's check init state.
                       // It listens to 'getPartiesWithBalanceStream'.
                    });
                  }
                }
              },
              onLongPress: () {
                if (!_isSelectionMode) {
                  _enterSelectionMode(id);
                } else {
                  _toggleSelection(id);
                }
              },
              child: Padding(
                padding: AdaptiveLayout.getAdaptivePadding(context, portraitH: 16, landscapeH: 8, portraitV: 16, landscapeV: 16),
                child: Row(
                  children: [
                    if (_isSelectionMode)
                      Padding(
                        padding: const EdgeInsets.only(right: 12.0),
                        child: Icon(
                          isSelected ? Icons.check_circle_rounded : Icons.circle_outlined,
                          color: isSelected ? const Color(0xFF1E3A8A) : Colors.grey,
                          size: 24,
                        ),
                      ),
                    Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            isSelected ? const Color(0xFF1E3A8A) : const Color(0xFF1B263B).withValues(alpha: 0.1),
                            isSelected ? const Color(0xFF0D1B2A) : const Color(0xFF0D1B2A).withValues(alpha: 0.05),
                          ],
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          (party['name'] as String)[0].toUpperCase(),
                          style: TextStyle(
                            color: isSelected ? Colors.white : const Color(0xFF1E3A8A),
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
                          ),
                          const SizedBox(height: 4),
                          MarqueeWidget(
                            child: Text(
                              'BALANCE: ₹${formatAmountDisplay(amount.abs())}',
                              style: TextStyle(
                                color: Colors.grey.shade600,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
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
}

class PdfViewerPage extends StatefulWidget {
  final List<Map<String, dynamic>> parties;
  final String title;
  const PdfViewerPage({super.key, required this.parties, required this.title});

  @override
  State<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends State<PdfViewerPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.title} PDF'),
        backgroundColor: const Color(0xFF1E3A8A),
        foregroundColor: Colors.white,
      ),
      body: PdfPreview(
        build: (format) => _generatePdf(format, widget.parties, widget.title),
      ),
    );
  }

  Future<Uint8List> _generatePdf(PdfPageFormat format, List<Map<String, dynamic>> parties, String title) async {
    final pdf = pw.Document();

    final totalToCollect = parties.where((p) => (p['balance'] ?? 0) > 0).fold(0.0, (sum, p) => sum + p['balance']);
    final totalToPay = parties.where((p) => (p['balance'] ?? 0) < 0).fold(0.0, (sum, p) => sum + p['balance']).abs();

    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(title.toUpperCase(), style: pw.TextStyle(fontSize: 24, fontWeight: pw.FontWeight.bold)),
                pw.Text(DateFormat('dd MMM yyyy').format(DateTime.now())),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
            children: [
              pw.Column(
                children: [
                  pw.Text('TO COLLECT', style: pw.TextStyle(fontSize: 10, color: PdfColors.grey)),
                  pw.Text('₹${formatAmountDisplay(totalToCollect)}', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.green)),
                ],
              ),
              pw.Column(
                children: [
                  pw.Text('TO PAY', style: pw.TextStyle(fontSize: 10, color: PdfColors.grey)),
                  pw.Text('₹${formatAmountDisplay(totalToPay)}', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.red)),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 20),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold, color: PdfColors.white),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey),
            cellAlignment: pw.Alignment.centerLeft,
            headerAlignment: pw.Alignment.centerLeft,
            headers: ['S.NO', 'PARTY NAME', 'BALANCE', 'TYPE'],
            data: List<List<String>>.generate(parties.length, (index) {
              final p = parties[index];
              final balance = (p['balance'] as num?)?.toDouble() ?? 0.0;
              return [
                (index + 1).toString(),
                p['name'].toString().toUpperCase(),
                '₹${formatAmountDisplay(balance.abs())}',
                balance >= 0 ? 'COLLECT' : 'PAY',
              ];
            }),
          ),
        ],
      ),
    );

    return pdf.save();
  }
}
