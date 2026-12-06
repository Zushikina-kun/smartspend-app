import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'package:intl/intl.dart';
import '../l10n/app_localizations.dart';
import '../services/cloud_service.dart';
import '../services/db_service.dart';
import '../services/peso_context_service.dart';
import '../services/peso_sound_service.dart';
import '../services/peso_voice_service.dart';
import '../services/currency_service.dart';
import '../services/event_bus.dart';
import '../widgets/info_button.dart';
import '../widgets/peso_screen_tip.dart';
import '../widgets/peso_mascot.dart';
import 'transactions_screen.dart';
import 'debt_payoff_screen.dart';
import 'ai_screen.dart';

class DebtScreen extends StatefulWidget {
  /// 0 = I Owe, 1 = Owed to Me, 2 = Plans
  final int initialTab;
  const DebtScreen({super.key, this.initialTab = 0});

  @override
  State<DebtScreen> createState() => _DebtScreenState();
}

class _DebtScreenState extends State<DebtScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  List<Map<String, dynamic>> _owe = [];
  List<Map<String, dynamic>> _lent = [];
  List<Map<String, dynamic>> _plans = [];
  bool _loading = true;
  StreamSubscription<AppEvent>? _eventSub;
  // Track expanded plan cards and their schedule data
  final Map<int, bool> _planExpanded = {};
  final Map<int, List<Map<String, dynamic>>> _planSchedules = {};

  @override
  void initState() {
    super.initState();
    PesoContextService.setScreen('debts');
    _tabs =
        TabController(length: 3, vsync: this, initialIndex: widget.initialTab);
    _load();
    // Auto-refresh when AI actions modify debts or related data
    _eventSub = AppEventBus.instance.stream.listen((event) {
      if (event == AppEvent.expenseChanged) _load();
    });
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final owe = await DBService.getDebts(type: 'owe');
    final lent = await DBService.getDebts(type: 'lent');
    List<Map<String, dynamic>> plans = [];
    try {
      final db = await DBService.getDB();
      plans = await db.query('installment_plans', orderBy: 'created_at DESC');
    } catch (_) {}
    setState(() {
      _owe = owe;
      _lent = lent;
      _plans = plans;
      _loading = false;
    });
  }

  void _showAddDialog(
      {Map<String, dynamic>? existing, String defaultType = 'owe'}) {
    final titleCtrl = TextEditingController(text: existing?['title'] ?? '');
    final personCtrl = TextEditingController(text: existing?['person'] ?? '');
    final amountCtrl = TextEditingController(
        text: existing != null
            ? (existing['amount'] as double).toStringAsFixed(0)
            : '');
    final notesCtrl = TextEditingController(text: existing?['notes'] ?? '');
    final interestCtrl = TextEditingController(
        text: existing?['interest_rate'] != null
            ? (existing!['interest_rate'] as double).toStringAsFixed(1)
            : '');
    String type = existing?['type'] ?? defaultType;
    String? dueDate = existing?['due_date'];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(existing == null ? "Add Debt" : "Edit Debt",
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),

              // Type toggle
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(
                      value: 'owe',
                      label: Text("I Owe"),
                      icon: Icon(Icons.arrow_upward)),
                  ButtonSegment(
                      value: 'lent',
                      label: Text("They Owe Me"),
                      icon: Icon(Icons.arrow_downward)),
                ],
                selected: {type},
                onSelectionChanged: (s) => setSheet(() => type = s.first),
              ),
              const SizedBox(height: 12),

              TextField(
                controller: titleCtrl,
                decoration: InputDecoration(
                  labelText: "Description",
                  hintText: "e.g. Borrowed for groceries",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: personCtrl,
                decoration: InputDecoration(
                  labelText: type == 'owe'
                      ? "Owed to (person/company)"
                      : "Owed by (person)",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: "Amount",
                  prefixText: "${CurrencyService.symbol} ",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text(dueDate ?? "Set Due Date (optional)"),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: dueDate != null
                        ? DateTime.tryParse(dueDate!) ?? DateTime.now()
                        : DateTime.now().add(const Duration(days: 7)),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) {
                    setSheet(() =>
                        dueDate = picked.toIso8601String().substring(0, 10));
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: InputDecoration(
                  labelText: "Notes (optional)",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: interestCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: "Interest Rate % (optional)",
                  hintText: "e.g. 5 for 5%",
                  suffixText: "%",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () async {
                  final title = titleCtrl.text.trim();
                  final person = personCtrl.text.trim();
                  final amount = double.tryParse(amountCtrl.text);
                  if (title.isEmpty ||
                      person.isEmpty ||
                      amount == null ||
                      amount <= 0) return;

                  final data = {
                    if (existing != null) 'id': existing['id'],
                    'title': title,
                    'person': person,
                    'amount': amount,
                    'paid_amount': existing?['paid_amount'] ?? 0.0,
                    'type': type,
                    'due_date': dueDate,
                    'notes': notesCtrl.text.trim().isEmpty
                        ? null
                        : notesCtrl.text.trim(),
                    'interest_rate': double.tryParse(interestCtrl.text),
                    'created_at': existing?['created_at'] ??
                        DateTime.now().toIso8601String(),
                  };

                  if (existing == null) {
                    await DBService.insertDebt(data);
                  } else {
                    await DBService.updateDebt(data);
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                },
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(existing == null ? "Add" : "Save"),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _markPayment(Map<String, dynamic> debt) {
    final ctrl = TextEditingController();
    final remaining =
        (debt['amount'] as double) - (debt['paid_amount'] as double);
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Record Payment"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text("Remaining: ${CurrencyService.format(remaining)}",
                style: const TextStyle(color: Colors.grey)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: "Amount paid",
                prefixText: "${CurrencyService.symbol} ",
              ),
              autofocus: true,
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel")),
          ElevatedButton(
            onPressed: () async {
              final paid = double.tryParse(ctrl.text);
              if (paid == null || paid <= 0) return;
              final newPaid = ((debt['paid_amount'] as double) + paid)
                  .clamp(0.0, debt['amount'] as double);
              await DBService.updateDebt({...debt, 'paid_amount': newPaid});
              // Also log the payment as a Bills expense so it appears
              // in transactions and counts toward budget tracking
              final title = debt['title'] as String? ?? 'Debt';
              final person = debt['person'] as String? ?? '';
              final type = debt['type'] as String? ?? 'owe';
              final now = DateTime.now();
              int? expenseId;
              if (type == 'owe') {
                // Money going out — log as expense
                await DBService.insertExpense({
                  'item_name': 'Payment to $person ($title)',
                  'category': 'Bills',
                  'amount': paid,
                  'date': now.toIso8601String().substring(0, 10),
                  'time': now.toIso8601String().substring(11, 16),
                  'payment_method': 'Cash',
                  'notes': 'Debt payment',
                  'ai_generated': 0,
                  'confidence_score': 1.0,
                });
              }
              // D-2: insert payment into debt_payments history
              await DBService.insertDebtPayment(
                debtId: debt['id'] as int,
                amount: paid,
                date: now.toIso8601String().substring(0, 10),
                notes: 'Payment to $person ($title)',
                expenseId: expenseId,
              );
              if (mounted) Navigator.pop(context);
              _load();
            },
            child: const Text("Record"),
          ),
        ],
      ),
    );
  }

  // D-2: Show payment history bottom sheet for a debt
  void _showPaymentHistory(Map<String, dynamic> debt) async {
    final payments = await DBService.getDebtPayments(debt['id'] as int);
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    final fmt = NumberFormat('#,##0.00');
    final totalPaid = payments.fold<double>(
        0, (s, p) => s + ((p['amount'] as num?)?.toDouble() ?? 0));
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      isScrollControlled: true,
      builder: (_) => DraggableScrollableSheet(
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: 0.85,
        expand: false,
        builder: (_, scrollCtrl) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${debt['title']} — History',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '${payments.length} payment${payments.length == 1 ? '' : 's'}',
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurface.withValues(alpha: 0.5)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            const Divider(),
            Expanded(
              child: payments.isEmpty
                  ? Center(
                      child: Text('No payments recorded yet',
                          style: TextStyle(color: Colors.grey[400])))
                  : ListView.builder(
                      controller: scrollCtrl,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: payments.length,
                      itemBuilder: (_, i) {
                        final p = payments[i];
                        final amount = (p['amount'] as num?)?.toDouble() ?? 0;
                        final date = p['date'] as String? ?? '';
                        final notes = p['notes'] as String? ?? '';
                        final expenseId = p['expense_id'] as int?;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const CircleAvatar(
                            radius: 18,
                            backgroundColor: Colors.green,
                            child: Icon(Icons.payment,
                                color: Colors.white, size: 16),
                          ),
                          title: Text('₱${fmt.format(amount)}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            notes.isNotEmpty ? '$date · $notes' : date,
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: expenseId != null
                              ? TextButton(
                                  onPressed: () {
                                    Navigator.pop(context);
                                    Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                            builder: (_) => TransactionsScreen(
                                                initialIds: [expenseId!])));
                                  },
                                  child: const Text('View expense',
                                      style: TextStyle(fontSize: 11)),
                                )
                              : Tooltip(
                                  message:
                                      'Expense link not available for payments\nrecorded before this feature was added.',
                                  child: Icon(Icons.link_off,
                                      size: 16,
                                      color:
                                          cs.onSurface.withValues(alpha: 0.3)),
                                ),
                        );
                      },
                    ),
            ),
            // Running total
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              color: cs.surfaceContainerHighest,
              child: Text(
                'Total paid: ₱${fmt.format(totalPaid)}',
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
      List<Map<String, dynamic>> items, String emptyMsg, Color accentColor) {
    final cs = Theme.of(context).colorScheme;
    if (items.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.5,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.handshake_outlined,
                        size: 64, color: Colors.grey[300]),
                    const SizedBox(height: 12),
                    Text(emptyMsg, style: const TextStyle(color: Colors.grey)),
                    const SizedBox(height: 8),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 40),
                      child: Text(
                        "Track money you owe or lent. Set due dates to get reminders.",
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Colors.grey, fontSize: 12, height: 1.5),
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                        "💡 Or tell the AI: \"I borrowed ₱500 from Juan\"",
                        style: TextStyle(color: Colors.grey, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    final total = items.fold<double>(0,
        (s, d) => s + ((d['amount'] as double) - (d['paid_amount'] as double)));

    return RefreshIndicator(
      onRefresh: _load,
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            color: accentColor.withValues(alpha: 0.1),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text("Total: ",
                    style:
                        TextStyle(color: cs.onSurface.withValues(alpha: 0.6))),
                Text(CurrencyService.format(total),
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: accentColor)),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(
                  16, 8, 16, 80 + MediaQuery.of(context).viewPadding.bottom),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final d = items[i];
                final amount = d['amount'] as double;
                final paid = d['paid_amount'] as double;
                final remaining = amount - paid;
                final done = remaining <= 0;
                final ratio = (paid / amount).clamp(0.0, 1.0);
                final dueDate = d['due_date'] as String?;

                return Card(
                  elevation: 2,
                  shadowColor: Colors.black.withValues(alpha: 0.08),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  margin: const EdgeInsets.only(bottom: 10),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      if (done)
                                        const Icon(Icons.check_circle,
                                            color: Colors.green, size: 16),
                                      if (done) const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(d['title'] as String,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold)),
                                      ),
                                    ],
                                  ),
                                  Text(d['person'] as String,
                                      style: TextStyle(
                                          color: cs.onSurface
                                              .withValues(alpha: 0.6),
                                          fontSize: 12)),
                                ],
                              ),
                            ),
                            Row(
                              children: [
                                if (!done)
                                  TextButton(
                                    onPressed: () => _markPayment(d),
                                    child: const Text("Pay"),
                                  ),
                                // D-2: History button
                                IconButton(
                                  icon: const Icon(Icons.history,
                                      size: 16, color: Colors.blueGrey),
                                  onPressed: () => _showPaymentHistory(d),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  tooltip: "Payment history",
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  icon: const Icon(Icons.edit, size: 16),
                                  onPressed: () => _showAddDialog(existing: d),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      size: 16, color: Colors.grey),
                                  onPressed: () async {
                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (ctx) => AlertDialog(
                                        title: const Text("Delete Debt"),
                                        content: Text(
                                            "Delete \"${d['title']}\"? This cannot be undone."),
                                        actions: [
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, false),
                                            child: const Text("Cancel"),
                                          ),
                                          TextButton(
                                            onPressed: () =>
                                                Navigator.pop(ctx, true),
                                            child: const Text("Delete",
                                                style: TextStyle(
                                                    color: Colors.red)),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirm == true) {
                                      await DBService.deleteDebt(
                                          d['id'] as int);
                                      _load();
                                    }
                                  },
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 6,
                            backgroundColor: cs.surfaceContainerHighest,
                            valueColor: AlwaysStoppedAnimation(
                                done ? Colors.green : accentColor),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              done
                                  ? "Fully paid ✓"
                                  : "${CurrencyService.format(paid)} paid — ${CurrencyService.format(remaining)} left",
                              style: TextStyle(
                                  fontSize: 12,
                                  color: done
                                      ? Colors.green
                                      : cs.onSurface.withValues(alpha: 0.6)),
                            ),
                            if (dueDate != null && !done)
                              Text(
                                () {
                                  try {
                                    return "Due: ${DateFormat('MMM d, y').format(DateTime.parse(dueDate))}";
                                  } catch (_) {
                                    return "Due: $dueDate";
                                  }
                                }(),
                                style: TextStyle(
                                    fontSize: 11,
                                    color: DateTime.tryParse(dueDate)
                                                ?.isBefore(DateTime.now()) ==
                                            true
                                        ? Colors.red
                                        : cs.onSurface.withValues(alpha: 0.5)),
                              ),
                            if (d['interest_rate'] != null &&
                                (d['interest_rate'] as num) > 0) ...[
                              Text(
                                "${(d['interest_rate'] as num).toStringAsFixed(1)}% interest",
                                style: TextStyle(
                                    fontSize: 11, color: Colors.orange[700]),
                              ),
                              // DT-1: Interest projection
                              Builder(builder: (ctx) {
                                final rate =
                                    (d['interest_rate'] as num).toDouble();
                                final rem = (d['amount'] as double) -
                                    (d['paid_amount'] as double);
                                if (rem <= 0) return const SizedBox.shrink();
                                final totalInterest = rem * (rate / 100);
                                return Text(
                                  "≈ ${CurrencyService.format(totalInterest)} total interest",
                                  style: TextStyle(
                                      fontSize: 11, color: Colors.orange[600]),
                                );
                              }),
                            ],
                          ],
                        ),
                        // GROUP 4C: Simulate payoff button (only for "I Owe" tab)
                        if (!done && (d['type'] as String? ?? 'owe') == 'owe')
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const DebtPayoffScreen()),
                              ),
                              icon: const Icon(Icons.calculate_outlined,
                                  size: 14),
                              label: const Text('Simulate payoff ↗',
                                  style: TextStyle(fontSize: 11)),
                              style: TextButton.styleFrom(
                                  foregroundColor: Colors.deepPurple,
                                  padding: EdgeInsets.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // D-1: Edit custom payment schedule for a plan
  Future<void> _showEditScheduleDialog(Map<String, dynamic> plan) async {
    final monthsTotal = plan['months_total'] as int;
    final monthly = (plan['monthly_payment'] as num).toDouble();
    // Parse existing schedule or build default
    List<Map<String, dynamic>> schedule = [];
    final existingJson = plan['payment_schedule_json'] as String?;
    if (existingJson != null && existingJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(existingJson) as List;
        schedule = decoded.cast<Map<String, dynamic>>();
      } catch (_) {}
    }
    // Fill in missing periods with default monthly payment
    for (int i = 1; i <= monthsTotal; i++) {
      if (!schedule.any((e) => e['period'] == i)) {
        schedule.add({'period': i, 'amount': monthly});
      }
    }
    schedule.sort((a, b) => (a['period'] as int).compareTo(b['period'] as int));
    // Build controllers
    final controllers = [
      for (final e in schedule)
        TextEditingController(text: (e['amount'] as num).toStringAsFixed(2)),
    ];
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Edit Payment Schedule'),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Set a custom amount for each month. Leave the default to use the standard monthly payment.',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                  const SizedBox(height: 10),
                  ...List.generate(schedule.length, (i) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 70,
                            child: Text('Month ${schedule[i]['period']}:',
                                style: const TextStyle(fontSize: 13)),
                          ),
                          Expanded(
                            child: TextField(
                              controller: controllers[i],
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                              decoration: InputDecoration(
                                prefixText: '₱ ',
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                // Build updated schedule from controllers
                final updated = <Map<String, dynamic>>[];
                for (int i = 0; i < schedule.length; i++) {
                  final val = double.tryParse(
                          controllers[i].text.replaceAll(',', '')) ??
                      monthly;
                  updated.add({'period': schedule[i]['period'], 'amount': val});
                }
                final json = jsonEncode(updated);
                final db = await DBService.getDB();
                await db.update(
                  'installment_plans',
                  {'payment_schedule_json': json},
                  where: 'id = ?',
                  whereArgs: [plan['id']],
                );
                // Push the updated plan (with schedule) to cloud
                try {
                  final rows = await db.query('installment_plans',
                      where: 'id = ?', whereArgs: [plan['id']], limit: 1);
                  if (rows.isNotEmpty) {
                    CloudService.pushDoc('installment_plans', rows.first);
                  }
                } catch (_) {}
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    for (final c in controllers) {
      c.dispose();
    }
  }

  void _showAddPlanDialog({Map<String, dynamic>? existing}) {
    final titleCtrl = TextEditingController(text: existing?['title'] ?? '');
    final providerCtrl =
        TextEditingController(text: existing?['provider'] ?? '');
    final totalCtrl = TextEditingController(
        text: existing != null
            ? (existing['total_amount'] as num).toStringAsFixed(0)
            : '');
    final monthlyCtrl = TextEditingController(
        text: existing != null
            ? (existing['monthly_payment'] as num).toStringAsFixed(0)
            : '');
    final monthsCtrl = TextEditingController(
        text: existing != null
            ? (existing['months_total'] as int).toString()
            : '');
    final interestCtrl = TextEditingController(
        text: existing?['interest_rate'] != null
            ? (existing!['interest_rate'] as num).toStringAsFixed(1)
            : '');
    final notesCtrl = TextEditingController(text: existing?['notes'] ?? '');
    int dueDay = existing?['due_day'] as int? ?? 5;
    String startDate = existing?['start_date'] ??
        DateTime.now().toIso8601String().substring(0, 10);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(existing == null ? "Add Payment Plan" : "Edit Payment Plan",
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              const Text("For ShopeePayLater, GCash GLoan, HomeCredit, etc.",
                  style: TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 16),
              TextField(
                controller: titleCtrl,
                decoration: InputDecoration(
                  labelText: "Plan name",
                  hintText: "e.g. Online Shopping",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: providerCtrl,
                decoration: InputDecoration(
                  labelText: "Provider (optional)",
                  hintText: "e.g. ShopeePayLater, GCash GLoan",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: totalCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: "Total amount",
                        prefixText: "${CurrencyService.symbol} ",
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (v) {
                        final total = double.tryParse(v) ?? 0;
                        final months = int.tryParse(monthsCtrl.text) ?? 0;
                        if (total > 0 && months > 0) {
                          monthlyCtrl.text =
                              (total / months).toStringAsFixed(0);
                          setSheet(() {});
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: monthsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: "Months",
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      onChanged: (v) {
                        final total = double.tryParse(totalCtrl.text) ?? 0;
                        final months = int.tryParse(v) ?? 0;
                        if (total > 0 && months > 0) {
                          monthlyCtrl.text =
                              (total / months).toStringAsFixed(0);
                          setSheet(() {});
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: monthlyCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: "Monthly payment",
                  prefixText: "${CurrencyService.symbol} ",
                  helperText: "Auto-computed from total ÷ months",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Text("Due on the", style: TextStyle(fontSize: 13)),
                  const SizedBox(width: 8),
                  DropdownButton<int>(
                    value: dueDay,
                    items: List.generate(
                        28,
                        (i) => DropdownMenuItem(
                            value: i + 1, child: Text("${i + 1}th"))),
                    onChanged: (v) => setSheet(() => dueDay = v ?? dueDay),
                  ),
                  const SizedBox(width: 8),
                  const Text("of each month", style: TextStyle(fontSize: 13)),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: interestCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: "Interest rate % (optional)",
                  suffixText: "%",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.play_circle_outline, size: 16),
                label: Text("Start date: $startDate"),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: DateTime.tryParse(startDate) ?? DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) {
                    setSheet(() =>
                        startDate = picked.toIso8601String().substring(0, 10));
                  }
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: InputDecoration(
                  labelText: "Notes (optional)",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () async {
                  final title = titleCtrl.text.trim();
                  final total = double.tryParse(totalCtrl.text);
                  final monthly = double.tryParse(monthlyCtrl.text);
                  final months = int.tryParse(monthsCtrl.text);
                  if (title.isEmpty ||
                      total == null ||
                      total <= 0 ||
                      monthly == null ||
                      monthly <= 0 ||
                      months == null ||
                      months <= 0) return;
                  final data = {
                    if (existing != null) 'id': existing['id'],
                    'title': title,
                    'provider': providerCtrl.text.trim().isEmpty
                        ? null
                        : providerCtrl.text.trim(),
                    'total_amount': total,
                    'monthly_payment': monthly,
                    'months_total': months,
                    'months_paid': existing?['months_paid'] ?? 0,
                    'due_day': dueDay,
                    'interest_rate': double.tryParse(interestCtrl.text),
                    'start_date': startDate,
                    'category': 'Bills',
                    'notes': notesCtrl.text.trim().isEmpty
                        ? null
                        : notesCtrl.text.trim(),
                    'created_at': existing?['created_at'] ??
                        DateTime.now().toIso8601String(),
                  };
                  if (existing == null) {
                    final newPlanId =
                        await DBService.insertInstallmentPlan(data);
                    // Generate initial schedule for new plan using the returned ID
                    try {
                      final db = await DBService.getDB();
                      final planRows = await db.query('installment_plans',
                          where: 'id = ?', whereArgs: [newPlanId], limit: 1);
                      if (planRows.isNotEmpty) {
                        await DBService.generateScheduleForPlan(planRows.first);
                      }
                    } catch (e) {
                      debugPrint('Schedule generation failed: $e');
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                          content: Text('Could not generate schedule: $e'),
                          backgroundColor: Colors.red,
                        ));
                      }
                    }
                  } else {
                    await DBService.updateInstallmentPlan(
                        {...data, 'id': existing['id']});
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                },
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                child: Text(existing == null ? "Add Plan" : "Save"),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _logPlanPayment(Map<String, dynamic> plan,
      {bool partial = false, double? periodAmount}) async {
    final monthly = (plan['monthly_payment'] as num).toDouble();
    // Use the per-period custom amount when available; fall back to monthly flat rate
    final defaultAmount = periodAmount ?? monthly;
    final title = plan['title'] as String;
    final provider = plan['provider'] as String?;
    final label = provider != null ? "$title ($provider)" : title;
    final planId = plan['id'] as int;

    // For quick-pay (non-partial), confirm in one step with full sheet
    final amountCtrl =
        TextEditingController(text: defaultAmount.toStringAsFixed(0));
    String payMethod = 'GCash'; // most common for ShopeePayLater/GLoan
    String payDate = DateTime.now().toIso8601String().substring(0, 10);

    final cs = Theme.of(context).colorScheme;

    final confirm = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) => Padding(
          padding: EdgeInsets.fromLTRB(
              24, 20, 24, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(2))),
              ),
              const SizedBox(height: 14),
              Text("Log payment — $label",
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              TextField(
                controller: amountCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: "Amount paid",
                  prefixText: "₱ ",
                  helperText: partial
                      ? "Enter the actual amount you paid this time"
                      : "Full monthly: ${CurrencyService.format(monthly)}",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: payMethod,
                decoration: InputDecoration(
                  labelText: "Paid via",
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                items: const [
                  DropdownMenuItem(value: 'GCash', child: Text("GCash")),
                  DropdownMenuItem(value: 'Maya', child: Text("Maya")),
                  DropdownMenuItem(value: 'Cash', child: Text("Cash")),
                  DropdownMenuItem(
                      value: 'Bank Transfer', child: Text("Bank Transfer")),
                  DropdownMenuItem(
                      value: 'Card', child: Text("Debit/Credit Card")),
                  DropdownMenuItem(
                      value: 'ShopeePay', child: Text("ShopeePay")),
                ],
                onChanged: (v) => setSheet(() => payMethod = v ?? payMethod),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today, size: 16),
                label: Text("Date: $payDate"),
                style: OutlinedButton.styleFrom(
                    side:
                        BorderSide(color: cs.outline.withValues(alpha: 0.35))),
                onPressed: () async {
                  final picked = await showDatePicker(
                    context: ctx,
                    initialDate: DateTime.tryParse(payDate) ?? DateTime.now(),
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 1)),
                  );
                  if (picked != null) {
                    setSheet(() =>
                        payDate = picked.toIso8601String().substring(0, 10));
                  }
                },
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text("Cancel"),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.check, size: 16),
                      label: const Text("Log Payment"),
                      onPressed: () => Navigator.pop(ctx, true),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirm != true || !mounted) return;

    final paidAmount = double.tryParse(amountCtrl.text.trim()) ?? monthly;

    // Lazily generate schedule if missing
    final schedule = await DBService.getScheduleForPlan(planId);
    if (schedule.isEmpty) {
      await DBService.generateScheduleForPlan(plan);
    }

    // Find the target pending period
    final pending = await DBService.getPendingPeriod(planId);
    if (pending == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text("All periods are already paid!"),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ));
      }
      return;
    }

    await DBService.recordPayment(
      planId,
      pending['id'] as int,
      paidAmount,
      paymentMethod: payMethod,
      notes: 'Payment plan installment',
    );

    // Refresh plan data for snackbar messaging
    final db = await DBService.getDB();
    final updatedPlans = await db
        .query('installment_plans', where: 'id = ?', whereArgs: [planId]);
    if (!mounted) return;
    if (updatedPlans.isNotEmpty) {
      final updated = updatedPlans.first;
      final newPaid = updated['months_paid'] as int;
      final monthsTotal = updated['months_total'] as int;
      if (newPaid >= monthsTotal) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              "🎉 $label fully paid off! It's now in the Completed section below."),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
          action: SnackBarAction(
            label: 'Dismiss',
            textColor: Colors.white,
            onPressed: () {},
          ),
        ));
      } else {
        final effectiveDue = ((pending['amount_due'] as num).toDouble() -
                (pending['credit_applied'] as num).toDouble())
            .clamp(0.0, (pending['amount_due'] as num).toDouble());
        final msg = paidAmount < effectiveDue
            ? "Partial payment logged — ${CurrencyService.format(paidAmount)} recorded"
            : "Payment logged ✓ — $newPaid/$monthsTotal months paid";
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(msg),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
    // Clear cached schedule so the card reloads it
    _planSchedules.remove(planId);
    _load();
  }

  Future<void> _showRecordRebateDialog(Map<String, dynamic> plan) async {
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    String rebateType = 'Early Payoff Rebate';
    final types = [
      'Early Payoff Rebate',
      'On-time Payment Cashback',
      'Promo Discount',
      'Other'
    ];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setStateDialog) => AlertDialog(
          title: const Text('Record Rebate'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: amountCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Rebate amount (₱)',
                  prefixText: '₱ ',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: rebateType,
                decoration: const InputDecoration(
                    labelText: 'Rebate type', border: OutlineInputBorder()),
                items: types
                    .map((t) => DropdownMenuItem(
                        value: t,
                        child: Text(t, style: const TextStyle(fontSize: 13))))
                    .toList(),
                onChanged: (v) =>
                    setStateDialog(() => rebateType = v ?? rebateType),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(
                    labelText: 'Note (optional)', border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Save Rebate')),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final amount = double.tryParse(amountCtrl.text) ?? 0;
    if (amount <= 0) return;

    final db = await DBService.getDB();
    final planId = plan['id'] as int;
    final existing = await db
        .query('installment_plans', where: 'id = ?', whereArgs: [planId]);
    if (existing.isEmpty) return;
    final prev = existing.first;
    final newCredit =
        ((prev['credit_balance'] as num?) ?? 0).toDouble() + amount;
    final prevRebate = ((prev['rebate_amount'] as num?) ?? 0).toDouble();
    await db.update(
        'installment_plans',
        {
          'credit_balance': newCredit,
          'rebate_amount': prevRebate + amount,
          'rebate_note': noteCtrl.text.trim().isEmpty
              ? rebateType
              : '${rebateType}: ${noteCtrl.text.trim()}',
        },
        where: 'id = ?',
        whereArgs: [planId]);
    await db.insert('installment_payments', {
      'plan_id': planId,
      'schedule_id': 0,
      'amount': amount,
      'payment_date': DateTime.now().toIso8601String().substring(0, 10),
      'notes': 'Rebate: $rebateType',
      'created_at': DateTime.now().toIso8601String(),
    });
    _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Rebate of ${CurrencyService.format(amount)} recorded — applied to future payments.'),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Future<void> _showEarlyPayoffDialog(Map<String, dynamic> plan) async {
    final planId = plan['id'] as int;
    final monthsPaid = plan['months_paid'] as int;
    final monthsTotal = plan['months_total'] as int;
    final monthly = (plan['monthly_payment'] as num).toDouble();
    final total = (plan['total_amount'] as num).toDouble();
    final interestRate = (plan['interest_rate'] as num?)?.toDouble() ?? 0;

    final remaining = ((monthsTotal - monthsPaid) * monthly).clamp(0.0, total);
    final remainingPeriods = monthsTotal - monthsPaid;

    // Rule of 78s interest rebate calculation
    double totalInterest = 0;
    if (interestRate > 0) {
      totalInterest = total * (interestRate / 100) * (monthsTotal / 12);
    }
    double rebate = 0;
    if (totalInterest > 0 && remainingPeriods > 0 && monthsTotal > 0) {
      rebate = totalInterest *
          (remainingPeriods * (remainingPeriods + 1)) /
          (monthsTotal * (monthsTotal + 1));
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Pay Off Now'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Remaining balance: ${CurrencyService.format(remaining)}'),
            const SizedBox(height: 8),
            if (rebate > 0) ...[
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.green.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(children: [
                  const Icon(Icons.savings_outlined,
                      color: Colors.green, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(
                    "You'd save ${CurrencyService.format(rebate)} in interest if you pay off now (Rule of 78s estimate)",
                    style: const TextStyle(fontSize: 13, color: Colors.green),
                  )),
                ]),
              ),
              const SizedBox(height: 8),
            ],
            Text(
                'This will mark all $remainingPeriods remaining period${remainingPeriods == 1 ? '' : 's'} as paid.'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.purple),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirm Payoff',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final db = await DBService.getDB();
    // Mark all pending schedule rows as paid
    final scheduleRows = await db.query('installment_schedule',
        where: "plan_id = ? AND status != 'paid'", whereArgs: [planId]);
    for (final row in scheduleRows) {
      await db.update('installment_schedule',
          {'status': 'paid', 'amount_paid': row['amount_due']},
          where: 'id = ?', whereArgs: [row['id']]);
    }
    final existing = await db
        .query('installment_plans', where: 'id = ?', whereArgs: [planId]);
    final prevRebate = existing.isNotEmpty
        ? ((existing.first['rebate_amount'] as num?) ?? 0).toDouble()
        : 0.0;
    await db.update(
        'installment_plans',
        {
          'months_paid': monthsTotal,
          'credit_balance': rebate,
          'rebate_amount': prevRebate + rebate,
          'rebate_note': 'Early payoff — Rule of 78s rebate',
        },
        where: 'id = ?',
        whereArgs: [planId]);
    await db.insert('installment_payments', {
      'plan_id': planId,
      'schedule_id': 0,
      'amount': remaining,
      'payment_date': DateTime.now().toIso8601String().substring(0, 10),
      'notes': 'Early payoff — full balance cleared',
      'created_at': DateTime.now().toIso8601String(),
    });
    _load();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(rebate > 0
            ? '🎉 Plan paid off! Saved ${CurrencyService.format(rebate)} in interest.'
            : '🎉 Plan fully paid off!'),
        backgroundColor: Colors.green,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
    }
  }

  Widget _buildPlansTab() {
    final cs = Theme.of(context).colorScheme;
    if (_plans.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          children: [
            SizedBox(
              height: MediaQuery.of(context).size.height * 0.5,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.credit_score_outlined,
                        size: 64, color: Colors.grey[300]),
                    const SizedBox(height: 12),
                    const Text("No payment plans yet.",
                        style: TextStyle(color: Colors.grey)),
                    const SizedBox(height: 8),
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 40),
                      child: Text(
                        "Track ShopeePayLater, GCash GLoan, HomeCredit, and other fixed monthly payment plans.",
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Colors.grey, fontSize: 12, height: 1.5),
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

    final activePlans = _plans
        .where((p) => (p['months_paid'] as int) < (p['months_total'] as int))
        .toList();
    final donePlans = _plans
        .where((p) => (p['months_paid'] as int) >= (p['months_total'] as int))
        .toList();

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
            16, 8, 16, 80 + MediaQuery.of(context).viewPadding.bottom),
        children: [
          // Auto-archive banner — shows when any plan is fully paid
          if (donePlans.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.green.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
              ),
              child: Row(children: [
                const Text('🎉', style: TextStyle(fontSize: 18)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${donePlans.length} plan${donePlans.length == 1 ? '' : 's'} fully paid! Scroll down to archive.',
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ),
              ]),
            ),
          if (activePlans.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8, top: 4),
              child: Text("Active (${activePlans.length})",
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey[600])),
            ),
            ...activePlans.map((p) => _buildPlanCard(p, cs)),
          ],
          if (donePlans.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8, top: 12),
              child: Text("Completed (${donePlans.length})",
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey[600])),
            ),
            ...donePlans.map((p) => _buildPlanCard(p, cs)),
          ],
        ],
      ),
    );
  }

  Widget _buildPlanCard(Map<String, dynamic> p, ColorScheme cs) {
    final monthsPaid = p['months_paid'] as int;
    final monthsTotal = p['months_total'] as int;
    final monthly = (p['monthly_payment'] as num).toDouble();
    final total = (p['total_amount'] as num).toDouble();
    final remaining = ((monthsTotal - monthsPaid) * monthly).clamp(0.0, total);
    final ratio = (monthsPaid / monthsTotal).clamp(0.0, 1.0);
    final done = monthsPaid >= monthsTotal;
    final provider = p['provider'] as String?;
    final dueDay = p['due_day'] as int? ?? 5;
    final interestRate = (p['interest_rate'] as num?)?.toDouble();
    final planId = p['id'] as int;

    final now = DateTime.now();
    DateTime nextDue = DateTime(now.year, now.month, dueDay);
    if (nextDue.isBefore(now))
      nextDue = DateTime(now.year, now.month + 1, dueDay);
    final daysUntil = nextDue.difference(now).inDays;

    String? interestStr;
    if (interestRate != null && interestRate > 0 && !done) {
      final totalInterest = remaining * (interestRate / 100);
      interestStr = "≈ ${CurrencyService.format(totalInterest)} total interest";
    }
    final isExpanded = _planExpanded[planId] ?? false;
    // D-1: resolve per-period amount for the current period (monthsPaid + 1)
    double currentPeriodAmount = monthly;
    final scheduleJson = p['payment_schedule_json'] as String?;
    bool hasCustomSchedule = false;
    if (scheduleJson != null && scheduleJson.isNotEmpty) {
      try {
        final schedule =
            (jsonDecode(scheduleJson) as List).cast<Map<String, dynamic>>();
        final currentPeriod = monthsPaid + 1;
        final entry = schedule.firstWhere(
          (e) => e['period'] == currentPeriod,
          orElse: () => <String, dynamic>{},
        );
        if (entry.isNotEmpty && entry['amount'] != null) {
          currentPeriodAmount = (entry['amount'] as num).toDouble();
          hasCustomSchedule = true;
        }
      } catch (_) {}
    }
    return Card(
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (done)
                            const Icon(Icons.check_circle,
                                color: Colors.green, size: 16),
                          if (done) const SizedBox(width: 4),
                          Expanded(
                            child: Text(p['title'] as String,
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                      if (provider != null)
                        Text(provider,
                            style: TextStyle(
                                fontSize: 12,
                                color: cs.onSurface.withValues(alpha: 0.55))),
                    ],
                  ),
                ),
                if (!done) const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.edit, size: 16),
                  onPressed: () => _showAddPlanDialog(existing: p),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                // D-1: Edit payment schedule
                IconButton(
                  icon: const Icon(Icons.calendar_month_outlined, size: 16),
                  tooltip: "Edit Schedule",
                  onPressed: () => _showEditScheduleDialog(p),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      size: 16, color: Colors.grey),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text("Delete Plan"),
                        content: Text(
                            "Delete \"${p['title']}\"? Payment history will also be removed."),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: const Text("Cancel"),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: const Text("Delete",
                                style: TextStyle(color: Colors.red)),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      await DBService.deleteInstallmentPlan(planId);
                      _planSchedules.remove(planId);
                      _planExpanded.remove(planId);
                      _load();
                    }
                  },
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 6,
                backgroundColor: cs.surfaceContainerHighest,
                valueColor:
                    AlwaysStoppedAnimation(done ? Colors.green : Colors.purple),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  done
                      ? "Fully paid ✓"
                      : "$monthsPaid / $monthsTotal months paid",
                  style: TextStyle(
                      fontSize: 12,
                      color: done
                          ? Colors.green
                          : cs.onSurface.withValues(alpha: 0.6)),
                ),
                Text(
                  done
                      ? CurrencyService.format(total)
                      : hasCustomSchedule
                          ? "${CurrencyService.format(currentPeriodAmount)}/mo (custom)"
                          : "${CurrencyService.format(monthly)}/mo",
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ],
            ),
            if (!done) ...[
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    "${CurrencyService.format(remaining)} remaining",
                    style: TextStyle(
                        fontSize: 11,
                        color: cs.onSurface.withValues(alpha: 0.5)),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: (daysUntil < 0
                              ? Colors.red
                              : daysUntil <= 3
                                  ? Colors.orange
                                  : Colors.green)
                          .withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      daysUntil < 0
                          ? "⚠️ Overdue — ${DateFormat('MMM d').format(nextDue)}"
                          : daysUntil == 0
                              ? "📅 Due TODAY — ${DateFormat('MMM d').format(nextDue)}"
                              : "📅 ${DateFormat('MMM d').format(nextDue)} ($daysUntil days)",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: daysUntil < 0
                            ? Colors.red
                            : daysUntil <= 3
                                ? Colors.orange
                                : Colors.green[700],
                      ),
                    ),
                  ),
                ],
              ),
              if (interestStr != null)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(interestStr,
                      style:
                          TextStyle(fontSize: 11, color: Colors.orange[700])),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      icon: const Icon(Icons.bolt, size: 14),
                      label: Text(
                        "Pay ${CurrencyService.format(currentPeriodAmount)}",
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: () =>
                          _logPlanPayment(p, periodAmount: currentPeriodAmount),
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            daysUntil < 0 ? Colors.red : Colors.green,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.edit_outlined, size: 14),
                    label:
                        const Text("Partial", style: TextStyle(fontSize: 12)),
                    onPressed: () => _logPlanPayment(p,
                        partial: true, periodAmount: currentPeriodAmount),
                    style: OutlinedButton.styleFrom(
                      side:
                          BorderSide(color: cs.outline.withValues(alpha: 0.4)),
                      padding: const EdgeInsets.symmetric(
                          vertical: 8, horizontal: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Rebate / Early Payoff row
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.card_giftcard_outlined, size: 14),
                      label: const Text("Record Rebate",
                          style: TextStyle(fontSize: 12)),
                      onPressed: () => _showRecordRebateDialog(p),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: Colors.green.withValues(alpha: 0.5)),
                        foregroundColor: Colors.green[700],
                        padding: const EdgeInsets.symmetric(
                            vertical: 8, horizontal: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.payments_outlined, size: 14),
                      label: const Text("Pay Off Now",
                          style: TextStyle(fontSize: 12)),
                      onPressed: () => _showEarlyPayoffDialog(p),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: Colors.purple.withValues(alpha: 0.5)),
                        foregroundColor: Colors.purple[700],
                        padding: const EdgeInsets.symmetric(
                            vertical: 8, horizontal: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            // Schedule expansion toggle
            const SizedBox(height: 6),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () async {
                final expanding = !isExpanded;
                setState(() => _planExpanded[planId] = expanding);
                if (expanding && !_planSchedules.containsKey(planId)) {
                  // Lazily generate if empty
                  var rows = await DBService.getScheduleForPlan(planId);
                  if (rows.isEmpty) {
                    await DBService.generateScheduleForPlan(p);
                    rows = await DBService.getScheduleForPlan(planId);
                  }
                  if (mounted) setState(() => _planSchedules[planId] = rows);
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(
                      isExpanded ? Icons.expand_less : Icons.expand_more,
                      size: 16,
                      color: cs.onSurface.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isExpanded ? "Hide schedule" : "Show schedule",
                      style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.55)),
                    ),
                  ],
                ),
              ),
            ),
            if (isExpanded) _buildScheduleSection(planId, cs),
          ],
        ),
      ),
    );
  }

  Widget _buildScheduleSection(int planId, ColorScheme cs) {
    final rows = _planSchedules[planId];
    if (rows == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text("No schedule generated yet.",
            style: TextStyle(
                fontSize: 12, color: cs.onSurface.withValues(alpha: 0.5))),
      );
    }

    Widget statusBadge(String status) {
      final Color color;
      switch (status) {
        case 'paid':
          color = Colors.green;
          break;
        case 'partial':
          color = Colors.orange;
          break;
        case 'pending':
          color = Colors.grey;
          break;
        default:
          assert(false, 'Unexpected installment status: $status');
          color = Colors.grey;
      }
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          status,
          style: TextStyle(
              fontSize: 10, fontWeight: FontWeight.w600, color: color),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 16),
        // Header row
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              SizedBox(
                  width: 32,
                  child: Text("#",
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface.withValues(alpha: 0.5)))),
              Expanded(
                  child: Text("Due Date",
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface.withValues(alpha: 0.5)))),
              SizedBox(
                  width: 70,
                  child: Text("Due",
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface.withValues(alpha: 0.5)))),
              SizedBox(
                  width: 70,
                  child: Text("Paid",
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurface.withValues(alpha: 0.5)))),
              const SizedBox(width: 60),
            ],
          ),
        ),
        ...rows.map((row) {
          final periodIndex = row['period_index'] as int;
          final dueDate = row['due_date'] as String;
          final amountDue = (row['amount_due'] as num).toDouble();
          final amountPaid = (row['amount_paid'] as num).toDouble();
          final creditApplied = (row['credit_applied'] as num).toDouble();
          final status = row['status'] as String;
          final rowId = row['id'] as int;
          final isEditable = status == 'pending' || status == 'partial';

          String dueDateDisplay;
          try {
            dueDateDisplay =
                DateFormat('MMM d, y').format(DateTime.parse(dueDate));
          } catch (_) {
            dueDateDisplay = dueDate;
          }

          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                SizedBox(
                    width: 32,
                    child: Text('$periodIndex',
                        style: const TextStyle(fontSize: 12))),
                Expanded(
                    child: Text(dueDateDisplay,
                        style: const TextStyle(fontSize: 11))),
                SizedBox(
                  width: 70,
                  child: GestureDetector(
                    onTap: isEditable
                        ? () async {
                            final ctrl = TextEditingController(
                                text: amountDue.toStringAsFixed(0));
                            final result = await showDialog<double>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: Text("Edit Period $periodIndex Amount"),
                                content: TextField(
                                  controller: ctrl,
                                  keyboardType: TextInputType.number,
                                  autofocus: true,
                                  decoration: const InputDecoration(
                                    labelText: "New amount due",
                                    prefixText: "₱ ",
                                  ),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: const Text("Cancel"),
                                  ),
                                  ElevatedButton(
                                    onPressed: () {
                                      final v = double.tryParse(ctrl.text);
                                      if (v != null && v > 0) {
                                        Navigator.pop(ctx, v);
                                      }
                                    },
                                    child: const Text("Save"),
                                  ),
                                ],
                              ),
                            );
                            if (result != null) {
                              await DBService.updateSchedulePeriodAmount(
                                  rowId, result);
                              final updated =
                                  await DBService.getScheduleForPlan(planId);
                              if (mounted) {
                                setState(
                                    () => _planSchedules[planId] = updated);
                              }
                            }
                          }
                        : null,
                    child: Text(
                      CurrencyService.format(amountDue),
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 11,
                        color: isEditable
                            ? Colors.purple
                            : cs.onSurface.withValues(alpha: 0.7),
                        decoration:
                            isEditable ? TextDecoration.underline : null,
                      ),
                    ),
                  ),
                ),
                SizedBox(
                    width: 70,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          CurrencyService.format(amountPaid),
                          textAlign: TextAlign.right,
                          style: const TextStyle(fontSize: 11),
                        ),
                        if (creditApplied > 0)
                          Text(
                            '-${CurrencyService.format(creditApplied)} cr',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                                fontSize: 9, color: Colors.teal),
                          ),
                      ],
                    )),
                SizedBox(width: 60, child: statusBadge(status)),
              ],
            ),
          );
        }),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppLocalizations.of(context)!.debtScreenTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: PesoMascot(
              size: 30,
              mood: PesoMood.worried,
              tapMood: PesoMood.happy,
              idleSpeeches: PesoVoiceService.getAll(PesoContext.idleDebts),
              onTap: () {
                PesoSoundService.playTalk();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoContextService.getTip(screen: 'debts')),
                ));
              },
              onLongPress: () {
                PesoSoundService.playCelebrate();
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  behavior: SnackBarBehavior.floating,
                  duration: const Duration(seconds: 4),
                  content: Text(PesoVoiceService.get(PesoContext.holdGreeting)),
                ));
              },
            ),
          ),
          const InfoButton(
            title: "Debts & Lending",
            body:
                "Track money you owe others (I Owe tab) and money others owe you (Owed to Me tab).\n\n"
                "• Set a due date to get a reminder notification 7 days before\n"
                "• Tap 'Pay' to record partial or full payments\n"
                "• The progress bar shows how much has been paid\n"
                "• Payment Plans tab — track ShopeePayLater, GCash GLoan, HomeCredit, and any fixed monthly installment plan",
          ),
          // GROUP 8: Ask Peso for debt payoff help
          IconButton(
            icon: const Icon(Icons.smart_toy_outlined),
            tooltip: 'Ask Peso about debt',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const AIScreen(
                  initialMessage: 'Help me plan to pay off my debts faster',
                ),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.credit_score_outlined),
            tooltip: "Payment Plans",
            onPressed: () {
              // Jump to Plans tab
              _tabs.animateTo(2);
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: "I Owe", icon: Icon(Icons.arrow_upward, size: 16)),
            Tab(text: "Owed to Me", icon: Icon(Icons.arrow_downward, size: 16)),
            Tab(
                text: "Plans",
                icon: Icon(Icons.credit_score_outlined, size: 16)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_debt',
        onPressed: () {
          if (_tabs.index == 2) {
            _showAddPlanDialog();
          } else {
            _showAddDialog(defaultType: _tabs.index == 0 ? 'owe' : 'lent');
          }
        },
        icon: const Icon(Icons.add),
        label: Text(AppLocalizations.of(context)!.add),
      ),
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator())
              : TabBarView(
                  controller: _tabs,
                  children: [
                    _buildList(_owe, "Nothing owed yet.", Colors.redAccent),
                    _buildList(_lent, "Nothing lent out yet.", Colors.green),
                    _buildPlansTab(),
                  ],
                ),
          PesoScreenTip(
            screenKey: 'tip_debts',
            tipText:
                'Track what you owe AND what\'s owed to you — I\'ll remind you before due dates! 💳',
            mood: PesoMood.winking,
          ),
        ],
      ),
    );
  }
}
