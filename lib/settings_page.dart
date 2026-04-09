import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'pending_transactions_page.dart';
import 'utils/adaptive_layout.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.manual,
      overlays: SystemUiOverlay.values,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 1,
      ),
      body: SafeArea(
        left: false,
        right: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: AdaptiveLayout.kBottomPadding),
          children: [
            ListTile(
              leading: const Icon(Icons.pending_actions, color: Colors.amber),
              title: const Text('Pending Transactions'),
              subtitle: const Text('Review flagged or incomplete entries'),
              trailing: const Icon(Icons.arrow_forward_ios, size: 16),
              onTap: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const PendingTransactionsPage(),
                  ),
                );
              },
            ),
            const Divider(),
          ],
        ),
      ),
    );
  }
}
