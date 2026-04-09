import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:intl/intl.dart';

class MemberActivityLogsPage extends StatefulWidget {
  final String memberId;
  final String memberName;

  const MemberActivityLogsPage({
    super.key,
    required this.memberId,
    required this.memberName,
  });

  @override
  State<MemberActivityLogsPage> createState() => _MemberActivityLogsPageState();
}

class _MemberActivityLogsPageState extends State<MemberActivityLogsPage> {
  final _supabase = Supabase.instance.client;
  List<Map<String, dynamic>> _logs = [];
  bool _isLoading = true;
  bool _tableError = false;

  @override
  void initState() {
    super.initState();
    _fetchLogs();
  }

  Future<void> _fetchLogs() async {
    try {
      final data = await _supabase
          .from('member_logs')
          .select()
          .eq('member_id', widget.memberId)
          .order('created_at', ascending: false)
          .limit(100);

      if (mounted) {
        setState(() {
          _logs = List<Map<String, dynamic>>.from(data);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _tableError = true;
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.white,
        centerTitle: false,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Activity Logs',
              style: TextStyle(
                color: Color(0xFF1E293B),
                fontWeight: FontWeight.w900,
                fontSize: 18,
              ),
            ),
            Text(
              widget.memberName,
              style: TextStyle(
                color: Colors.blueGrey.shade400,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new_rounded,
            color: Color(0xFF1E293B),
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: Colors.blueAccent),
            )
          : _tableError
          ? _buildErrorState()
          : _logs.isEmpty
          ? _buildEmptyState()
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              itemCount: _logs.length,
              itemBuilder: (context, index) => _buildLogCard(_logs[index]),
            ),
    );
  }

  Widget _buildLogCard(Map<String, dynamic> log) {
    final String action = (log['action'] ?? 'UNKNOWN').toString().toUpperCase();
    final String details = log['details']?.toString() ?? 'No details provided';
    final DateTime createdAt =
        DateTime.tryParse(log['created_at'].toString()) ?? DateTime.now();

    IconData icon = Icons.info_outline_rounded;
    Color color = Colors.grey;

    if (action.contains('LOGIN')) {
      icon = Icons.login_rounded;
      color = Colors.green;
    } else if (action.contains('LOGOUT')) {
      icon = Icons.logout_rounded;
      color = Colors.redAccent;
    } else if (action.contains('INSERT') || action.contains('ADD')) {
      icon = Icons.add_circle_outline_rounded;
      color = Colors.blueAccent;
    } else if (action.contains('UPDATE') || action.contains('EDIT')) {
      icon = Icons.edit_note_rounded;
      color = Colors.orange;
    } else if (action.contains('DELETE') || action.contains('REMOVE')) {
      icon = Icons.delete_outline_rounded;
      color = Colors.red;
    }

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 50,
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.15),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: color, size: 20),
                ),
                Expanded(
                  child: Container(
                    width: 2,
                    color: Colors.grey.shade200,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        action,
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: color,
                          fontSize: 13,
                          letterSpacing: 0.5,
                        ),
                      ),
                      Text(
                        DateFormat('dd MMM hh:mm a').format(createdAt),
                        style: TextStyle(
                          color: Colors.grey.shade500,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.grey.shade100),
                    ),
                    child: Text(
                      details,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black87,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.history_rounded,
            size: 60,
            color: Colors.blueGrey.withOpacity(0.3),
          ),
          const SizedBox(height: 16),
          const Text(
            'No Activity Yet',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 16,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Operations by this user will appear here.',
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.storage_rounded,
              size: 60,
              color: Colors.redAccent,
            ),
            const SizedBox(height: 16),
            const Text(
              'Table Not Configured',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 16,
                color: Colors.redAccent,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'The "member_logs" table does not exist in your Supabase database. To view activity logs, please create it with columns: id, created_at, member_id, member_name, action, details.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey, fontSize: 12, height: 1.5),
            ),
            const SizedBox(height: 24),
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('GO BACK'),
            ),
          ],
        ),
      ),
    );
  }
}
