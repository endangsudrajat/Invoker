class BudgetItem {
  final String id;
  final String categoryId;
  final String categoryName;
  final double monthlyLimit;
  final String monthYear; // Format: 'YYYY-MM' e.g. '2025-05'

  const BudgetItem({
    required this.id,
    required this.categoryId,
    required this.categoryName,
    required this.monthlyLimit,
    required this.monthYear,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'categoryId': categoryId,
      'categoryName': categoryName,
      'monthlyLimit': monthlyLimit,
      'monthYear': monthYear,
    };
  }

  factory BudgetItem.fromMap(Map<String, dynamic> map) {
    return BudgetItem(
      id: map['id'] as String,
      categoryId: map['categoryId'] as String,
      categoryName: map['categoryName'] as String,
      monthlyLimit: (map['monthlyLimit'] as num).toDouble(),
      monthYear: map['monthYear'] as String,
    );
  }

  BudgetItem copyWith({
    String? id,
    String? categoryId,
    String? categoryName,
    double? monthlyLimit,
    String? monthYear,
  }) {
    return BudgetItem(
      id: id ?? this.id,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      monthlyLimit: monthlyLimit ?? this.monthlyLimit,
      monthYear: monthYear ?? this.monthYear,
    );
  }
}
