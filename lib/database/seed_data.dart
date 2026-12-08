import '../models/category_item.dart';
import '../models/wallet_item.dart';
import '../models/transaction_item.dart';
import '../models/budget_item.dart';

class SeedData {
  static List<CategoryItem> get initialCategories => CategoryItem.defaultCategories;

  static List<WalletItem> get initialWallets => WalletItem.defaultWallets;

  static List<BudgetItem> getInitialBudgets(String currentMonthYear) {
    return [
      BudgetItem(
        id: 'budget_makanan',
        categoryId: 'makanan',
        categoryName: 'Makanan',
        monthlyLimit: 1500000,
        monthYear: currentMonthYear,
      ),
      BudgetItem(
        id: 'budget_minuman',
        categoryId: 'minuman',
        categoryName: 'Minuman',
        monthlyLimit: 600000,
        monthYear: currentMonthYear,
      ),
      BudgetItem(
        id: 'budget_pulsa_hp',
        categoryId: 'pulsa_hp',
        categoryName: 'Pulsa HP',
        monthlyLimit: 300000,
        monthYear: currentMonthYear,
      ),
      BudgetItem(
        id: 'budget_pulsa_listrik',
        categoryId: 'pulsa_listrik',
        categoryName: 'Pulsa Listrik',
        monthlyLimit: 500000,
        monthYear: currentMonthYear,
      ),
      BudgetItem(
        id: 'budget_transportasi',
        categoryId: 'transportasi',
        categoryName: 'Transportasi',
        monthlyLimit: 800000,
        monthYear: currentMonthYear,
      ),
      BudgetItem(
        id: 'budget_tagihan',
        categoryId: 'tagihan',
        categoryName: 'Tagihan',
        monthlyLimit: 500000,
        monthYear: currentMonthYear,
      ),
    ];
  }

  static List<TransactionItem> getInitialTransactions(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    
    return [
      // Today transactions
      TransactionItem(
        id: 'tx_today_1',
        title: 'Makan Siang Nasi Padang',
        amount: 45000,
        type: TransactionType.expense,
        categoryId: 'makanan',
        categoryName: 'Makanan',
        walletId: 'cash',
        walletName: 'Cash',
        date: today.add(const Duration(hours: 12, minutes: 30)),
        note: 'Nasi rendang + es teh manis',
      ),
      TransactionItem(
        id: 'tx_today_2',
        title: 'Bensin Motor Shell',
        amount: 35000,
        type: TransactionType.expense,
        categoryId: 'transportasi',
        categoryName: 'Transportasi',
        walletId: 'transfer',
        walletName: 'Transfer',
        date: today.add(const Duration(hours: 8, minutes: 15)),
        note: 'Shell V-Power 2.5L',
      ),
      TransactionItem(
        id: 'tx_today_3',
        title: 'Es Kopi Susu Aren',
        amount: 25000,
        type: TransactionType.expense,
        categoryId: 'minuman',
        categoryName: 'Minuman',
        walletId: 'cash',
        walletName: 'Cash',
        date: today.add(const Duration(hours: 15, minutes: 40)),
        note: 'Kopi Kenangan Less Sugar',
      ),
      TransactionItem(
        id: 'tx_today_4',
        title: 'Paket Data Internet 50GB',
        amount: 100000,
        type: TransactionType.expense,
        categoryId: 'pulsa_hp',
        categoryName: 'Pulsa HP',
        walletId: 'paylater',
        walletName: 'Paylater',
        date: today.add(const Duration(hours: 18, minutes: 10)),
        note: 'Paket bulanan Telkomsel',
      ),
      TransactionItem(
        id: 'tx_today_income',
        title: 'Freelance UI Design',
        amount: 500000,
        type: TransactionType.income,
        categoryId: 'bonus',
        categoryName: 'Bonus / Proyek',
        walletId: 'transfer',
        walletName: 'Transfer',
        date: today.add(const Duration(hours: 9, minutes: 0)),
        note: 'Pembayaran DP proyek dashboard',
      ),

      // Previous days this week
      TransactionItem(
        id: 'tx_prev_1',
        title: 'Jus Alpukat & Boba',
        amount: 35000,
        type: TransactionType.expense,
        categoryId: 'minuman',
        categoryName: 'Minuman',
        walletId: 'cash',
        walletName: 'Cash',
        date: today.subtract(const Duration(days: 1, hours: 4)),
        note: 'Minuman segar sore',
      ),
      TransactionItem(
        id: 'tx_prev_2',
        title: 'Token Listrik PLN 200rb',
        amount: 205000,
        type: TransactionType.expense,
        categoryId: 'pulsa_listrik',
        categoryName: 'Pulsa Listrik',
        walletId: 'transfer',
        walletName: 'Transfer',
        date: today.subtract(const Duration(days: 2, hours: 6)),
        note: 'Token PLN 200rb + biaya admin',
      ),
      TransactionItem(
        id: 'tx_prev_3',
        title: 'Makan Malam Seafood',
        amount: 190000,
        type: TransactionType.expense,
        categoryId: 'makanan',
        categoryName: 'Makanan',
        walletId: 'transfer',
        walletName: 'Transfer',
        date: today.subtract(const Duration(days: 3, hours: 2)),
        note: 'Kepiting & cumi saus padang',
      ),
      TransactionItem(
        id: 'tx_prev_4',
        title: 'Pulsa Telkomsel 50rb',
        amount: 52000,
        type: TransactionType.expense,
        categoryId: 'pulsa_hp',
        categoryName: 'Pulsa HP',
        walletId: 'paylater',
        walletName: 'Paylater',
        date: today.subtract(const Duration(days: 4, hours: 3)),
        note: 'Isi pulsa darurat',
      ),
      TransactionItem(
        id: 'tx_prev_5',
        title: 'Gaji Bulanan',
        amount: 7500000,
        type: TransactionType.income,
        categoryId: 'gaji',
        categoryName: 'Gaji Bulanan',
        walletId: 'transfer',
        walletName: 'Transfer',
        date: today.subtract(const Duration(days: 10)),
        note: 'Gaji pokok bulanan',
      ),
      TransactionItem(
        id: 'tx_prev_6',
        title: 'Beli Buku Pemrograman Flutter',
        amount: 120000,
        type: TransactionType.expense,
        categoryId: 'pendidikan',
        categoryName: 'Pendidikan',
        walletId: 'transfer',
        walletName: 'Transfer',
        date: today.subtract(const Duration(days: 5, hours: 5)),
        note: 'Buku arsitektur clean code',
      ),
    ];
  }
}
