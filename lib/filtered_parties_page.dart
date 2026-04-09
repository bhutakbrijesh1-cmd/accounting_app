import 'dart:async';
import 'package:digital_accounts/utils/type_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_accounts/marquee_widget.dart';
import 'package:digital_accounts/party_details_page.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/services/cloud_sync_service.dart';
import 'package:digital_accounts/services/permission_service.dart';
import 'number_formatting.dart';
import 'global_refresh_notifier.dart';
import 'utils/adaptive_layout.dart';

class FilteredPartiesPage extends StatefulWidget {
  final String title;
  final String type;
  const FilteredPartiesPage({
    super.key,
    required this.title,
    required this.type,
  });

  @override
  State<FilteredPartiesPage> createState() => _FilteredPartiesPageState();
}

class _FilteredPartiesPageState extends State<FilteredPartiesPage> {
  final ScrollController _scrollController = ScrollController();
  int _page = 0;
  final int _pageSize = 100;
  bool _hasMore = true;
  bool _isDataLoading = false;
  List<Map<String, dynamic>> _allParties = [];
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
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );

    _refreshParties(reset: true);

    _scrollController.addListener(() {
      if (_scrollController.position.pixels >=
          _scrollController.position.maxScrollExtent - 200) {
        if (!_isDataLoading && _hasMore) {
          _refreshParties(reset: false);
        }
      }
    });

    _searchController.addListener(_onSearchChanged);
    GlobalRefreshNotifier.instance.addListener(_onGlobalRefresh);
  }

  void _onGlobalRefresh() {
    if (mounted) {
      _refreshParties(reset: true);
    }
  }

  Timer? _searchDebounce;
  void _onSearchChanged() {
    if (_searchDebounce?.isActive ?? false) _searchDebounce!.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 500), () {
      if (mounted) {
        _searchQuery = _searchController.text.trim().toUpperCase();
        _refreshParties(reset: true);
      }
    });
  }

  Future<void> _refreshParties({bool reset = true}) async {
    if (_isDataLoading) return;

    if (reset) {
      _page = 0;
      _hasMore = true;
      _allParties = [];
    }

    if (mounted) setState(() => _isDataLoading = true);

    try {
      final List<Map<String, dynamic>> allFetched = await DatabaseHelper
          .instance
          .getPartiesWithBalance();
      Iterable<Map<String, dynamic>> filtered = allFetched;

      if (widget.type.toLowerCase() == 'debtors') {
        filtered = filtered.where((p) => TypeUtils.tD(p['balance']) > 0);
      } else if (widget.type.toLowerCase() == 'creditors') {
        filtered = filtered.where((p) => TypeUtils.tD(p['balance']) < 0);
      }

      if (_searchQuery.isNotEmpty) {
        filtered = filtered.where(
          (p) => p['name'].toString().toUpperCase().contains(_searchQuery),
        );
      }

      final list = filtered.toList();
      final startIndex = _page * _pageSize;
      List<Map<String, dynamic>> fetched = [];
      if (startIndex < list.length) {
        int endIndex = startIndex + _pageSize;
        if (endIndex > list.length) endIndex = list.length;
        fetched = list.sublist(startIndex, endIndex);
      }

      if (mounted) {
        setState(() {
          _allParties.addAll(fetched);
          _hasMore = fetched.length == _pageSize;
          _page++;
          _isDataLoading = false;
        });
      }
    } catch (e) {
      debugPrint('Error fetching filtered parties: $e');
      if (mounted) setState(() => _isDataLoading = false);
    }
  }

  void _openPdfPreview(List<Map<String, dynamic>> parties) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => PdfViewerPage(
          parties: parties,
          title: widget.title,
          type: widget.type,
        ),
      ),
    );
  }

  @override
  void dispose() {
    for (final timer in _deleteTimers.values) {
      timer.cancel();
    }
    _searchController.dispose();
    _scrollController.dispose();
    _searchDebounce?.cancel();
    GlobalRefreshNotifier.instance.removeListener(_onGlobalRefresh);
    super.dispose();
  }

  void _deleteParty(int id, {bool showSnackBar = true}) {
    if (!PermissionService.canDeleteData) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Permission Denied: You cannot delete parties.'),
        ),
      );
      return;
    }
    setState(() {
      _pendingDeletions.add(id);
    });

    if (showSnackBar) {
      _showUndoSnackBar({id});
    }

    _deleteTimers[id] = Timer(const Duration(seconds: 1), () async {
      try {
        await DatabaseHelper.instance.deleteParty(id);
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
        title: Text(
          'SELECTED: ${_selectedIds.length}',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            letterSpacing: 1,
          ),
        ),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8.0),
            child: TextButton.icon(
              onPressed: _toggleSelectAll,
              icon: Icon(
                _selectedIds.containsAll(
                      _allFilteredCurrent.map((e) => e['id'] as int),
                    )
                    ? Icons.deselect_rounded
                    : Icons.select_all_rounded,
                color: Colors.white,
                size: 20,
              ),
              label: Text(
                _selectedIds.containsAll(
                      _allFilteredCurrent.map((e) => e['id'] as int),
                    )
                    ? 'DESELECT'
                    : 'SELECT ALL',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
              style: TextButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.1),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ),
          if (PermissionService.canDeleteData)
            IconButton(
              icon: const Icon(
                Icons.delete_sweep_rounded,
                color: Colors.redAccent,
              ),
              onPressed: _deleteSelectedAction,
            ),
          const SizedBox(width: 8),
        ],
      );
    }
    return AppBar(
      title: Text(
        widget.title.toUpperCase(),
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 2.0,
          fontSize: 18,
        ),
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
    final displayParties = _allParties
        .where((p) => !_pendingDeletions.contains(p['id']))
        .toList();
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
              child: Stack(
                children: [
                  _buildPartiesList(displayParties),
                  if (_isDataLoading && _allParties.isEmpty)
                    const Center(child: CircularProgressIndicator()),
                ],
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: (_isSelectionMode || PermissionService.isReadOnly)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openPdfPreview(displayParties),
              label: const Text(
                'View PDF Report',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              icon: const Icon(Icons.visibility_rounded),
              backgroundColor: const Color(0xFF1E3A8A),
              foregroundColor: Colors.white,
            ),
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
          hintStyle: TextStyle(
            color: Colors.grey.withValues(alpha: 0.5),
            fontWeight: FontWeight.normal,
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: Color(0xFF1A237E),
          ),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 15,
          ),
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
            Icon(
              Icons.search_off_rounded,
              size: 64,
              color: Colors.grey.shade400,
            ),
            const SizedBox(height: 16),
            Text(
              'No parties found matching criteria.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 16),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: _scrollController,
      padding: AdaptiveLayout.getAdaptivePadding(
        context,
        portraitH: 16,
        landscapeH: 8,
        portraitV: 8,
        landscapeV: 8,
        bottomBreath: AdaptiveLayout.kBottomPadding,
      ),
      itemCount: parties.length + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == parties.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 32.0),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final party = parties[index];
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
                  ? const Color(0xFF1E3A8A).withValues(alpha: 0.5)
                  : Colors.transparent,
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: isSelected
                    ? const Color(0xFF1E3A8A).withValues(alpha: 0.05)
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
              onTap: () async {
                if (_isSelectionMode) {
                  _toggleSelection(id);
                } else {
                  final result = await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) =>
                          PartyDetailsPage(partyName: party['name']),
                    ),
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
                padding: AdaptiveLayout.getAdaptivePadding(
                  context,
                  portraitH: 16,
                  landscapeH: 8,
                  portraitV: 16,
                  landscapeV: 16,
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
                              ? const Color(0xFF1E3A8A)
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
                                ? const Color(0xFF1E3A8A)
                                : const Color(
                                    0xFF1B263B,
                                  ).withValues(alpha: 0.1),
                            isSelected
                                ? const Color(0xFF0D1B2A)
                                : const Color(
                                    0xFF0D1B2A,
                                  ).withValues(alpha: 0.05),
                          ],
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: Text(
                          (party['name'] as String)[0].toUpperCase(),
                          style: TextStyle(
                            color: isSelected
                                ? Colors.white
                                : const Color(0xFF1E3A8A),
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
}

class PdfViewerPage extends StatefulWidget {
  final List<Map<String, dynamic>> parties;
  final String title;
  final String type;
  const PdfViewerPage({
    super.key,
    required this.parties,
    required this.title,
    required this.type,
  });

  @override
  State<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends State<PdfViewerPage> {
  PdfPageFormat _currentFormat = PdfPageFormat.a4;

  Future<void> _sharePdf(BuildContext context) async {
    try {
      final pdfBytes = await _generatePdf(
        _currentFormat,
        widget.parties,
        widget.title,
        widget.type,
      );
      await Printing.sharePdf(
        bytes: pdfBytes,
        filename:
            '${widget.title}_Report_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error generating PDF: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _printPdf(BuildContext context) async {
    try {
      final pdfBytes = await _generatePdf(
        _currentFormat,
        widget.parties,
        widget.title,
        widget.type,
      );
      await Printing.layoutPdf(
        onLayout: (PdfPageFormat format) async => pdfBytes,
        name: '${widget.title}_Report',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error printing PDF: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: Text(
          '${widget.title.toUpperCase()} PDF',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
            fontSize: 18,
            shadows: [
              Shadow(
                color: Colors.black45,
                blurRadius: 4,
                offset: Offset(0, 2),
              ),
            ],
          ),
        ),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color(0xFF0A192F), // Deep Navy
                Color(0xFF1A237E), // Royal Blue
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
        ),
        backgroundColor: const Color(0xFF0A192F),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.white,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_vert_rounded, color: Colors.white),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (value) async {
              if (value == 'share') {
                await _sharePdf(context);
              } else if (value == 'print') {
                await _printPdf(context);
              }
            },
            itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
              const PopupMenuItem<String>(
                value: 'share',
                child: Row(
                  children: [
                    Icon(Icons.share_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text(
                      'Share Full PDF',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const PopupMenuItem<String>(
                value: 'print',
                child: Row(
                  children: [
                    Icon(Icons.print_rounded, color: Colors.black87, size: 20),
                    SizedBox(width: 12),
                    Text(
                      'Print Full PDF',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Container(
        color: const Color(0xFFF1F5F9),
        child: Theme(
          data: Theme.of(context).copyWith(
            appBarTheme: const AppBarTheme(toolbarHeight: 20),
            bottomAppBarTheme: const BottomAppBarThemeData(
              height: 20,
              padding: EdgeInsets.zero,
            ),
            navigationBarTheme: NavigationBarThemeData(
              height: 20,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
              iconTheme: WidgetStateProperty.all(const IconThemeData(size: 14)),
            ),
            visualDensity: const VisualDensity(horizontal: -4, vertical: -4),
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            iconTheme: const IconThemeData(size: 14),
            textTheme: const TextTheme(
              labelLarge: TextStyle(fontSize: 10),
              bodyMedium: TextStyle(fontSize: 10),
            ),
          ),
          child: PdfPreview(
            build: (format) =>
                _generatePdf(format, widget.parties, widget.title, widget.type),
            canDebug: false,
            allowPrinting: false,
            allowSharing: false,
            canChangeOrientation: false,
            initialPageFormat: PdfPageFormat.a4,
            onPageFormatChanged: (format) {
              setState(() {
                _currentFormat = format;
              });
            },
            pageFormats: const {'A4': PdfPageFormat.a4, 'A5': PdfPageFormat.a5},
            pdfFileName:
                '${widget.title}_Report_${DateFormat('ddMMyyyy').format(DateTime.now())}.pdf',
            loadingWidget: const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Color(0xFF1A237E)),
                  SizedBox(height: 16),
                  Text(
                    'Generating Preview...',
                    style: TextStyle(
                      color: Color(0xFF0A192F),
                      fontWeight: FontWeight.bold,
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

  Future<Uint8List> _generatePdf(
    PdfPageFormat format,
    List<Map<String, dynamic>> parties,
    String title,
    String type,
  ) async {
    final pdf = pw.Document();

    // Determine the last 7 days
    final now = DateTime.now();
    final List<DateTime> days = List.generate(
      7,
      (i) => DateTime(now.year, now.month, now.day).subtract(Duration(days: i)),
    );

    // Fetch transaction data for these parties for the last 7 days
    final List<int> partyIds = parties.map((p) => p['id'] as int).toList();
    final Map<int, Map<String, double>> partyDailySums = {};

    if (partyIds.isNotEmpty) {
      final db = await DatabaseHelper.instance.database;
      final placeholders = partyIds.map((_) => '?').join(',');

      // We take a slightly wider window to avoid missing transactions due to timezones or late entries
      final tenDaysAgo = now
          .subtract(const Duration(days: 10))
          .toIso8601String();

      final results = await db.query(
        'transactions',
        where: 'party_id IN ($placeholders) AND date >= ?',
        whereArgs: [...partyIds, tenDaysAgo],
      );

      final List<String> dayKeys = days
          .map((d) => DateFormat('yyyy-MM-dd').format(d))
          .toList();

      for (var row in results) {
        final pid = row['party_id'] as int;
        final dateStr = row['date'] as String?;
        if (dateStr == null) continue;

        DateTime? txDate;
        try {
          txDate = DateTime.parse(dateStr);
        } catch (_) {
          // Handle dd-MM-yyyy if exists
          try {
            txDate = DateFormat('dd-MM-yyyy').parse(dateStr);
          } catch (_) {}
        }

        if (txDate != null) {
          final txKey = DateFormat('yyyy-MM-dd').format(txDate);
          if (dayKeys.contains(txKey)) {
            double amount = 0.0;
            if (type == 'debtors') {
              // Debtors -> show credit (payments they made)
              amount = TypeUtils.tD(row['credit']);
            } else {
              // Creditors -> show total_debit (payments we made)
              amount = TypeUtils.tD(row['total_debit']);
            }

            if (amount != 0) {
              partyDailySums[pid] ??= {};
              partyDailySums[pid]![txKey] =
                  (partyDailySums[pid]![txKey] ?? 0) + amount;
            }
          }
        }
      }
    }

    final totalToCollect = parties
        .where((p) => (p['balance'] ?? 0) > 0)
        .fold(0.0, (sum, p) => sum + p['balance']);
    final totalToPay = parties
        .where((p) => (p['balance'] ?? 0) < 0)
        .fold(0.0, (sum, p) => sum + p['balance'])
        .abs();

    final headers = ['PARTY NAME', 'BALANCE'];
    final List<String> dayLabels = [
      'TODAY',
      'YESTERDAY',
      '3RD DAY',
      '4TH DAY',
      '5TH DAY',
      '6TH DAY',
      '7TH DAY',
    ];
    for (int i = 0; i < 7; i++) {
      headers.add('${dayLabels[i]}\n(${DateFormat('dd/MM').format(days[i])})');
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: format,
        build: (context) => [
          pw.Header(
            level: 0,
            child: pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  title.toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 20,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  DateFormat('dd MMM yyyy').format(DateTime.now()),
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceAround,
            children: [
              pw.Column(
                children: [
                  pw.Text(
                    'TO COLLECT',
                    style: const pw.TextStyle(
                      fontSize: 8,
                      color: PdfColors.grey,
                    ),
                  ),
                  pw.Text(
                    'Rs. ${formatAmountDisplay(totalToCollect)}',
                    style: pw.TextStyle(
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.green,
                    ),
                  ),
                ],
              ),
              pw.Column(
                children: [
                  pw.Text(
                    'TO PAY',
                    style: const pw.TextStyle(
                      fontSize: 8,
                      color: PdfColors.grey,
                    ),
                  ),
                  pw.Text(
                    'Rs. ${formatAmountDisplay(totalToPay)}',
                    style: pw.TextStyle(
                      fontSize: 14,
                      fontWeight: pw.FontWeight.bold,
                      color: PdfColors.red,
                    ),
                  ),
                ],
              ),
            ],
          ),
          pw.SizedBox(height: 20),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
              fontSize: 8,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.blueGrey),
            cellAlignment: pw.Alignment.centerLeft,
            headerAlignment: pw.Alignment.center,
            headers: headers,
            data: List<List<String>>.generate(parties.length, (index) {
              final p = parties[index];
              final pid = p['id'] as int;
              final balance = TypeUtils.tD(p['balance']);

              final List<String> row = [
                p['name'].toString().toUpperCase(),
                formatAmountDisplay(balance.abs()),
              ];

              for (int i = 0; i < 7; i++) {
                final dayKey = DateFormat('yyyy-MM-dd').format(days[i]);
                final dayVal = partyDailySums[pid]?[dayKey] ?? 0.0;
                row.add(dayVal == 0 ? '' : formatAmountDisplay(dayVal));
              }

              return row;
            }),
          ),
        ],
      ),
    );

    return pdf.save();
  }
}
