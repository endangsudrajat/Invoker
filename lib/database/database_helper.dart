import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import '../models/category_item.dart';
import '../models/wallet_item.dart';
import '../models/transaction_item.dart';
import '../models/budget_item.dart';
import 'seed_data.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('last_mile_offline.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    String dbPath;
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) {
      dbPath = inMemoryDatabasePath;
    } else {
      try {
        final docDir = await getApplicationDocumentsDirectory();
        final targetPath = p.join(docDir.path, filePath);
        // Migrasi otomatis: kalau database baru belum ada, pakai database
        // dari nama sebelumnya agar data pengguna tidak hilang.
        dbPath = targetPath;
        if (!await File(targetPath).exists()) {
          for (final legacyName in const [
            'invoker_offline.db',
            'first_mile_offline.db',
            'catat_uang_offline.db',
          ]) {
            final legacyPath = p.join(docDir.path, legacyName);
            if (await File(legacyPath).exists()) {
              dbPath = legacyPath;
              break;
            }
          }
        }
      } catch (e) {
        dbPath = inMemoryDatabasePath;
      }
    }

    return await openDatabase(
      dbPath,
      version: 1,
      onCreate: _createDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE transactions (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        amount REAL NOT NULL,
        type TEXT NOT NULL,
        categoryId TEXT NOT NULL,
        categoryName TEXT NOT NULL,
        walletId TEXT NOT NULL,
        walletName TEXT NOT NULL,
        date TEXT NOT NULL,
        note TEXT,
        receiptPath TEXT,
        createdAt TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE categories (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        iconCodePoint INTEGER NOT NULL,
        iconFontFamily TEXT,
        colorValue INTEGER NOT NULL,
        bgColorValue INTEGER NOT NULL,
        type TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE wallets (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        iconCodePoint INTEGER NOT NULL,
        iconFontFamily TEXT,
        balance REAL NOT NULL,
        isDefault INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE budgets (
        id TEXT PRIMARY KEY,
        categoryId TEXT NOT NULL,
        categoryName TEXT NOT NULL,
        monthlyLimit REAL NOT NULL,
        monthYear TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE user_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');

    // Seed default data
    final batch = db.batch();

    for (var cat in SeedData.initialCategories) {
      batch.insert('categories', cat.toMap());
    }

    for (var wallet in SeedData.initialWallets) {
      batch.insert('wallets', wallet.toMap());
    }

    final now = DateTime.now();
    final monthYear = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    for (var budget in SeedData.getInitialBudgets(monthYear)) {
      batch.insert('budgets', budget.toMap());
    }

    for (var tx in SeedData.getInitialTransactions(now)) {
      batch.insert('transactions', tx.toMap());
    }

    batch.insert('user_settings', {'key': 'user_name', 'value': 'Endang'});
    batch.insert('user_settings', {'key': 'total_budget_limit', 'value': '4500000'});
    batch.insert('user_settings', {'key': 'dark_mode', 'value': 'false'});

    await batch.commit(noResult: true);
  }

  // --- Transactions CRUD ---
  Future<List<TransactionItem>> getTransactions({
    DateTime? startDate,
    DateTime? endDate,
    String? categoryId,
    TransactionType? type,
  }) async {
    final db = await database;
    String whereClause = '';
    List<dynamic> whereArgs = [];

    if (startDate != null && endDate != null) {
      whereClause += 'date >= ? AND date <= ?';
      whereArgs.addAll([startDate.toIso8601String(), endDate.toIso8601String()]);
    }

    if (categoryId != null) {
      if (whereClause.isNotEmpty) whereClause += ' AND ';
      whereClause += 'categoryId = ?';
      whereArgs.add(categoryId);
    }

    if (type != null) {
      if (whereClause.isNotEmpty) whereClause += ' AND ';
      whereClause += 'type = ?';
      whereArgs.add(type.name);
    }

    final result = await db.query(
      'transactions',
      where: whereClause.isNotEmpty ? whereClause : null,
      whereArgs: whereArgs.isNotEmpty ? whereArgs : null,
      orderBy: 'date DESC, createdAt DESC',
    );

    return result.map((json) => TransactionItem.fromMap(json)).toList();
  }

  Future<int> insertTransaction(TransactionItem tx) async {
    final db = await database;
    return await db.insert('transactions', tx.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> updateTransaction(TransactionItem tx) async {
    final db = await database;
    return await db.update(
      'transactions',
      tx.toMap(),
      where: 'id = ?',
      whereArgs: [tx.id],
    );
  }

  Future<int> deleteTransaction(String id) async {
    final db = await database;
    return await db.delete(
      'transactions',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // --- Categories CRUD ---
  Future<List<CategoryItem>> getCategories() async {
    final db = await database;
    final result = await db.query('categories');
    return result.map((json) => CategoryItem.fromMap(json)).toList();
  }

  Future<int> insertCategory(CategoryItem cat) async {
    final db = await database;
    return await db.insert('categories', cat.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> resetCategories(List<CategoryItem> categories) async {
    final db = await database;
    await db.delete('categories');
    final batch = db.batch();
    for (var c in categories) {
      batch.insert('categories', c.toMap());
    }
    await batch.commit(noResult: true);
  }

  // --- Wallets CRUD ---
  Future<List<WalletItem>> getWallets() async {
    final db = await database;
    final result = await db.query('wallets');
    return result.map((json) => WalletItem.fromMap(json)).toList();
  }

  Future<int> insertWallet(WalletItem wallet) async {
    final db = await database;
    return await db.insert('wallets', wallet.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> resetWallets(List<WalletItem> wallets) async {
    final db = await database;
    await db.delete('wallets');
    final batch = db.batch();
    for (var w in wallets) {
      batch.insert('wallets', w.toMap());
    }
    await batch.commit(noResult: true);
  }

  // --- Budgets CRUD ---
  Future<List<BudgetItem>> getBudgets(String monthYear) async {
    final db = await database;
    final result = await db.query(
      'budgets',
      where: 'monthYear = ?',
      whereArgs: [monthYear],
    );
    return result.map((json) => BudgetItem.fromMap(json)).toList();
  }

  Future<int> upsertBudget(BudgetItem budget) async {
    final db = await database;
    return await db.insert(
      'budgets',
      budget.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --- Settings ---
  Future<String?> getSetting(String key) async {
    final db = await database;
    final result = await db.query(
      'user_settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
    );
    if (result.isNotEmpty) {
      return result.first['value'] as String?;
    }
    return null;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'user_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // --- Backup & Restore JSON ---
  Future<String> exportBackupJson() async {
    final db = await database;
    final txs = await db.query('transactions');
    final cats = await db.query('categories');
    final wallets = await db.query('wallets');
    final budgets = await db.query('budgets');
    final settings = await db.query('user_settings');

    final backup = {
      'version': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'appName': 'Last Mile',
      'transactions': txs,
      'categories': cats,
      'wallets': wallets,
      'budgets': budgets,
      'settings': settings,
    };

    return jsonEncode(backup);
  }

  Future<bool> importBackupJson(String jsonString) async {
    try {
      final data = jsonDecode(jsonString) as Map<String, dynamic>;
      final db = await database;

      await db.transaction((txn) async {
        if (data.containsKey('transactions')) {
          await txn.delete('transactions');
          for (var item in (data['transactions'] as List)) {
            await txn.insert('transactions', Map<String, dynamic>.from(item));
          }
        }
        if (data.containsKey('categories')) {
          await txn.delete('categories');
          for (var item in (data['categories'] as List)) {
            await txn.insert('categories', Map<String, dynamic>.from(item));
          }
        }
        if (data.containsKey('wallets')) {
          await txn.delete('wallets');
          for (var item in (data['wallets'] as List)) {
            await txn.insert('wallets', Map<String, dynamic>.from(item));
          }
        }
        if (data.containsKey('budgets')) {
          await txn.delete('budgets');
          for (var item in (data['budgets'] as List)) {
            await txn.insert('budgets', Map<String, dynamic>.from(item));
          }
        }
        if (data.containsKey('settings')) {
          await txn.delete('user_settings');
          for (var item in (data['settings'] as List)) {
            await txn.insert('user_settings', Map<String, dynamic>.from(item));
          }
        }
      });
      return true;
    } catch (e) {
      debugPrint('Error restoring backup: $e');
      return false;
    }
  }

  // Reset to initial seed
  Future<void> resetDatabase() async {
    final db = await database;
    await db.delete('transactions');
    await db.delete('categories');
    await db.delete('wallets');
    await db.delete('budgets');
    await db.delete('user_settings');

    final batch = db.batch();
    for (var cat in SeedData.initialCategories) {
      batch.insert('categories', cat.toMap());
    }
    for (var wallet in SeedData.initialWallets) {
      batch.insert('wallets', wallet.toMap());
    }
    final now = DateTime.now();
    final monthYear = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    for (var budget in SeedData.getInitialBudgets(monthYear)) {
      batch.insert('budgets', budget.toMap());
    }
    for (var tx in SeedData.getInitialTransactions(now)) {
      batch.insert('transactions', tx.toMap());
    }
    batch.insert('user_settings', {'key': 'user_name', 'value': 'Endang'});
    batch.insert('user_settings', {'key': 'total_budget_limit', 'value': '4500000'});
    batch.insert('user_settings', {'key': 'dark_mode', 'value': 'false'});
    await batch.commit(noResult: true);
  }
}
