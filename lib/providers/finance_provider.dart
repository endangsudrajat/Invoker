import 'package:flutter/material.dart';
import '../models/category_item.dart';
import '../models/wallet_item.dart';
import '../models/transaction_item.dart';
import '../models/budget_item.dart';
import '../database/database_helper.dart';
import '../utils/export_helper.dart';

class DailySpendPoint {
  final String dayName;
  final DateTime date;
  final double amount;
  final double percentage;
  final bool isPeak;

  DailySpendPoint({
    required this.dayName,
    required this.date,
    required this.amount,
    required this.percentage,
    this.isPeak = false,
  });
}

class CategorySpendSummary {
  final CategoryItem category;
  final double amount;
  final double percentage;

  CategorySpendSummary({
    required this.category,
    required this.amount,
    required this.percentage,
  });
}

class FinanceProvider extends ChangeNotifier {
  final DatabaseHelper _dbHelper = DatabaseHelper.instance;

  List<TransactionItem> _transactions = [];
  List<CategoryItem> _categories = [];
  List<WalletItem> _wallets = [];
  List<BudgetItem> _budgets = [];

  String _userName = 'Endang';
  String? _spxAccountName;
  double _totalBudgetLimit = 4500000;
  bool _isDarkMode = false;
  String _selectedPeriod = 'hari'; // 'hari', 'minggu', 'bulan'
  bool _isLoading = true;
  int _paydayDate = 25; // Tanggal gajian bulanan (1-31)

  // Getters
  List<TransactionItem> get transactions => _transactions;
  List<CategoryItem> get categories =>
      _categories.isNotEmpty && !_categories.any((c) => c.name == 'Belanja' || c.name == 'Hiburan' || c.name == 'Kesehatan')
          ? _categories
          : CategoryItem.defaultCategories;
  List<WalletItem> get wallets => _wallets.length == 3 ? _wallets : WalletItem.defaultWallets;
  List<BudgetItem> get budgets => _budgets;
  String get userName =>
      (_spxAccountName != null && _spxAccountName!.trim().isNotEmpty)
          ? _spxAccountName!
          : _userName;
  double get totalBudgetLimit => _totalBudgetLimit;
  bool get isDarkMode => _isDarkMode;
  bool get hasSpxAccount =>
      _spxAccountName != null && _spxAccountName!.trim().isNotEmpty;
  String get selectedPeriod => _selectedPeriod;
  bool get isLoading => _isLoading;
  int get paydayDate => _paydayDate;

  Future<void> initialize() async {
    _isLoading = true;
    notifyListeners();

    await _loadSettings();
    await _loadAllData();

    _isLoading = false;
    notifyListeners();
  }

  Future<void> _loadSettings() async {
    final name = await _dbHelper.getSetting('user_name');
    if (name != null) _userName = name;

    final budget = await _dbHelper.getSetting('total_budget_limit');
    if (budget != null) _totalBudgetLimit = double.tryParse(budget) ?? 4500000;

    final dark = await _dbHelper.getSetting('dark_mode');
    if (dark != null) _isDarkMode = dark == 'true';

    final payday = await _dbHelper.getSetting('payday_date');
    if (payday != null) _paydayDate = int.tryParse(payday) ?? 25;
  }

  Future<void> _loadAllData() async {
    _categories = await _dbHelper.getCategories();
    if (_categories.any((c) => c.name == 'Belanja' || c.name == 'Hiburan' || c.name == 'Kesehatan') || _categories.isEmpty) {
      await _dbHelper.resetCategories(CategoryItem.defaultCategories);
      _categories = List.from(CategoryItem.defaultCategories);
    }

    _wallets = await _dbHelper.getWallets();
    if (_wallets.length != 3 ||
        _wallets[0].id != 'cash' ||
        _wallets[1].id != 'transfer' ||
        _wallets[2].id != 'paylater') {
      await _dbHelper.resetWallets(WalletItem.defaultWallets);
      _wallets = List.from(WalletItem.defaultWallets);
    }

    final now = DateTime.now();
    final monthYear = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    _budgets = await _dbHelper.getBudgets(monthYear);
    _transactions = await _dbHelper.getTransactions();
  }

  void setPeriod(String period) {
    _selectedPeriod = period;
    notifyListeners();
  }

  Future<void> toggleTheme() async {
    _isDarkMode = !_isDarkMode;
    await _dbHelper.setSetting('dark_mode', _isDarkMode ? 'true' : 'false');
    notifyListeners();
  }

  Future<void> setUserName(String name) async {
    _userName = name;
    await _dbHelper.setSetting('user_name', name);
    notifyListeners();
  }

