import 'package:intl/intl.dart';

class CurrencyFormatter {
  static final NumberFormat _formatter = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  static String format(double amount) {
    return _formatter.format(amount).replaceAll(' ', ' ');
  }

  static String formatPlain(double amount) {
    final numFormat = NumberFormat('#,###', 'id_ID');
    return numFormat.format(amount);
  }

  static String formatSigned(double amount, bool isIncome) {
    final formatted = format(amount);
    return isIncome ? '+$formatted' : '-$formatted';
  }

  static String formatCompact(double amount) {
    if (amount >= 1000000) {
      final val = amount / 1000000;
      return '${val.toStringAsFixed(val.truncateToDouble() == val ? 0 : 1)}jt';
    } else if (amount >= 1000) {
      final val = amount / 1000;
      return '${val.toStringAsFixed(val.truncateToDouble() == val ? 0 : 0)}rb';
    }
    return amount.toInt().toString();
  }
}
