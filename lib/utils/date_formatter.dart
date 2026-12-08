import 'package:intl/intl.dart';

class DateFormatter {
  static const List<String> _monthsShortIndo = [
    'Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun',
    'Jul', 'Agt', 'Sept', 'Okt', 'Nov', 'Des'
  ];

  static const List<String> _daysIndo = [
    'Senin', 'Selasa', 'Rabu', 'Kamis', 'Jumat', 'Sabtu', 'Minggu'
  ];

  static const List<String> _daysShortIndo = [
    'Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min'
  ];

  static String formatDateTime(DateTime date) {
    final monthName = _monthsShortIndo[date.month - 1];
    final timeStr = DateFormat('HH:mm').format(date);
    return '${date.day} $monthName ${date.year}, $timeStr wib';
  }

  static String formatFullWithTime(DateTime date) {
    final now = DateTime.now();
    final isToday = date.year == now.year && date.month == now.month && date.day == now.day;
    final isYesterday = date.year == now.year && date.month == now.month && date.day == now.day - 1;

    final timeStr = DateFormat('HH:mm').format(date);
    if (isToday) {
      return 'Hari ini, ${date.day} ${_monthsShortIndo[date.month - 1]} ${date.year} • $timeStr wib';
    } else if (isYesterday) {
      return 'Kemarin, ${date.day} ${_monthsShortIndo[date.month - 1]} ${date.year} • $timeStr wib';
    } else {
      final dayName = _daysIndo[date.weekday - 1];
      return '$dayName, ${date.day} ${_monthsShortIndo[date.month - 1]} ${date.year} • $timeStr wib';
    }
  }

  static String formatTime(DateTime date) {
    return '${DateFormat('HH:mm').format(date)} wib';
  }

  static String formatMonthYear(DateTime date) {
    return '${_monthsShortIndo[date.month - 1]} ${date.year}';
  }

  static String formatDayShort(int weekday) {
    return _daysShortIndo[(weekday - 1) % 7];
  }

  static String formatPeriodRange(String periodKey, DateTime now) {
    if (periodKey == 'hari') {
      final monthName = _monthsShortIndo[now.month - 1];
      return '${now.day} $monthName ${now.year}';
    } else if (periodKey == 'minggu') {
      final monday = now.subtract(Duration(days: now.weekday - 1));
      final sunday = monday.add(const Duration(days: 6));
      final mMonth = _monthsShortIndo[monday.month - 1];
      final sMonth = _monthsShortIndo[sunday.month - 1];
      if (monday.month == sunday.month) {
        return '${monday.day} - ${sunday.day} $sMonth ${sunday.year}';
      } else {
        return '${monday.day} $mMonth - ${sunday.day} $sMonth ${sunday.year}';
      }
    } else {
      final lastDay = DateTime(now.year, now.month + 1, 0).day;
      final monthName = _monthsShortIndo[now.month - 1];
      return '1 - $lastDay $monthName ${now.year}';
    }
  }

  static String formatGreeting(DateTime now) {
    final hour = now.hour;
    if (hour >= 4 && hour < 11) {
      return 'Selamat pagi 🌅';
    } else if (hour >= 11 && hour < 15) {
      return 'Selamat siang 🌤️';
    } else if (hour >= 15 && hour < 18) {
      return 'Selamat sore 🌇';
    } else {
      return 'Selamat malam 🌙';
    }
  }
}
