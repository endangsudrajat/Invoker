import 'package:flutter/material.dart';

class WalletItem {
  final String id;
  final String name;
  final IconData icon;
  final double balance;
  final bool isDefault;

  const WalletItem({
    required this.id,
    required this.name,
    required this.icon,
    this.balance = 0,
    this.isDefault = false,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'name': name,
      'iconCodePoint': icon.codePoint,
      'iconFontFamily': icon.fontFamily,
      'balance': balance,
      'isDefault': isDefault ? 1 : 0,
    };
  }

  factory WalletItem.fromMap(Map<String, dynamic> map) {
    final codePoint = map['iconCodePoint'] as int;
    return WalletItem(
      id: map['id'] as String,
      name: map['name'] as String,
      icon: _resolveIcon(codePoint),
      balance: (map['balance'] as num).toDouble(),
      isDefault: (map['isDefault'] as int) == 1,
    );
  }

  static IconData _resolveIcon(int codePoint) {
    for (final w in defaultWallets) {
      if (w.icon.codePoint == codePoint) return w.icon;
    }
    return Icons.account_balance_wallet_outlined;
  }

  static List<WalletItem> defaultWallets = [
    const WalletItem(
      id: 'cash',
      name: 'Cash',
      icon: Icons.payments_outlined,
      balance: 1500000,
      isDefault: true,
    ),
    const WalletItem(
      id: 'transfer',
      name: 'Transfer',
      icon: Icons.swap_horiz_outlined,
      balance: 3500000,
    ),
    const WalletItem(
      id: 'paylater',
      name: 'Paylater',
      icon: Icons.credit_score_outlined,
      balance: 5200000,
    ),
  ];
}
