import 'dart:io';
import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import '../models/expense.dart';
import '../models/price_data.dart';
import '../services/db_service.dart';
import '../services/currency_service.dart';
import '../services/category_service.dart';
import '../services/price_intelligence_service.dart';
import '../widgets/info_button.dart';
import '../widgets/peso_mascot.dart';
import 'package:image_picker/image_picker.dart';

const _paymentMethods = [
  'Cash',
  'GCash',
  'Maya',
  'GrabPay',
  'ShopeePay',
  'Debit Card',
  'Credit Card',
  'Bank Transfer',
  'Others',
];

class EditExpenseScreen extends StatefulWidget {
  final Expense expense;
  const EditExpenseScreen({super.key, required this.expense});

  @override
  State<EditExpenseScreen> createState() => _EditExpenseScreenState();
}

class _EditExpenseScreenState extends State<EditExpenseScreen> {
  late final TextEditingController _amountCtrl;
  late final TextEditingController _itemNameCtrl;
  late final TextEditingController _shopNameCtrl;
  late final TextEditingController _notesCtrl;
  late String _selectedCategory;
  late String _selectedPayment;
  late bool _isWant;
  bool _saving = false;
  List<String> _categories = CategoryService.builtIn;
  String? _photoPath;
  List<String> _tags = [];
  final _tagInputCtrl = TextEditingController();
  late DateTime _selectedDate;
  late TimeOfDay _selectedTime;
  // E-6: Splits loaded for read-only display
  List<Map<String, dynamic>> _existingSplits = [];

  @override
  void initState() {
    super.initState();
    final amt = widget.expense.amount;
    _amountCtrl = TextEditingController(
        text: amt == amt.truncateToDouble()
            ? amt.toStringAsFixed(0)
            : amt.toStringAsFixed(2));
    _itemNameCtrl = TextEditingController(text: widget.expense.itemName);
    _shopNameCtrl = TextEditingController(text: widget.expense.shopName ?? '');
    _notesCtrl = TextEditingController(text: widget.expense.notes ?? '');
    _selectedCategory = widget.expense.category;
    _selectedPayment = widget.expense.paymentMethod ?? 'Cash';
    _isWant = (widget.expense.isWant ?? false);
    _photoPath = widget.expense.photoPath;
    // Parse date and time from expense
    try {
      _selectedDate = DateTime.parse(widget.expense.date);
    } catch (_) {
      _selectedDate = DateTime.now();
    }
    if (widget.expense.time != null && widget.expense.time!.isNotEmpty) {
      try {
        final parts = widget.expense.time!.split(':');
        _selectedTime = TimeOfDay(
          hour: int.parse(parts[0]),
          minute: int.parse(parts[1]),
        );
      } catch (_) {
        _selectedTime = TimeOfDay.now();
      }
    } else {
      _selectedTime = TimeOfDay.now();
    }
    // Load existing tags
    final existingTags = widget.expense.tags ?? '';
    _tags = existingTags.isNotEmpty
        ? existingTags.split(',').where((t) => t.isNotEmpty).toList()
        : [];
    _loadCategories();
    _loadSplits();
  }

  Future<void> _loadSplits() async {
    final id = widget.expense.id;
    if (id == null) return;
    try {
      final splits = await DBService.getExpenseSplits(id);
      if (mounted) setState(() => _existingSplits = splits);
    } catch (_) {}
  }

