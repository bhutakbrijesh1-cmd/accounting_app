import 'package:digital_accounts/database_helper.dart';
import 'package:digital_accounts/filtered_parties_page.dart';
import 'package:digital_accounts/master_aging_report_screen.dart';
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
        title: const Text('Reports & Analytics'),
        backgroundColor: Colors.white,
        foregroundColor: Colors.black,
        elevation: 1,
      ),
      body: SafeArea(
        left: false,
        right: false,
        child: StreamBuilder<List<Map<String, dynamic>>>(
          stream: DatabaseHelper.instance.getPartiesWithBalanceStream(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            } else if (snapshot.hasError) {
              return Center(child: Text('Error: ${snapshot.error}'));
            }

            final parties = snapshot.data ?? [];
            if (parties.isEmpty) {
              return const Center(child: Text('No data to display.'));
            }

            return SingleChildScrollView(
              padding: AdaptiveLayout.getAdaptivePadding(
                context,
                portraitH: 16.0,
                landscapeH: 8.0,
                portraitV: 16.0,
                landscapeV: 8.0,
                bottomBreath: AdaptiveLayout.kBottomPadding,
              ),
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
                    height: 250,
                    child: BarChart(
                      BarChartData(
                        alignment: BarChartAlignment.spaceAround,
                        maxY: parties.isEmpty
                            ? 100
                            : parties
                                  .map((p) => (p['balance'] as num).toDouble())
                                  .reduce((a, b) => a > b ? a : b),
                        minY: parties.isEmpty
                            ? 0
                            : parties
                                  .map((p) => (p['balance'] as num).toDouble())
                                  .reduce((a, b) => a < b ? a : b),
                        barGroups: parties.asMap().entries.map((entry) {
                          final index = entry.key;
                          final party = entry.value;
                          final isNegative = party['balance'] < 0;
                          return BarChartGroupData(
                            x: index,
                            barRods: [
                              BarChartRodData(
                                toY: (party['balance'] as num).toDouble(),
                                color: isNegative ? Colors.red : Colors.green,
                                width: 16,
                              ),
                            ],
                          );
                        }).toList(),
                        titlesData: FlTitlesData(
                          leftTitles: const AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 40,
                            ),
                          ),
                          bottomTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              getTitlesWidget: (double value, TitleMeta meta) {
                                final index = value.toInt();
                                if (index >= 0 && index < parties.length) {
                                  return Text(
                                    parties[index]['name'].toString().substring(
                                      0,
                                      1,
                                    ),
                                    style: const TextStyle(fontSize: 10),
                                  );
                                }
                                return const Text('');
                              },
                            ),
                          ),
                        ),
                        borderData: FlBorderData(show: false),
                        gridData: const FlGridData(show: false),
                      ),
                    ),
                  ),
                  const SizedBox(height: 32),
                  const Text(
                    'PDF Reports',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  _buildReportCard(
                    context: context,
                    title: 'DEBTORS REPORT',
                    subtitle: 'Full list of parties to collect from',
                    icon: Icons.trending_up_rounded,
                    color: Colors.green.shade700,
                    onTap: () {
                      final debtors = parties
                          .where((p) => (p['balance'] ?? 0.0) > 0)
                          .toList();
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => PdfViewerPage(
                            parties: debtors,
                            title: 'Debtors',
                            type: 'debtors',
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  _buildReportCard(
                    context: context,
                    title: 'CREDITORS REPORT',
                    subtitle: 'Full list of parties to pay',
                    icon: Icons.trending_down_rounded,
                    color: Colors.red.shade700,
                    onTap: () {
                      final creditors = parties
                          .where((p) => (p['balance'] ?? 0.0) < 0)
                          .toList();
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => PdfViewerPage(
                            parties: creditors,
                            title: 'Creditors',
                            type: 'creditors',
                          ),
                        ),
                      );
                    },
                  ),
                  _buildReportCard(
                    context: context,
                    title: 'MASTER AGING REPORT',
                    subtitle:
                        'Dynamic view of party aging across days, weeks, or months',
                    icon: Icons.history_rounded,
                    color: const Color(0xFF1A237E),
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const MasterAgingReportScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 40),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildReportCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(icon, color: color, size: 28),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: color,
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: Colors.grey.shade600,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.arrow_forward_ios_rounded,
                  color: Colors.grey.shade300,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