  /// Nama akun SPX yang sedang login. Selama terisi, nama ini yang dipakai
  /// sebagai nama pengguna; saat logout diisi `null` agar kembali ke nama lokal.
  void setSpxAccountName(String? name) {
    final next = (name == null || name.trim().isEmpty) ? null : name.trim();
    if (_spxAccountName == next) return;
    _spxAccountName = next;
    notifyListeners();
  }

  Future<void> setTotalBudgetLimit(double limit) async {
    _totalBudgetLimit = limit;
    await _dbHelper.setSetting('total_budget_limit', limit.toString());
    notifyListeners();
  }

  Future<void> setPaydayDate(int day) async {
    _paydayDate = day.clamp(1, 31);
    await _dbHelper.setSetting('payday_date', _paydayDate.toString());
    notifyListeners();
  }

  Future<void> addTransaction(TransactionItem tx) async {
    await _dbHelper.insertTransaction(tx);
    await _loadAllData();
    notifyListeners();
  }

  Future<void> updateTransaction(TransactionItem tx) async {
    await _dbHelper.updateTransaction(tx);
    await _loadAllData();
    notifyListeners();
  }

  Future<void> deleteTransaction(String id) async {
    await _dbHelper.deleteTransaction(id);
    await _loadAllData();
    notifyListeners();
  }

  Future<void> updateCategoryBudget(String categoryId, String categoryName, double limit) async {
    final now = DateTime.now();
    final monthYear = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final item = BudgetItem(
      id: 'budget_$categoryId',
      categoryId: categoryId,
      categoryName: categoryName,
      monthlyLimit: limit,
      monthYear: monthYear,
    );
    await _dbHelper.upsertBudget(item);
    _budgets = await _dbHelper.getBudgets(monthYear);
    notifyListeners();
  }

  // --- Computed Metrics ---

  List<TransactionItem> get filteredTransactions {
    final now = DateTime.now();
    if (_selectedPeriod == 'hari') {
      return _transactions.where((t) {
        return t.date.year == now.year &&
               t.date.month == now.month &&
               t.date.day == now.day;
      }).toList();
    } else if (_selectedPeriod == 'minggu') {
      final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
      final sundayEnd = monday.add(const Duration(days: 7));
      return _transactions.where((t) => !t.date.isBefore(monday) && t.date.isBefore(sundayEnd)).toList();
    } else {
      return _transactions.where((t) => t.date.year == now.year && t.date.month == now.month).toList();
    }
  }

  List<TransactionItem> get todayTransactions {
    final now = DateTime.now();
    return _transactions.where((t) {
      return t.date.year == now.year &&
             t.date.month == now.month &&
             t.date.day == now.day;
    }).toList();
  }

  double get periodExpenseTotal {
    return filteredTransactions
        .where((t) => t.type == TransactionType.expense)
        .fold(0.0, (sum, item) => sum + item.amount);
  }

  double get periodIncomeTotal {
    return filteredTransactions
        .where((t) => t.type == TransactionType.income)
        .fold(0.0, (sum, item) => sum + item.amount);
  }

  double get periodNetBalance => periodIncomeTotal - periodExpenseTotal;

  /// Rentang tanggal siklus gajian saat ini (dari tanggal gajian terakhir s/d gajian berikutnya)
  DateTimeRange get currentPayCycleRange {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final payday = _paydayDate.clamp(1, 31);

    DateTime cycleStart;
    DateTime cycleEnd;

    if (today.day >= payday) {
      cycleStart = DateTime(today.year, today.month, payday);
      final nextMonth = DateTime(today.year, today.month + 1, 1);
      final lastDayNextMonth = DateTime(nextMonth.year, nextMonth.month + 1, 0).day;
      cycleEnd = DateTime(nextMonth.year, nextMonth.month, payday.clamp(1, lastDayNextMonth));
    } else {
      final prevMonth = DateTime(today.year, today.month - 1, 1);
      final lastDayPrevMonth = DateTime(prevMonth.year, prevMonth.month + 1, 0).day;
      cycleStart = DateTime(prevMonth.year, prevMonth.month, payday.clamp(1, lastDayPrevMonth));
      cycleEnd = DateTime(today.year, today.month, payday.clamp(1, DateTime(today.year, today.month + 1, 0).day));
    }

    final startRange = DateTime(cycleStart.year, cycleStart.month, cycleStart.day, 0, 0, 0);
    final endRange = DateTime(cycleEnd.year, cycleEnd.month, cycleEnd.day, 23, 59, 59);
    return DateTimeRange(start: startRange, end: endRange);
  }

  /// Total pemasukan dalam siklus gajian saat ini
  double get payCycleIncomeTotal {
    final range = currentPayCycleRange;
    return _transactions
        .where((t) => !t.date.isBefore(range.start) && !t.date.isAfter(range.end) && t.type == TransactionType.income)
        .fold(0.0, (sum, item) => sum + item.amount);
  }

