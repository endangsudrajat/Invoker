import 'package:flutter/material.dart';

enum TransactionType {
  expense,
  income,
}

class CategoryItem {
  final String id;
  final String name;
  final IconData icon;
  final Color color;
  final Color backgroundColor;
  final TransactionType type;

  const CategoryItem({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.backgroundColor,
    this.type = TransactionType.expense,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'iconCodePoint': icon.codePoint,
      'iconFontFamily': icon.fontFamily,
      'colorValue': color.toARGB32(),
      'bgColorValue': backgroundColor.toARGB32(),
      'type': type.name,
    };
  }

  factory CategoryItem.fromMap(Map<String, dynamic> map) {
    final codePoint = map['iconCodePoint'] as int;
    return CategoryItem(
      id: map['id'] as String,
      name: map['name'] as String,
      icon: _resolveIcon(codePoint),
      color: Color(map['colorValue'] as int),
      backgroundColor: Color(map['bgColorValue'] as int),
      type: (map['type'] as String) == 'income'
          ? TransactionType.income
          : TransactionType.expense,
    );
  }

  static IconData _resolveIcon(int codePoint) {
    for (final cat in defaultCategories) {
      if (cat.icon.codePoint == codePoint) return cat.icon;
    }
    return Icons.category;
  }

  static List<CategoryItem> defaultCategories = [
    const CategoryItem(
      id: 'makanan',
      name: 'Makanan',
      icon: Icons.restaurant,
      color: Color(0xFF855300),
      backgroundColor: Color(0xFFFFDDB8),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'transportasi',
      name: 'Transportasi',
      icon: Icons.commute,
      color: Color(0xFF006948),
      backgroundColor: Color(0xFFDAE2FD),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'minuman',
      name: 'Minuman',
      icon: Icons.local_cafe_outlined,
      color: Color(0xFF855300),
      backgroundColor: Color(0xFFFFB95F),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'pulsa_hp',
      name: 'Pulsa HP',
      icon: Icons.phone_android_outlined,
      color: Color(0xFF006948),
      backgroundColor: Color(0xFFDAE2FD),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'pulsa_listrik',
      name: 'Pulsa Listrik',
      icon: Icons.electric_bolt_outlined,
      color: Color(0xFFB61722),
      backgroundColor: Color(0xFFFFDAD7),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'tagihan',
      name: 'Tagihan',
      icon: Icons.receipt_long,
      color: Color(0xFFB61722),
      backgroundColor: Color(0xFFFFDAD7),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'pendidikan',
      name: 'Pendidikan',
      icon: Icons.school,
      color: Color(0xFF006948),
      backgroundColor: Color(0xFF85F8C4),
      type: TransactionType.expense,
    ),
    const CategoryItem(
      id: 'lainnya',
      name: 'Lainnya',
      icon: Icons.more_horiz,
      color: Color(0xFF6D7A72),
      backgroundColor: Color(0xFFDAE2FD),
      type: TransactionType.expense,
    ),
    // Income Categories
    const CategoryItem(
      id: 'gaji',
      name: 'Gaji Bulanan',
      icon: Icons.payments,
      color: Color(0xFF006948),
      backgroundColor: Color(0xFF85F8C4),
      type: TransactionType.income,
    ),
    const CategoryItem(
      id: 'bonus',
      name: 'Bonus / Proyek',
      icon: Icons.stars,
      color: Color(0xFF855300),
      backgroundColor: Color(0xFFFFDDB8),
      type: TransactionType.income,
    ),
    const CategoryItem(
      id: 'investasi',
      name: 'Hasil Investasi',
      icon: Icons.trending_up,
      color: Color(0xFF006948),
      backgroundColor: Color(0xFFDAE2FD),
      type: TransactionType.income,
    ),
  ];
}
