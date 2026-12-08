import 'category_item.dart';

class TransactionItem {
  final String id;
  final String title;
  final double amount;
  final TransactionType type;
  final String categoryId;
  final String categoryName;
  final String walletId;
  final String walletName;
  final DateTime date;
  final String note;
  final String? receiptPath;
  final DateTime createdAt;

  TransactionItem({
    required this.id,
    required this.title,
    required this.amount,
    required this.type,
    required this.categoryId,
    required this.categoryName,
    required this.walletId,
    required this.walletName,
    required this.date,
    this.note = '',
    this.receiptPath,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'amount': amount,
      'type': type.name,
      'categoryId': categoryId,
      'categoryName': categoryName,
      'walletId': walletId,
      'walletName': walletName,
      'date': date.toIso8601String(),
      'note': note,
      'receiptPath': receiptPath,
      'createdAt': createdAt.toIso8601String(),
    };
  }

  factory TransactionItem.fromMap(Map<String, dynamic> map) {
    return TransactionItem(
      id: map['id'] as String,
      title: map['title'] as String,
      amount: (map['amount'] as num).toDouble(),
      type: (map['type'] as String) == 'income'
          ? TransactionType.income
          : TransactionType.expense,
      categoryId: map['categoryId'] as String,
      categoryName: map['categoryName'] as String,
      walletId: map['walletId'] as String,
      walletName: map['walletName'] as String,
      date: DateTime.parse(map['date'] as String),
      note: (map['note'] as String?) ?? '',
      receiptPath: map['receiptPath'] as String?,
      createdAt: map['createdAt'] != null
          ? DateTime.parse(map['createdAt'] as String)
          : null,
    );
  }

  TransactionItem copyWith({
    String? id,
    String? title,
    double? amount,
    TransactionType? type,
    String? categoryId,
    String? categoryName,
    String? walletId,
    String? walletName,
    DateTime? date,
    String? note,
    String? receiptPath,
    DateTime? createdAt,
  }) {
    return TransactionItem(
      id: id ?? this.id,
      title: title ?? this.title,
      amount: amount ?? this.amount,
      type: type ?? this.type,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      walletId: walletId ?? this.walletId,
      walletName: walletName ?? this.walletName,
      date: date ?? this.date,
      note: note ?? this.note,
      receiptPath: receiptPath ?? this.receiptPath,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
