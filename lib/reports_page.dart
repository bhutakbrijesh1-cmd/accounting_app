import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/utils/adaptive_layout.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  late Future<List<Map<String, dynamic>>> _partiesFuture;

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: SystemUiOverlay.values);
    _partiesFuture = DatabaseHelper.instance.getPartiesWithBalance();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reports & Analytics'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 1,
      ),
      body: SafeArea(
        left: false,
        right: false,
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _partiesFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            } else if (snapshot.hasError) {
              return Center(child: Text('Error: ${snapshot.error}'));
            }

            final parties = snapshot.data ?? [];
            if (parties.isEmpty) {
              return const Center(child: Text('No data to display.'));
            }

            return SingleChildScrollView(
              padding: AdaptiveLayout.getAdaptivePadding(context, portraitH: 16.0, landscapeH: 8.0, portraitV: 16.0, landscapeV: 8.0, bottomBreath: AdaptiveLayout.kBottomPadding),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Party Balances',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 20),
                SizedBox(
                  height: 300,
                  child: BarChart(
                    BarChartData(
                      alignment: BarChartAlignment.spaceAround,
                      maxY: parties.map((p) => p['balance'] as double).reduce((a, b) => a > b ? a : b),
                      minY: parties.map((p) => p['balance'] as double).reduce((a, b) => a < b ? a : b),
                      barGroups: parties.asMap().entries.map((entry) {
                        final index = entry.key;
                        final party = entry.value;
                        final isNegative = party['balance'] < 0;
                        return BarChartGroupData(
                          x: index,
                          barRods: [
                            BarChartRodData(
                              toY: party['balance'],
                              color: isNegative ? Colors.red : Colors.green,
                              width: 16,
                            ),
                          ],
                        );
                      }).toList(),
                      titlesData: FlTitlesData(
                        leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40)),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            getTitlesWidget: (double value, TitleMeta meta) {
                              final index = value.toInt();
                              if (index >= 0 && index < parties.length) {
                                return Text(parties[index]['name'], style: const TextStyle(fontSize: 10));
                              }
                              return const Text('');
                            },
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
    );
  }
}
