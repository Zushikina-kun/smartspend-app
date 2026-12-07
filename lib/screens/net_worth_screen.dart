import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import '../services/db_service.dart';
import '../services/notification_service.dart';

class NetWorthScreen extends StatefulWidget {
  const NetWorthScreen({super.key});
  @override
  State<NetWorthScreen> createState() => _NetWorthScreenState();
}

class _NetWorthScreenState extends State<NetWorthScreen> {
  bool _loading = true;
  double _totalAssets = 0;
  double _totalLiabilities = 0;
  List<Map<String, dynamic>> _manualAssets = [];
  List<Map<String, dynamic>> _manualLiabilities = [];
  List<Map<String, dynamic>> _snapshots = [];
  List<Map<String, dynamic>> _wallets = [];
  List<Map<String, dynamic>> _savingsGoals = [];
  double _totalDebtsOwed = 0;

  final _fmt = NumberFormat('#,##0.00', 'en_PH');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);

    // Wallets
    final wallets = await DBService.getWallets();

    // Savings goals
    final goals = await DBService.getGoals();

    // Manual entries from net_worth_assets
    final allEntries = await DBService.getNetWorthAssets();
    final manualAssets = allEntries.where((e) {
      final cat = (e['category'] as String).toLowerCase();
      return cat != 'snapshot' &&
          cat != 'liability' &&
          !['loan', 'credit card', 'other liability'].contains(cat);
    }).toList();
    final manualLiabilities = allEntries.where((e) {
      final cat = (e['category'] as String).toLowerCase();
      return ['loan', 'credit card', 'other liability', 'liability']
          .contains(cat);
    }).toList();
    final snapshots = allEntries
        .where((e) => (e['category'] as String).toLowerCase() == 'snapshot')
        .toList()
        .reversed
        .take(12)
        .toList()
        .reversed
        .toList();

    // Debts owed
    final debts = await DBService.getDebts();
    final debtsOwed = debts
        .where((d) => (d['type'] ?? 'owe') == 'owe')
        .fold<double>(
            0,
            (s, d) =>
                s +
                ((d['amount'] as num?) ?? 0).toDouble() -
                ((d['paid_amount'] as num?) ?? 0).toDouble());

    // Compute totals
    final walletTotal = wallets.fold<double>(
        0, (s, w) => s + ((w['balance'] as num?) ?? 0).toDouble());
    final goalTotal = goals.fold<double>(
        0, (s, g) => s + ((g['current_amount'] as num?) ?? 0).toDouble());
    final manualAssetTotal = manualAssets.fold<double>(
        0, (s, e) => s + ((e['value'] as num?) ?? 0).toDouble());
    final totalAssets = walletTotal + goalTotal + manualAssetTotal;

    final manualLiabilityTotal = manualLiabilities.fold<double>(
        0, (s, e) => s + ((e['value'] as num?) ?? 0).toDouble());

    // Include installment plan remaining balances as liabilities
    final plans = await DBService.getInstallmentPlans();
    // GROUP 6: exact remaining balance from pending schedule rows when
    // available; falls back to months-remaining x monthly_payment when the
    // plan has no schedule (or no pending rows left).
    double installmentLiabilities = 0;
    for (final p in plans) {
      final total = (p['months_total'] as num? ?? 0).toDouble();
      final paid = (p['months_paid'] as num? ?? 0).toDouble();
      final remaining = total - paid;
      if (remaining <= 0) continue;
      double planRemaining;
      final schedJson = p['payment_schedule_json'] as String?;
      if (schedJson != null && schedJson.isNotEmpty) {
        try {
          final scheduleRemaining =
              await DBService.getRemainingScheduleBalance(p['id'] as int);
          if (scheduleRemaining != null) {
            planRemaining = scheduleRemaining;
          } else {
            // Schedule exists but fully paid — nothing left to owe
            continue;
          }
        } catch (_) {
          planRemaining =
              remaining * (p['monthly_payment'] as num? ?? 0).toDouble();
        }
      } else {
        planRemaining =
            remaining * (p['monthly_payment'] as num? ?? 0).toDouble();
      }
      installmentLiabilities += planRemaining;
    }

    final totalLiabilities =
        debtsOwed + manualLiabilityTotal + installmentLiabilities;

    // N-1: Monthly snapshot — save on first open of a new calendar month.
    // Uses last_snapshot_month setting instead of today.day == 1 so it fires
    // on the first time the screen is opened in any month, not just the 1st.
    final today = DateTime.now();
    final thisMonthKey = DateFormat('yyyy-MM').format(today);
    final lastSnapshotMonth = await DBService.getSetting('last_snapshot_month');
    if (lastSnapshotMonth != thisMonthKey) {
      final alreadySaved = allEntries.any((e) =>
          (e['category'] as String).toLowerCase() == 'snapshot' &&
          (e['date'] as String).startsWith(thisMonthKey));
      if (!alreadySaved) {
        await DBService.insertNetWorthAsset({
          'name': 'Monthly Snapshot',
          'value': totalAssets - totalLiabilities,
          'category': 'snapshot',
          'date': today.toIso8601String().substring(0, 10),
        });
      }
      await DBService.setSetting('last_snapshot_month', thisMonthKey);
    }

    if (mounted) {
      setState(() {
        _wallets = wallets;
        _savingsGoals = goals;
        _manualAssets = manualAssets;
        _manualLiabilities = manualLiabilities;
        _snapshots = snapshots;
        _totalAssets = totalAssets;
        _totalLiabilities = totalLiabilities;
        _totalDebtsOwed = debtsOwed;
        _loading = false;
      });
      // Check net worth milestone after computing final value
      NotificationService.checkNetWorthMilestone(
          totalAssets - totalLiabilities);
    }
  }

  void _showAddDialog() {
    _showAssetDialog();
  }

  void _showAssetDialog({Map<String, dynamic>? existing}) {
    final nameCtrl =
        TextEditingController(text: existing?['name'] as String? ?? '');
    final valueCtrl = TextEditingController(
        text: existing != null
            ? (existing['value'] as num).toStringAsFixed(2)
            : '');
    final categories = [
      'Property',
      'Vehicle',
      'Investment',
      'Other Asset',
      'Loan',
      'Credit Card',
      'Other Liability'
    ];
    String selectedCategory = (existing?['category'] as String?) ?? 'Property';
    if (!categories.contains(selectedCategory)) {
      selectedCategory = 'Property';
    }
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title:
              Text(existing == null ? 'Add Asset / Liability' : 'Edit Asset'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: valueCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Value (₱)', prefixText: '₱'),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: selectedCategory,
                items: categories
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setS(() => selectedCategory = v!),
                decoration: const InputDecoration(labelText: 'Category'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final value =
                    double.tryParse(valueCtrl.text.replaceAll(',', ''));
                if (name.isEmpty || value == null) return;
                if (existing == null) {
                  await DBService.insertNetWorthAsset({
                    'name': name,
                    'value': value,
                    'category': selectedCategory,
                    'date': DateTime.now().toIso8601String().substring(0, 10),
                  });
                } else {
                  await DBService.updateNetWorthAsset({
                    ...existing,
                    'name': name,
                    'value': value,
                    'category': selectedCategory,
                  });
                }
                if (ctx.mounted) Navigator.pop(ctx);
                await _load();
              },
              child: Text(existing == null ? 'Add' : 'Save'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final netWorth = _totalAssets - _totalLiabilities;
    final netWorthColor = netWorth >= 0 ? Colors.green : Colors.red;

    return Scaffold(
      appBar: AppBar(
          title: Text(AppLocalizations.of(context)!.netWorthScreenTitle)),
      floatingActionButton: FloatingActionButton(
        onPressed: _showAddDialog,
        child: const Icon(Icons.add),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // ── Net Worth summary ───────────────────────────────────
                  Card(
                    color: netWorthColor.withOpacity(0.1),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        children: [
                          Text('Net Worth',
                              style: Theme.of(context).textTheme.titleMedium),
                          const SizedBox(height: 8),
                          Text(
                            '₱${_fmt.format(netWorth)}',
                            style: Theme.of(context)
                                .textTheme
                                .headlineMedium
                                ?.copyWith(
                                    color: netWorthColor,
                                    fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              _SummaryChip(
                                  label: 'Assets',
                                  value: _totalAssets,
                                  color: Colors.green),
                              _SummaryChip(
                                  label: 'Liabilities',
                                  value: _totalLiabilities,
                                  color: Colors.red),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // ── Trend chart ─────────────────────────────────────────
                  if (_snapshots.isNotEmpty) ...[
                    Text('Net Worth Trend',
                        style: Theme.of(context).textTheme.titleSmall),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 160,
                      child: LineChart(
                        LineChartData(
                          gridData: const FlGridData(show: false),
                          titlesData: FlTitlesData(
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                getTitlesWidget: (v, _) {
                                  final idx = v.toInt();
                                  if (idx < 0 || idx >= _snapshots.length)
                                    return const SizedBox();
                                  final d = _snapshots[idx]['date'] as String;
                                  return Text(d.substring(5, 7),
                                      style: const TextStyle(fontSize: 10));
                                },
                              ),
                            ),
                            leftTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                          ),
                          borderData: FlBorderData(show: false),
                          lineBarsData: [
                            LineChartBarData(
                              spots: _snapshots
                                  .asMap()
                                  .entries
                                  .map((e) => FlSpot(e.key.toDouble(),
                                      (e.value['value'] as num).toDouble()))
                                  .toList(),
                              isCurved: true,
                              color: cs.primary,
                              barWidth: 2,
                              dotData: const FlDotData(show: true),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  // ── Assets ──────────────────────────────────────────────
                  _SectionHeader(
                      title: 'Assets',
                      total: _totalAssets,
                      color: Colors.green),
                  ..._wallets.map((w) => _EntryTile(
                        name: '${w['icon'] ?? '💵'} ${w['name']}',
                        subtitle: 'Wallet',
                        value: (w['balance'] as num).toDouble(),
                        color: Colors.green,
                      )),
                  ..._savingsGoals.map((g) => _EntryTile(
                        name: '🎯 ${g['name']}',
                        subtitle: 'Savings Goal',
                        value: (g['current_amount'] as num? ?? 0).toDouble(),
                        color: Colors.green,
                      )),
                  ..._manualAssets.map((e) => _AssetExpansionTile(
                        entry: e,
                        color: Colors.green,
                        onEdit: () => _showAssetDialog(existing: e),
                        onDelete: () async {
                          await DBService.deleteNetWorthAsset(e['id'] as int);
                          await _load();
                        },
                      )),
                  const SizedBox(height: 16),
                  // ── Liabilities ─────────────────────────────────────────
                  _SectionHeader(
                      title: 'Liabilities',
                      total: _totalLiabilities,
                      color: Colors.red),
                  if (_totalDebtsOwed > 0)
                    _EntryTile(
                      name: '💸 Debts Owed',
                      subtitle: 'From Debt Tracker',
                      value: _totalDebtsOwed,
                      color: Colors.red,
                    ),
                  ..._manualLiabilities.map((e) => _AssetExpansionTile(
                        entry: e,
                        color: Colors.red,
                        onEdit: () => _showAssetDialog(existing: e),
                        onDelete: () async {
                          await DBService.deleteNetWorthAsset(e['id'] as int);
                          await _load();
                        },
                      )),
                  const SizedBox(height: 80),
                ],
              ),
            ),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  final String label;
  final double value;
  final Color color;
  const _SummaryChip(
      {required this.label, required this.value, required this.color});
  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00', 'en_PH');
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12)),
        Text('₱${fmt.format(value)}',
            style: TextStyle(fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final double total;
  final Color color;
  const _SectionHeader(
      {required this.title, required this.total, required this.color});
  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00', 'en_PH');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: color, fontWeight: FontWeight.bold)),
          const Spacer(),
          Text('₱${fmt.format(total)}',
              style: TextStyle(color: color, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  final String name;
  final String subtitle;
  final double value;
  final Color color;
  final VoidCallback? onDelete;
  const _EntryTile({
    required this.name,
    required this.subtitle,
    required this.value,
    required this.color,
    this.onDelete,
  });
  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00', 'en_PH');
    return ListTile(
      dense: true,
      title: Text(name),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('₱${fmt.format(value)}',
              style: TextStyle(color: color, fontWeight: FontWeight.bold)),
          if (onDelete != null) ...[
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              onPressed: onDelete,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          ],
        ],
      ),
    );
  }
}

/// N-3: Expansion tile for manual assets/liabilities showing value history.
class _AssetExpansionTile extends StatefulWidget {
  final Map<String, dynamic> entry;
  final Color color;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  const _AssetExpansionTile({
    required this.entry,
    required this.color,
    this.onEdit,
    this.onDelete,
  });
  @override
  State<_AssetExpansionTile> createState() => _AssetExpansionTileState();
}

class _AssetExpansionTileState extends State<_AssetExpansionTile> {
  List<Map<String, dynamic>>? _history;
  bool _expanded = false;

  Future<void> _loadHistory() async {
    final h = await DBService.getAssetValueHistory(widget.entry['id'] as int);
    if (mounted) setState(() => _history = h);
  }

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat('#,##0.00', 'en_PH');
    final name = widget.entry['name'] as String;
    final subtitle = widget.entry['category'] as String;
    final value = (widget.entry['value'] as num).toDouble();
    return ExpansionTile(
      tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
      childrenPadding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
      title: Text(name, style: const TextStyle(fontSize: 14)),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('₱${fmt.format(value)}',
              style:
                  TextStyle(color: widget.color, fontWeight: FontWeight.bold)),
          if (widget.onEdit != null)
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 16),
              onPressed: widget.onEdit,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: 'Edit',
            ),
          if (widget.onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 16),
              onPressed: widget.onDelete,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: 'Delete',
            ),
        ],
      ),
      onExpansionChanged: (expanded) {
        setState(() => _expanded = expanded);
        if (expanded && _history == null) _loadHistory();
      },
      children: [
        if (!_expanded)
          const SizedBox()
        else if (_history == null)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else if (_history!.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No value changes recorded yet.',
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Value History',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey)),
              const SizedBox(height: 4),
              ..._history!.map((h) {
                final oldV = (h['old_value'] as num).toDouble();
                final newV = (h['new_value'] as num).toDouble();
                final diff = newV - oldV;
                final changedAt = (h['changed_at'] as String).substring(0, 10);
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        diff >= 0 ? Icons.trending_up : Icons.trending_down,
                        size: 14,
                        color: diff >= 0 ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '₱${fmt.format(oldV)} → ₱${fmt.format(newV)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                      Text(changedAt,
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                );
              }),
            ],
          ),
      ],
    );
  }
}