  Future<void> _loadCategories() async {
    final cats = await CategoryService.getAll();
    if (mounted) {
      setState(() {
        _categories = cats;
        // If expense has a category not in list (e.g. old custom), keep it
        if (!_categories.contains(_selectedCategory)) {
          _categories = [..._categories, _selectedCategory];
        }
      });
    }
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _itemNameCtrl.dispose();
    _shopNameCtrl.dispose();
    _notesCtrl.dispose();
    _tagInputCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = double.tryParse(_amountCtrl.text.trim());
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text("Enter a valid amount.")));
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = widget.expense.copyWith(
        itemName: _itemNameCtrl.text.trim(),
        amount: amount,
        category: _selectedCategory,
        paymentMethod: _selectedPayment,
        shopName: _shopNameCtrl.text.trim().isEmpty
            ? null
            : _shopNameCtrl.text.trim(),
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        isWant: _isWant,
        photoPath: _photoPath,
        tags: _tags.isEmpty ? null : _tags.join(','),
        date: _selectedDate.toIso8601String().substring(0, 10),
        time:
            '${_selectedTime.hour.toString().padLeft(2, '0')}:${_selectedTime.minute.toString().padLeft(2, '0')}:00',
      );
      await DBService.updateExpense(updated);

      // E-3: Show "Edit history" snackbar button after save
      if (mounted) {
        final expId = widget.expense.id;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text("Expense updated"),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          action: expId != null
              ? SnackBarAction(
                  label: "Edit history",
                  onPressed: () => _showEditHistory(expId),
                )
              : null,
        ));
      }

      // Wallet adjustment: if the expense was linked to a wallet and the
      // amount changed, adjust the wallet balance by the delta.
      try {
        final db = await DBService.getDB();
        final rows = await db
            .query('expenses', where: 'id = ?', whereArgs: [widget.expense.id]);
        if (rows.isNotEmpty) {
          final walletId = rows.first['wallet_id'] as int?;
          final oldDeducted =
              (rows.first['wallet_deducted'] as num?)?.toDouble() ?? 0;
          if (walletId != null && oldDeducted > 0 && amount != oldDeducted) {
            final wallets = await db
                .query('wallets', where: 'id = ?', whereArgs: [walletId]);
            if (wallets.isNotEmpty) {
              final currentBalance =
                  (wallets.first['balance'] as num).toDouble();
              final delta = amount - oldDeducted;
              final itemName = updated.itemName.isNotEmpty
                  ? updated.itemName
                  : updated.category;
              await DBService.setWalletBalance(walletId, currentBalance - delta,
                  reason: 'Expense edited: $itemName',
                  source: 'edit_adjustment');
              await DBService.linkExpenseToWallet(
                  widget.expense.id!, walletId, amount);
            }
          }
        }
      } catch (_) {}

      // UD-4b: If category changed, offer to create an auto-categorization rule
      if (widget.expense.category != _selectedCategory &&
          widget.expense.itemName.isNotEmpty &&
          mounted) {
        final keyword = widget.expense.itemName.toLowerCase().split(' ').first;
        if (keyword.length >= 3) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Add rule: "$keyword" → $_selectedCategory?'),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: "Add Rule",
              onPressed: () async {
                await DBService.insertCategoryRule(keyword, _selectedCategory);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text("Rule added ✓"),
                    backgroundColor: Colors.green,
                    behavior: SnackBarBehavior.floating,
                  ));
                }
              },
            ),
          ));
          if (mounted) Navigator.pop(context, true);
          return;
        }
      }
      // Screen stays open to let the user tap the Edit history snackbar action.
      // User navigates back manually.
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text("Failed to save: $e")));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ignore: prefer_const_constructors
            PesoMascot(size: 22, mood: PesoMood.neutral),
            const SizedBox(width: 8),
            const Text('Edit Expense'),
          ],
        ),
        actions: const [
          InfoButton(
            title: "Edit Expense",
            body: "Update any field on this expense.\n\n"
                "Changes are saved immediately to your local database and synced to the cloud.\n\n"
                "Correcting the category here can also create an auto-rule so future similar expenses are categorized automatically.",
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── PRICE TREND CHART ─────────────────────────────────────────
            FutureBuilder<List<Expense>>(
              future: DBService.getExpenses(),
              builder: (_, snap) {
                if (!snap.hasData) return const SizedBox.shrink();
                final name = widget.expense.itemName.toLowerCase().trim();
                final history = snap.data!
                    .where((e) =>
                        e.itemName.toLowerCase().trim() == name && e.amount > 0)
                    .toList()
                  ..sort((a, b) => a.date.compareTo(b.date));
                if (history.length < 2) return const SizedBox.shrink();
                final spots = history
                    .asMap()
                    .entries
                    .map((e) => FlSpot(e.key.toDouble(), e.value.amount))
                    .toList();
                final minY = history
                    .map((e) => e.amount)
                    .reduce((a, b) => a < b ? a : b);
                final maxY = history
                    .map((e) => e.amount)
                    .reduce((a, b) => a > b ? a : b);
                final cs = Theme.of(context).colorScheme;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "Price history for \"${widget.expense.itemName}\" (${history.length} entries)",
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 80,
                          child: LineChart(LineChartData(
                            gridData: const FlGridData(show: false),
                            borderData: FlBorderData(show: false),
                            titlesData: FlTitlesData(
                              leftTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 40,
                                getTitlesWidget: (v, _) => Text(
                                  '₱${v.toStringAsFixed(0)}',
                                  style: const TextStyle(fontSize: 9),
                                ),
                              )),
                              rightTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                  sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 18,
                                getTitlesWidget: (v, _) {
                                  final idx = v.toInt();
                                  if (idx < 0 || idx >= history.length)
                                    return const SizedBox.shrink();
                                  return Text(
                                    history[idx].date.substring(5),
                                    style: const TextStyle(fontSize: 8),
                                  );
                                },
                                interval: history.length > 6
                                    ? (history.length / 4).ceilToDouble()
                                    : 1,
                              )),
                            ),
                            minY: (minY * 0.9).floorToDouble(),
                            maxY: (maxY * 1.1).ceilToDouble(),
                            lineBarsData: [
                              LineChartBarData(
                                spots: spots,
                                isCurved: true,
                                color: cs.primary,
                                barWidth: 2,
                                dotData: FlDotData(
                                  show: true,
                                  getDotPainter: (_, __, ___, ____) =>
                                      FlDotCirclePainter(
                                          radius: 3,
                                          color: cs.primary,
                                          strokeWidth: 0),
                                ),
                                belowBarData: BarAreaData(
                                  show: true,
                                  color: cs.primary.withValues(alpha: 0.08),
                                ),
                              ),
                            ],
                          )),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            _field(_itemNameCtrl, "Item Name", Icons.label_outline),
            const SizedBox(height: 14),
            _field(_amountCtrl, "Amount (${CurrencyService.symbol})",
                Icons.attach_money,
                type: const TextInputType.numberWithOptions(decimal: true)),
            const SizedBox(height: 14),
            // Date & Time picker row
            _buildDateTimeRow(),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _categories.contains(_selectedCategory)
                  ? _selectedCategory
                  : _categories.first,
              decoration: _deco("Category", Icons.category),
              items: _categories
                  .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                  .toList(),
              onChanged: (v) => setState(() => _selectedCategory = v!),
            ),
            const SizedBox(height: 14),
            // Want vs Need toggle
            Row(
              children: [
                const Icon(Icons.label_outline, size: 18, color: Colors.grey),
                const SizedBox(width: 8),
                const Text("Tag:",
                    style: TextStyle(color: Colors.grey, fontSize: 13)),
                const SizedBox(width: 12),
                ChoiceChip(
                  label: const Text("Need"),
                  selected: !_isWant,
                  onSelected: (_) => setState(() => _isWant = false),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: const Text("Want"),
                  selected: _isWant,
                  onSelected: (_) => setState(() => _isWant = true),
                ),
              ],
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String>(
              initialValue: _selectedPayment,
              decoration: _deco("Payment Method", Icons.payment),
              items: _paymentMethods
                  .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                  .toList(),
              onChanged: (v) => setState(() => _selectedPayment = v!),
            ),
            const SizedBox(height: 14),
            _field(_shopNameCtrl, "Shop / Restaurant (optional)",
                Icons.store_outlined),
            const SizedBox(height: 14),
            _field(_notesCtrl, "Notes (optional)", Icons.notes),
            const SizedBox(height: 16),
            // Photo attachment
            _buildPhotoSection(),
            const SizedBox(height: 12),
            // Price comparison button (if photo exists)
            if (_photoPath != null) _buildPriceComparisonButton(),
            if (_photoPath != null) const SizedBox(height: 12),
            // Tags
            _buildTagsSection(),
            // E-6: Show read-only splits breakdown if this is a split expense
            if (_existingSplits.isNotEmpty) ...[
              const SizedBox(height: 16),
              _buildSplitsReadonly(),
            ],
            const SizedBox(height: 24),
            ElevatedButton.icon(
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save),
              label: const Text("Save Changes"),
              onPressed: _saving ? null : _save,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDateTimeRow() {
    final dateStr = DateFormat('MMM d, yyyy').format(_selectedDate);
    final timeStr = _selectedTime.format(context);
    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: _pickDate,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: _deco("Date", Icons.calendar_today),
              child: Text(dateStr, style: const TextStyle(fontSize: 15)),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: InkWell(
            onTap: _pickTime,
            borderRadius: BorderRadius.circular(12),
            child: InputDecorator(
              decoration: _deco("Time", Icons.access_time),
              child: Text(timeStr, style: const TextStyle(fontSize: 15)),
            ),
          ),
        ),
      ],
    );
  }

  // E-3: Show edit history bottom sheet for this expense
  Future<void> _showEditHistory(int expenseId) async {
    final history = await DBService.getExpenseEditHistory(expenseId);
    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.5,
          minChildSize: 0.3,
          maxChildSize: 0.85,
          expand: false,
          builder: (_, scrollCtrl) => Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                        color: Colors.grey[300],
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(Icons.history, size: 18),
                    const SizedBox(width: 8),
                    const Text('Edit History',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    const Spacer(),
                    Text(
                        '${history.length} change${history.length == 1 ? '' : 's'}',
                        style:
                            TextStyle(fontSize: 12, color: Colors.grey[600])),
                  ],
                ),
                const SizedBox(height: 10),
                if (history.isEmpty)
                  const Expanded(
                    child: Center(
                      child: Text('No edits recorded yet.',
                          style: TextStyle(color: Colors.grey)),
                    ),
                  )
                else
                  Expanded(
                    child: ListView.separated(
                      controller: scrollCtrl,
                      itemCount: history.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final row = history[i];
                        final field = row['field_name'] as String? ?? '';
                        final oldVal = row['old_value'] as String? ?? '—';
                        final newVal = row['new_value'] as String? ?? '—';
                        final ts = row['timestamp'] as String? ?? '';
                        final dt = DateTime.tryParse(ts);
                        final formatted = dt != null
                            ? DateFormat('MMM d, yyyy · h:mm a')
                                .format(dt.toLocal())
                            : ts;
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Text(field,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13)),
                                  const Spacer(),
                                  Text(formatted,
                                      style: const TextStyle(
                                          fontSize: 11, color: Colors.grey)),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(oldVal,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.red,
                                            decoration:
                                                TextDecoration.lineThrough)),
                                  ),
                                  const Icon(Icons.arrow_forward,
                                      size: 14, color: Colors.grey),
                                  Expanded(
                                    child: Text(newVal,
                                        textAlign: TextAlign.end,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            color: Colors.green,
                                            fontWeight: FontWeight.w500)),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (picked != null && mounted) {
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime,
    );
    if (picked != null && mounted) {
      setState(() => _selectedTime = picked);
    }
  }

  Widget _field(TextEditingController ctrl, String label, IconData icon,
      {TextInputType? type}) {
    return TextField(
      controller: ctrl,
      keyboardType: type,
      decoration: _deco(label, icon),
    );
  }

  Future<void> _pickPhoto() async {
    final picker = ImagePicker();
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt),
              title: const Text("Take photo"),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text("Choose from gallery"),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            if (_photoPath != null)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: Colors.red),
                title: const Text("Remove photo",
                    style: TextStyle(color: Colors.red)),
                onTap: () {
                  setState(() => _photoPath = null);
                  Navigator.pop(context);
                },
              ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final file = await picker.pickImage(
          source: source, maxWidth: 1200, imageQuality: 85);
      if (file != null && mounted) setState(() => _photoPath = file.path);
    } catch (_) {}
  }

  Widget _buildPhotoSection() {
    if (_photoPath != null) {
      return GestureDetector(
        onTap: _pickPhoto,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            children: [
              Image.file(File(_photoPath!),
                  height: 120, width: double.infinity, fit: BoxFit.cover),
              Positioned(
                top: 6,
                right: 6,
                child: GestureDetector(
                  onTap: () => setState(() => _photoPath = null),
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                        color: Colors.black54, shape: BoxShape.circle),
                    child:
                        const Icon(Icons.close, color: Colors.white, size: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      icon: const Icon(Icons.attach_file, size: 18),
      label: const Text("Attach receipt photo (optional)"),
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: _pickPhoto,
    );
  }

  Widget _buildPriceComparisonButton() {
    return OutlinedButton.icon(
      icon: const Icon(Icons.compare_arrows, size: 18),
      label: const Text("View Price Comparison"),
      style: OutlinedButton.styleFrom(
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      onPressed: _showPriceComparison,
    );
  }

  Future<void> _showPriceComparison() async {
    final productName = _itemNameCtrl.text.trim();
    if (productName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Enter a product name first")),
      );
      return;
    }

    final comparisons =
        await PriceIntelligenceService.findPriceComparisons(productName);

    if (!mounted) return;

    if (comparisons.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("No price data found for this product")),
      );
      return;
    }

    showModalBottomSheet(
      context: context,
      builder: (context) => _buildPriceComparisonSheet(comparisons),
    );
  }

  Widget _buildPriceComparisonSheet(List<PriceData> prices) {
    return Container(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.compare_arrows),
              const SizedBox(width: 8),
              const Text(
                "Price Comparison",
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: prices.length,
              itemBuilder: (context, index) {
                final price = prices[index];
                final isLowest = index == 0;
                return Card(
                  color: isLowest ? Colors.green.withValues(alpha: 0.1) : null,
                  child: ListTile(
                    leading: Icon(
                      isLowest ? Icons.star : Icons.store,
                      color: isLowest ? Colors.green : null,
                    ),
                    title: Text(price.productName),
                    subtitle: Text(
                      '${price.storeName ?? "Unknown Store"} • ${DateFormat('MMM d, yyyy').format(price.date)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                    trailing: Text(
                      CurrencyService.format(price.price),
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight:
                            isLowest ? FontWeight.bold : FontWeight.normal,
                        color: isLowest ? Colors.green : null,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Close"),
            ),
          ),
        ],
      ),
    );
  }

  // E-6: Read-only splits breakdown shown when editing a split expense
  Widget _buildSplitsReadonly() {
    final cs = Theme.of(context).colorScheme;
    return ExpansionTile(
      initiallyExpanded: true,
      leading: const Icon(Icons.call_split, color: Colors.purple, size: 20),
      title: const Text(
        'Split Expense Breakdown',
        style: TextStyle(
            fontWeight: FontWeight.w600, fontSize: 14, color: Colors.purple),
      ),
      subtitle: Text(
        '${_existingSplits.length} split${_existingSplits.length == 1 ? '' : 's'} · read-only',
        style: const TextStyle(fontSize: 11, color: Colors.grey),
      ),
      children: [
        Container(
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.purple.withValues(alpha: 0.2)),
          ),
          child: Column(
            children: _existingSplits.map((s) {
              final cat = s['category'] as String? ?? '—';
              final amt = (s['amount'] as num?)?.toDouble() ?? 0;
              final pm = s['payment_method'] as String? ?? '';
              final notes = s['notes'] as String? ?? '';
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        cat +
                            (pm.isNotEmpty ? ' · $pm' : '') +
                            (notes.isNotEmpty ? ' · $notes' : ''),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Text(
                      '₱${amt.toStringAsFixed(2)}',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildTagsSection() {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text("Tags (optional)",
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
            const SizedBox(width: 4),
            Tooltip(
              message:
                  "Add tags to group expenses. e.g. #capstone, #shared, #work\nSearch by tag in Transactions screen.",
              child: Icon(Icons.info_outline,
                  size: 14, color: cs.onSurface.withValues(alpha: 0.4)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (_tags.isNotEmpty)
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: _tags
                .map((tag) => Chip(
                      label: Text(tag, style: const TextStyle(fontSize: 11)),
                      deleteIcon: const Icon(Icons.close, size: 14),
                      onDeleted: () => setState(() => _tags.remove(tag)),
                      backgroundColor: cs.primary.withValues(alpha: 0.1),
                      side:
                          BorderSide(color: cs.primary.withValues(alpha: 0.3)),
                      padding: EdgeInsets.zero,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ))
                .toList(),
          ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _tagInputCtrl,
                decoration: InputDecoration(
                  hintText: 'Add tag (e.g. #capstone)',
                  hintStyle: const TextStyle(fontSize: 12),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  isDense: true,
                ),
                onSubmitted: _addTag,
                textInputAction: TextInputAction.done,
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              onPressed: () => _addTag(_tagInputCtrl.text),
              style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
              child: const Text("Add", style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ],
    );
  }

  void _addTag(String raw) {
    final tag = raw.trim().toLowerCase();
    if (tag.isEmpty) return;
    final normalized = tag.startsWith('#') ? tag : '#$tag';
    if (!_tags.contains(normalized) && _tags.length < 5) {
      setState(() => _tags.add(normalized));
    }
    _tagInputCtrl.clear();
  }

  InputDecoration _deco(String label, IconData icon) => InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );
}
