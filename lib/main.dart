import 'package:flutter/material.dart';
import 'package:flutter_speed_dial/flutter_speed_dial.dart';
import 'add_transaction_page.dart';
import 'database_helper.dart';
import 'party_details_page.dart';
import 'excel_import_page.dart';
import 'notifications_page.dart'; // Import the new notifications page

enum SortOption { az, za, newest, oldest }

void main() {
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
        primarySwatch: Colors.indigo,
        scaffoldBackgroundColor: const Color(0xFFF5F5F5),
      ),
      home: const DashboardPage(),
    );
  }
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final dbHelper = DatabaseHelper.instance;
  late Future<List<Map<String, dynamic>>> _partiesFuture;
  final _searchController = TextEditingController();
  String _searchQuery = '';
  SortOption _sortOption = SortOption.newest;

  @override
  void initState() {
    super.initState();
    _refreshParties();
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text;
      });
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _refreshParties() {
    setState(() {
      _partiesFuture = dbHelper.getPartiesWithBalance();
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
              child: const Text('Cancel')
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
      await dbHelper.updatePartyName(party['id'], newName);
      _refreshParties();
    }
  }

  void _showPartyOptions(Map<String, dynamic> party) {
    showModalBottomSheet(context: context, builder: (context) {
      return Wrap(
        children: <Widget>[
          ListTile(
            leading: const Icon(Icons.edit),
            title: const Text('Edit Name'),
            onTap: () {
              Navigator.pop(context);
              _showEditPartyDialog(party);
            },
          ),
          ListTile(
            leading: const Icon(Icons.money_off),
            title: const Text('Nill Balance'),
            onTap: () async {
              Navigator.pop(context);
              await dbHelper.nillPartyBalance(party['id']);
              _refreshParties();
            },
          ),
          ListTile(
            leading: const Icon(Icons.delete_forever, color: Colors.red),
            title: const Text('Delete Sheet', style: TextStyle(color: Colors.red)),
            onTap: () async {
              Navigator.pop(context);
              bool? confirmDelete = await showDialog(
                context: context,
                builder: (BuildContext context) => AlertDialog(
                  title: const Text('Confirm Delete'),
                  content: Text('Are you sure you want to delete "${party['name']}"? This cannot be undone.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                    TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
                  ],
                ),
              );
              if (confirmDelete == true) {
                await dbHelper.deleteParty(party['id']);
                _refreshParties();
              }
            },
          ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Dashboard', style: TextStyle(fontWeight: FontWeight.bold)),
        centerTitle: true,
        backgroundColor: Colors.white,
        elevation: 1,
        foregroundColor: Colors.black,
        actions: [
          IconButton(
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (context) => const NotificationsPage()));
            },
            icon: const Icon(Icons.notifications_outlined),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _partiesFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final allParties = snapshot.data ?? [];

          allParties.sort((a, b) {
            switch (_sortOption) {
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
            padding: const EdgeInsets.all(16.0),
            children: [
              _buildSummaryCard(totalBalance, allParties),
              const SizedBox(height: 24),
              _buildSearchBar(),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('All Parties', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  PopupMenuButton<SortOption>(
                    icon: const Icon(Icons.sort, color: Colors.black54),
                    onSelected: (SortOption result) {
                      setState(() {
                        _sortOption = result;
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
              _buildPartiesList(filteredParties),
            ],
          );
        },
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
              final result = await Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const AddTransactionPage()),
              );
              if (result == true) {
                _refreshParties();
              }
            },
          ),
          SpeedDialChild(
            child: const Icon(Icons.file_upload_outlined),
            label: 'Import From Excel',
            backgroundColor: Colors.white,
            foregroundColor: Colors.black,
            onTap: () async {
               final result = await Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const ExcelImportPage()),
              );
               if (result == true) {
                _refreshParties();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(double totalBalance, List<Map<String, dynamic>> parties) {
    final double toCollect = parties.where((p) => (p['balance'] ?? 0.0) > 0).fold(0.0, (sum, p) => sum + p['balance']);
    final double toPay = parties.where((p) => (p['balance'] ?? 0.0) < 0).fold(0.0, (sum, p) => sum + p['balance']).abs();
    
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 4,
      shadowColor: Colors.black.withOpacity(0.1),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            colors: [Color(0xFF4A00E0), Color(0xFF8E2DE2)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        child: Column(
          children: [
            const Text('Total Net Balance', style: TextStyle(color: Colors.white70, fontSize: 16)),
            const SizedBox(height: 8),
            Text('₹ ${totalBalance.toStringAsFixed(2)}', style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),
            const Divider(color: Colors.white24),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildBalanceDetail('To Collect', '₹ ${toCollect.toStringAsFixed(2)}', Icons.arrow_circle_up_outlined, Colors.greenAccent),
                _buildBalanceDetail('To Pay', '₹ ${toPay.toStringAsFixed(2)}', Icons.arrow_circle_down_outlined, Colors.redAccent),
              ],
            )
          ],
        ),
      ),
    );
  }

  Widget _buildBalanceDetail(String title, String amount, IconData icon, Color color) {
    return Column(
      children: [
        Icon(icon, color: color, size: 28),
        const SizedBox(height: 4),
        Text(title, style: const TextStyle(color: Colors.white70, fontSize: 14)),
        const SizedBox(height: 2),
        Text(amount, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
      ],
    );
  }

  Widget _buildSearchBar() {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: 'Search parties...',
        prefixIcon: const Icon(Icons.search, color: Colors.grey),
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      textCapitalization: TextCapitalization.characters,
    );
  }

  Widget _buildPartiesList(List<Map<String, dynamic>> parties) {
    if (parties.isEmpty) {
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
      itemCount: parties.length,
      itemBuilder: (context, index) {
        final party = parties[index];
        final amount = party['balance'] as double;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          elevation: 1,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: CircleAvatar(child: Text(party['name'][0])),
            title: Text(party['name'], style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('Balance: ₹${amount.toStringAsFixed(2)}'),
            trailing: Icon(amount < 0 ? Icons.arrow_downward : Icons.arrow_upward, color: amount < 0 ? Colors.red : Colors.green),
            onTap: () async {
              final result = await Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => PartyDetailsPage(partyName: party['name'])),
              );
              if (result == true) {
                _refreshParties();
              }
            },
            onLongPress: () {
              _showPartyOptions(party);
            },
          ),
        );
      },
    );
  }
}
