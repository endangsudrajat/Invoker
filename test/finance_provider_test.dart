import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:last_mile/models/category_item.dart';
import 'package:last_mile/models/transaction_item.dart';
import 'package:last_mile/providers/finance_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('FinanceProvider initial data & CRUD operations', () async {
    final provider = FinanceProvider();
    await provider.initialize();

    expect(provider.userName, 'Endang');
    expect(provider.categories.isNotEmpty, true);
    expect(provider.wallets.isNotEmpty, true);
    expect(provider.transactions.isNotEmpty, true);

    final initialCount = provider.transactions.length;

    // Add a new offline transaction
    final newTx = TransactionItem(
      id: 'tx_unit_test',
      title: 'Makan Bakso Solo',
      amount: 25000,
      type: TransactionType.expense,
      categoryId: 'makanan',
      categoryName: 'Makanan',
      walletId: 'cash',
      walletName: 'Tunai',
      date: DateTime.now(),
      note: 'Bakso urat komplit',
    );

    await provider.addTransaction(newTx);
    expect(provider.transactions.length, initialCount + 1);

    // Delete transaction
    await provider.deleteTransaction('tx_unit_test');
    expect(provider.transactions.length, initialCount);

    // Export CSV
    final csv = provider.exportCsv();
    expect(csv, isNotNull);
  });
}