  /// Total pengeluaran dalam siklus gajian saat ini
  double get payCycleExpenseTotal {
    final range = currentPayCycleRange;
    return _transactions
        .where((t) => !t.date.isBefore(range.start) && !t.date.isAfter(range.end) && t.type == TransactionType.expense)
        .fold(0.0, (sum, item) => sum + item.amount);
  }

  /// Menghitung sisa saldo kas berdasarkan siklus gajian.
  /// Sisa = total pemasukan dalam siklus - total pengeluaran dalam siklus.
  double get remainingBudgetUntilPayday => payCycleIncomeTotal - payCycleExpenseTotal;

  /// Menghitung jumlah hari tersisa hingga gajian berikutnya (minimal 1 hari)
  int get daysUntilPayday {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final payday = _paydayDate.clamp(1, 31);

    DateTime nextPayday;
    if (today.day >= payday) {
      final nextMonth = DateTime(today.year, today.month + 1, 1);
      final lastDayNextMonth = DateTime(nextMonth.year, nextMonth.month + 1, 0).day;
      nextPayday = DateTime(nextMonth.year, nextMonth.month, payday.clamp(1, lastDayNextMonth));
    } else {
      final lastDayThisMonth = DateTime(today.year, today.month + 1, 0).day;
      nextPayday = DateTime(today.year, today.month, payday.clamp(1, lastDayThisMonth));
    }

    final diff = nextPayday.difference(today).inDays;
    return diff > 0 ? diff : 1;
  }

  /// Jatah pengeluaran harian yang aman hingga gajian berikutnya
  double get dailySpendingAllowance {
    final remaining = remainingBudgetUntilPayday;
    final days = daysUntilPayday;
    if (days <= 0 || remaining <= 0) return 0.0;
    return remaining / days;
  }

  /// Jatah pengeluaran mingguan yang aman hingga gajian berikutnya
  double get weeklySpendingAllowance {
    final allowance = dailySpendingAllowance;
    if (allowance <= 0) return 0.0;
    final days = daysUntilPayday;
    if (days <= 7) {
      return remainingBudgetUntilPayday.clamp(0.0, double.infinity);
    }
    return allowance * 7;
  }

  double get monthlyExpenseTotal {
    final now = DateTime.now();
    return _transactions
        .where((t) => t.type == TransactionType.expense && t.date.year == now.year && t.date.month == now.month)
        .fold(0.0, (sum, item) => sum + item.amount);
  }

  double get monthlyIncomeTotal {
    final now = DateTime.now();
    return _transactions
        .where((t) => t.type == TransactionType.income && t.date.year == now.year && t.date.month == now.month)
        .fold(0.0, (sum, item) => sum + item.amount);
  }

  double get monthlyRemainingBudget => (_totalBudgetLimit - monthlyExpenseTotal).clamp(0.0, double.infinity);

  double get monthlyBudgetUsageRatio {
    if (_totalBudgetLimit <= 0) return 0.0;
    return (monthlyExpenseTotal / _totalBudgetLimit).clamp(0.0, 1.0);
  }

  // Top 3 categories for selected period
  List<CategorySpendSummary> get topCategories {
    final expenseTxs = filteredTransactions.where((t) => t.type == TransactionType.expense).toList();
    final total = periodExpenseTotal;

    Map<String, double> spendByCat = {};
    for (var tx in expenseTxs) {
      spendByCat[tx.categoryId] = (spendByCat[tx.categoryId] ?? 0.0) + tx.amount;
    }

    final sortedEntries = spendByCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    List<CategorySpendSummary> results = [];
    for (var entry in sortedEntries) {
      final category = _categories.firstWhere(
        (c) => c.id == entry.key,
        orElse: () => CategoryItem(
          id: entry.key,
          name: entry.key,
          icon: Icons.category,
          color: const Color(0xFF006948),
          backgroundColor: const Color(0xFFDAE2FD),
        ),
      );
      results.add(CategorySpendSummary(
        category: category,
        amount: entry.value,
        percentage: total > 0 ? (entry.value / total) * 100 : 0.0,
      ));
    }
    return results;
  }

  // Get transactions within a custom date range
  List<TransactionItem> getTransactionsInRange(DateTime start, DateTime end) {
    return _transactions.where((t) {
      return !t.date.isBefore(start) && !t.date.isAfter(end);
    }).toList();
  }

