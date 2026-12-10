/// Hasil validasi on-hold untuk satu order (SPX TN).
///
/// Nilai berasal dari endpoint `recipient_info`, sama seperti halaman
/// "Delivery On-Hold Details" di dashboard AM_V2.
class PohValidation {
  const PohValidation({
    this.status = '-',
    this.time = '-',
    this.remainingAttempts,
  });

  /// `Validation Passed`, `Validation Failed`, atau `-`.
  final String status;

  /// Waktu validasi terakhir dalam format `yyyy-MM-dd HH:mm:ss` (WIB).
  final String time;

  /// Sisa percobaan pengiriman dari `remaining_delivery_attempts`.
  final int? remainingAttempts;

  bool get isPassed => status == 'Validation Passed';

  bool get isFailed => status == 'Validation Failed';

  bool get hasRecord => isPassed || isFailed;

  String get remainingText => remainingAttempts?.toString() ?? '-';

  /// Label singkat untuk chip/filter di UI.
  String get label {
    if (isPassed) return 'Validation Passed';
    if (isFailed) return 'Validation Failed';
    return 'No Record';
  }
}

/// Satu baris data Delivery On-Hold.
class PohOrder {
  const PohOrder({
    required this.spxTn,
    required this.reason,
    required this.driverName,
    required this.values,
    this.validation,
  });

  /// Nomor SPX TN (kolom `SPX TN`, fallback ke kolom pertama).
  final String spxTn;

  /// Alasan on-hold (kolom `On-Hold Reason`).
  final String reason;

  /// Nama driver (kolom `Driver Name`).
  final String driverName;

  /// Seluruh kolom pada file export, urut sesuai tampilan.
  final Map<String, String> values;

  final PohValidation? validation;

  PohOrder withValidation(PohValidation? validation) {
    return PohOrder(
      spxTn: spxTn,
      reason: reason,
      driverName: driverName,
      values: values,
      validation: validation,
    );
  }
}

/// Kumpulan data Delivery On-Hold beserta aturan sorting yang dipakai
/// dashboard AM_V2:
/// 1. Validation Failed di atas, lalu Passed, lalu No Record.
/// 2. Dalam grup yang sama, `Recipient Reject` di atas.
/// 3. Sisanya diurutkan berdasarkan teks alasan.
class PohDataset {
  const PohDataset({required this.orders, required this.updatedAt});

  final List<PohOrder> orders;
  final DateTime updatedAt;

  int get total => orders.length;

  int get passed => orders.where((o) => o.validation?.isPassed ?? false).length;

  int get failed => orders.where((o) => o.validation?.isFailed ?? false).length;

  int get noRecord =>
      orders.where((o) => !(o.validation?.hasRecord ?? false)).length;

  bool get hasValidation => orders.any((o) => o.validation != null);

  /// Menggabungkan hasil validasi lalu mengurutkan ulang seperti dashboard.
  PohDataset withValidations(Map<String, PohValidation> validations) {
    final merged = orders
        .map((order) => order.withValidation(validations[order.spxTn]))
        .toList();
    merged.sort(_compareOrders);
    return PohDataset(orders: merged, updatedAt: updatedAt);
  }

  static int _compareOrders(PohOrder a, PohOrder b) {
    final groupDiff = _groupRank(a) - _groupRank(b);
    if (groupDiff != 0) return groupDiff;

    final reasonDiff = _reasonRank(a.reason) - _reasonRank(b.reason);
    if (reasonDiff != 0) return reasonDiff;

    final byReason = a.reason.toLowerCase().compareTo(b.reason.toLowerCase());
    if (byReason != 0) return byReason;

    return a.spxTn.compareTo(b.spxTn);
  }

  static int _groupRank(PohOrder order) {
    final validation = order.validation;
    if (validation?.isFailed ?? false) return 1;
    if (validation?.isPassed ?? false) return 2;
    return 3;
  }

  static int _reasonRank(String reason) {
    final clean = reason.trim().toLowerCase();
    if (clean == 'recipient reject') return 1;
    if (clean.isEmpty || clean == '-') return 3;
    return 2;
  }

  /// Teks reminder Re-OnHold yang dipakai tombol "Salin Reminder".
  String buildReminderText() {
    final groups = <String, List<String>>{};
    for (final order in orders) {
      if (!(order.validation?.isFailed ?? false)) continue;
      final driver = order.driverName.trim().isEmpty
          ? 'UNKNOWN'
          : order.driverName.trim().toUpperCase();
      groups.putIfAbsent(driver, () => <String>[]).add(order.spxTn);
    }

    final totalFailed = groups.values.fold<int>(0, (sum, v) => sum + v.length);
    final drivers = groups.keys.toList()..sort();

    final buffer = StringBuffer()
      ..writeln('⚠️ *Reminder Re-OnHold*')
      ..writeln()
      ..writeln('📋 Driver : ${drivers.length}')
      ..writeln('📦 Validation Failed : $totalFailed Order')
      ..writeln()
      ..writeln(
        'Untuk courier yang ada dibawah ini dimohon segera lakukan '
        'Re-OnHold untuk order berikut.',
      )
      ..writeln();

    for (final driver in drivers) {
      final ordersForDriver = groups[driver]!;
      buffer.writeln('📋 *$driver* [${ordersForDriver.length}]');
      for (final order in ordersForDriver) {
        buffer.writeln('▸ $order');
      }
      buffer.writeln();
    }

    return buffer.toString().trim();
  }
}
