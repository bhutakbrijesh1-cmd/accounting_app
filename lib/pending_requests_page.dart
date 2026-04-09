import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'database_helper.dart';

class PendingRequestsPage extends StatefulWidget {
  const PendingRequestsPage({super.key});

  @override
  State<PendingRequestsPage> createState() => _PendingRequestsPageState();
}

class _PendingRequestsPageState extends State<PendingRequestsPage> {
  final dbHelper = DatabaseHelper.instance;

  Future<void> _approveRequest(String id, Map<String, dynamic> data) async {
    try {
      final name = data['name'] as String;
      final mobile = data['mobile'] as String;
      final pin = data['pin'] as String;

      // 1. Create party locally
      final partyId = await dbHelper.createParty(name);
      await dbHelper.updatePartyInfo(
        partyId,
        name: name,
        mobile: mobile,
        email: '',
        password: pin,
      );

      // 2. Create in Supabase (Cloud)
      final String serverId =
          'p_${name.replaceAll(' ', '_').toLowerCase()}_${DateTime.now().millisecondsSinceEpoch}';
      await dbHelper.updatePartyServerId(partyId, serverId);

      final supabase = Supabase.instance.client;
      await supabase.from('parties').upsert({
        'id': serverId,
        'name': name,
        'mobile': mobile,
        'password': pin,
        'is_active': true,
        'last_updated': DateTime.now().toIso8601String(),
      });

      // 3. Update request status to 'approved' or delete it
      await supabase.from('registration_requests').delete().eq('id', id);

      if (mounted) {
        _showToast('Party "$name" Approved & Created!', isError: false);
      }
    } catch (e) {
      if (mounted) _showToast('Approval Failed: $e', isError: true);
    }
  }

  Future<void> _rejectRequest(String id) async {
    try {
      await Supabase.instance.client
          .from('registration_requests')
          .delete()
          .eq('id', id);
      if (mounted) _showToast('Request Rejected', isError: false);
    } catch (e) {
      if (mounted) _showToast('Error: $e', isError: true);
    }
  }

  void _showToast(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.redAccent : Colors.teal,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        title: const Text(
          'Pending Registrations',
          style: TextStyle(
            color: Colors.black,
            fontWeight: FontWeight.w900,
            fontSize: 18,
          ),
        ),
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Colors.black,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: StreamBuilder<List<Map<String, dynamic>>>(
        stream: Supabase.instance.client
            .from('registration_requests')
            .stream(primaryKey: ['id'])
            .eq('status', 'pending'),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final docs = snapshot.data ?? [];

          // Sort manually in app to avoid Database Index complexity
          final List<Map<String, dynamic>> sortedDocs = List.from(docs);
          sortedDocs.sort((a, b) {
            final aTimeStr = a['timestamp'] as String?;
            final bTimeStr = b['timestamp'] as String?;
            if (aTimeStr == null) return 1;
            if (bTimeStr == null) return -1;
            return bTimeStr.compareTo(
              aTimeStr,
            ); // Comparing ISO Strings works for sorting
          });

          if (sortedDocs.isEmpty) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.hourglass_empty_rounded,
                    size: 64,
                    color: Colors.grey.shade300,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'No pending requests found',
                    style: TextStyle(
                      color: Colors.grey,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: sortedDocs.length,
            itemBuilder: (context, index) {
              final data = sortedDocs[index];
              final String docId = data['id'].toString();

              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: Colors.grey.shade100),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.02),
                      blurRadius: 10,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          CircleAvatar(
                            backgroundColor: Colors.indigo.shade50,
                            child: const Icon(
                              Icons.person,
                              color: Colors.indigo,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  data['name'] ?? 'Unknown',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 16,
                                  ),
                                ),
                                Text(
                                  data['mobile'] ?? 'No Mobile',
                                  style: TextStyle(
                                    color: Colors.grey.shade600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 32),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: Colors.red.shade100),
                                foregroundColor: Colors.red,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () => _rejectRequest(docId),
                              child: const Text('REJECT'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.indigo,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              onPressed: () => _approveRequest(docId, data),
                              child: const Text('APPROVE'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