  // Get category spend summary for a given transaction list
  List<CategorySpendSummary> getCategorySummaryFor(List<TransactionItem> txs) {
    final expenseTxs = txs.where((t) => t.type == TransactionType.expense).toList();
    final total = expenseTxs.fold(0.0, (sum, item) => sum + item.amount);

    Map<String, double> spendByCat = {};
    for (var tx in expenseTxs) {
      spendByCat[tx.categoryId] = (spendByCat[tx.categoryId] ?? 0.0) + tx.amount;
    }

    final sortedEntries = spendByCat.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    List<CategorySpendSummary> results = [];
    for (var entry in sortedEntries) {
      final category = _categories.firstWhere(
        (c) => c.id == entry.key,
        orElse: () => CategoryItem(
          id: entry.key,
          name: entry.key,
          icon: Icons.category,
          color: const Color(0xFF006948),
          backgroundColor: const Color(0xFFDAE2FD),
        ),
      );
      results.add(CategorySpendSummary(
        category: category,
        amount: entry.value,
        percentage: total > 0 ? (entry.value / total) * 100 : 0.0,
      ));
    }
    return results;
  }

  // Get 7-day weekly trend for a specific Monday anchor
  List<DailySpendPoint> getWeeklyTrendFor(DateTime monday) {
    final days = ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'];
    List<double> dailyAmounts = List.filled(7, 0.0);

    for (int i = 0; i < 7; i++) {
      final dayDate = DateTime(monday.year, monday.month, monday.day + i);
      final start = DateTime(dayDate.year, dayDate.month, dayDate.day, 0, 0, 0);
      final end = DateTime(dayDate.year, dayDate.month, dayDate.day, 23, 59, 59);

      final dayTxs = _transactions.where((t) =>
          t.type == TransactionType.expense &&
          !t.date.isBefore(start) &&
          !t.date.isAfter(end));

      dailyAmounts[i] = dayTxs.fold(0.0, (sum, tx) => sum + tx.amount);
    }

    double maxAmount = dailyAmounts.fold(0.0, (max, v) => v > max ? v : max);
    if (maxAmount == 0) maxAmount = 1;

    return List.generate(7, (i) {
      final dayDate = DateTime(monday.year, monday.month, monday.day + i);
      final amount = dailyAmounts[i];
      final pct = amount / maxAmount;
      return DailySpendPoint(
        dayName: days[i],
        date: dayDate,
        amount: amount,
        percentage: pct,
        isPeak: amount == maxAmount && amount > 0,
      );
    });
  }

  // Weekly 7-day trend (Sen - Min) for current week
  List<DailySpendPoint> get weeklyTrend {
    final now = DateTime.now();
    final monday = now.subtract(Duration(days: now.weekday - 1));
    return getWeeklyTrendFor(monday);
  }

  // Category budget status list
  List<Map<String, dynamic>> get categoryBudgetStatus {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    final end = DateTime(now.year, now.month + 1, 0, 23, 59, 59);

    final monthTxs = _transactions.where((t) =>
        t.type == TransactionType.expense &&
        t.date.isAfter(start.subtract(const Duration(seconds: 1))) &&
        t.date.isBefore(end.add(const Duration(seconds: 1))));

    Map<String, double> spentMap = {};
    for (var tx in monthTxs) {
      spentMap[tx.categoryId] = (spentMap[tx.categoryId] ?? 0) + tx.amount;
    }

    return _budgets.map((b) {
      final spent = spentMap[b.categoryId] ?? 0.0;
      final ratio = b.monthlyLimit > 0 ? (spent / b.monthlyLimit).clamp(0.0, 1.0) : 0.0;
      final category = _categories.firstWhere(
        (c) => c.id == b.categoryId,
        orElse: () => CategoryItem(
          id: b.categoryId,
          name: b.categoryName,
          icon: Icons.category,
          color: const Color(0xFF006948),
          backgroundColor: const Color(0xFFDAE2FD),
        ),
      );

      String statusText;
      if (ratio >= 1.0) {
        statusText = 'Batas Tercapai';
      } else if (ratio >= 0.75) {
        statusText = 'Waspada (${(ratio * 100).toInt()}%)';
      } else {
        statusText = 'Aman (${(ratio * 100).toInt()}%)';
      }

      return {
        'budget': b,
        'category': category,
        'spent': spent,
        'ratio': ratio,
        'statusText': statusText,
      };
    }).toList();
  }

  // Backup / Restore / Reset
  Future<String> exportBackup() async {
    return await _dbHelper.exportBackupJson();
  }

  Future<bool> restoreBackup(String jsonString) async {
    final success = await _dbHelper.importBackupJson(jsonString);
    if (success) {
      await initialize();
    }
    return success;
  }

  Future<void> resetData() async {
    await _dbHelper.resetDatabase();
    await initialize();
  }

  Future<String?> exportCsv() async {
    return await ExportHelper.exportAndShareCsv(_transactions);
  }
}
