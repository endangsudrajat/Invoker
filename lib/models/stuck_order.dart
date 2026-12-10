/// Satu baris data Backlog (Stuck Order) dari export
/// `export_backlog_total_v2` pada halaman Backlog dashboard AM_V2.
///
/// Kolom Buyer Name, Buyer Contact, Product Name, COD Ammount, Buyer
/// Address, Manual FU, Status FU, dan Note sengaja tidak dibawa ke model
/// ini: bagian tersebut tidak ditampilkan di menu Stuck Order, dan API
/// enrichment untuk data buyer tidak dipakai.
class StuckOrder {
  const StuckOrder({
    required this.shipmentId,
    required this.latestStatus,
    required this.destinationStation,
    required this.latestOperationTime,
    required this.timeStuckHours,
    required this.values,
  });

  /// Nomor Shipment ID / waybill.
  final String shipmentId;

  /// Status terakhir (kolom `Latest Status`).
  final String latestStatus;

  /// Station tujuan (kolom `Destination Station`).
  final String destinationStation;

  /// Waktu operasi terakhir mentah dari export.
  final String latestOperationTime;

  /// Selisih jam dari [latestOperationTime] ke waktu referensi dataset.
  /// Null bila waktu tidak terparsing atau tidak positif.
  final double? timeStuckHours;

  /// Seluruh kolom non-eksklusi dari file export, sesuai urutan header.
  final Map<String, String> values;

  static const _excludedHeaders = <String>{
    'buyer name',
    'buyer contact',
    'product name',
    'buyer address',
    'cod ammount',
    'cod amount',
    'note',
    'manual fu',
    'status fu',
  };

  static String _normalizeHeader(String header) {
    return header
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'\s*\(\d+\)$'), '')
        .trim();
  }

  /// Header yang tidak boleh masuk model (data buyer, COD, alamat, dan
  /// kolom FU/Note lokal dashboard).
  static bool isExcludedHeader(String header) =>
      _excludedHeaders.contains(_normalizeHeader(header));

  String valueOf(String header) {
    final needle = _normalizeHeader(header);
    for (final entry in values.entries) {
      if (_normalizeHeader(entry.key) == needle) return entry.value;
    }
    return '';
  }

  String get stationName => valueOf('Station Name');

  String get zoneName => valueOf('Zone Name');

  String get zoneId => valueOf('Zone ID');

  String get orderAccount => valueOf('Order Account');

  String get inboundTime => valueOf('Inbound Time');

  String get lmHubAging => valueOf('LM Hub Aging');

  String get lmHubDays => valueOf('LM Hub Days');

  String get latestUserName => valueOf('Latest User Name');

  String get deliveryAttempts {
    final value = valueOf('Delivery Attempts');
    if (value.isNotEmpty) return value;
    return valueOf('No. Attempts');
  }

  /// Label Time Stuck seperti tabel Priority Monitoring AM_V2:
  /// `5 jam` untuk <= 24 jam, sisanya `2 hari`, dan `-` bila tidak valid.
  String get timeStuckLabel => timeStuckLabelFor(timeStuckHours);

  /// Bucket filter Time Stuck seperti `getPriorityTimeStuckBucket`:
  /// `5 jam`, `1 hari`, `2 hari`, `> 2 Hari`, atau `-`.
  String get timeStuckBucket => timeStuckBucketFor(timeStuckHours);

  String get searchText => [
    shipmentId,
    latestStatus,
    destinationStation,
    ...values.values,
  ].join(' ').toLowerCase();

  static String timeStuckLabelFor(double? hours) {
    if (hours == null || !hours.isFinite || hours <= 0) return '-';
    if (hours <= 24) return '${hours.floor()} jam';
    return '${(hours / 24).floor()} hari';
  }

  static String timeStuckBucketFor(double? hours) {
    if (hours == null || !hours.isFinite || hours <= 0) return '-';
    if (hours <= 24) return '${hours.floor()} jam';
    final days = (hours / 24).floor();
    if (days <= 2) return '$days hari';
    return '> 2 Hari';
  }

  /// Menghitung jam stuck dari teks waktu operasi terakhir.
  static double? hoursStuckSince(String raw, DateTime referenceTime) {
    final parsed = parseOperationTime(raw);
    if (parsed == null) return null;
    final diff = referenceTime.difference(parsed);
    if (diff.inSeconds <= 0) return null;
    return diff.inSeconds / 3600;
  }

  /// Mem-parsing waktu dari export (`yyyy-MM-dd HH:mm:ss` dan format
  /// Indonesia `dd/MM/yyyy HH:mm:ss`).
  static DateTime? parseOperationTime(String raw) {
    final text = raw.trim();
    if (text.isEmpty || text == '-') return null;

    final direct = DateTime.tryParse(text);
    if (direct != null) return direct;

    final slashes = RegExp(
      r'^(\d{4})/(\d{1,2})/(\d{1,2})[ ](\d{1,2}):(\d{2})(?::(\d{2}))?',
    ).firstMatch(text);
    if (slashes != null) {
      return DateTime.tryParse(
        '${slashes[1]}-${_two(int.parse(slashes[2]!))}-'
        '${_two(int.parse(slashes[3]!))} '
        '${_two(int.parse(slashes[4]!))}:${slashes[5]}'
        '${slashes[6] != null ? ':${slashes[6]}' : ':00'}',
      );
    }

    final dayFirst = RegExp(
      r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})[ ](\d{1,2}):(\d{2})'
      r'(?::(\d{2}))?',
    ).firstMatch(text);
    if (dayFirst != null) {
      return DateTime.tryParse(
        '${dayFirst[3]}-${_two(int.parse(dayFirst[2]!))}-'
        '${_two(int.parse(dayFirst[1]!))} '
        '${_two(int.parse(dayFirst[4]!))}:${dayFirst[5]}'
        '${dayFirst[6] != null ? ':${dayFirst[6]}' : ':00'}',
      );
    }

    return null;
  }

  static String _two(int value) => value.toString().padLeft(2, '0');
}

/// Kumpulan data Backlog beserta aturan Priority Monitoring AM_V2:
/// status bukan `Delivering` dan Destination Station sama dengan station
/// yang sedang aktif (berdasarkan ID atau nama station).
class StuckOrderDataset {
  const StuckOrderDataset({required this.orders, required this.updatedAt});

  final List<StuckOrder> orders;
  final DateTime updatedAt;

  int get total => orders.length;

  /// Baris Priority Monitoring untuk station aktif, sudah terurut seperti
  /// dashboard: status `LMHub_Received` di atas (sisanya alfabetis), lalu
  /// Time Stuck terlama di atas.
  List<StuckOrder> priorityOrdersFor({int? stationId, String? stationName}) {
    final idNeedle = stationId?.toString().trim().toLowerCase() ?? '';
    final nameNeedle = stationName?.trim().toLowerCase() ?? '';
    if (idNeedle.isEmpty && nameNeedle.isEmpty) return const [];

    final filtered = orders.where((order) {
      if (order.latestStatus.trim().toLowerCase() == 'delivering') {
        return false;
      }
      final dest = order.destinationStation.trim().toLowerCase();
      return dest == idNeedle || dest == nameNeedle;
    }).toList();

    return sortedPriority(filtered);
  }

  /// Mengurutkan baris seperti DataTable Priority Monitoring AM_V2.
  static List<StuckOrder> sortedPriority(List<StuckOrder> rows) {
    final statuses = <String>{};
    for (final row in rows) {
      statuses.add(
        row.latestStatus.trim().isEmpty ? '-' : row.latestStatus.trim(),
      );
    }
    final ordered = statuses.toList()
      ..sort((a, b) {
        if (a == 'LMHub_Received' && b != 'LMHub_Received') return -1;
        if (b == 'LMHub_Received' && a != 'LMHub_Received') return 1;
        return a.toLowerCase().compareTo(b.toLowerCase());
      });
    final rank = <String, int>{
      for (var i = 0; i < ordered.length; i++) ordered[i]: i,
    };

    final sorted = [...rows];
    sorted.sort((a, b) {
      final aStatus = a.latestStatus.trim().isEmpty
          ? '-'
          : a.latestStatus.trim();
      final bStatus = b.latestStatus.trim().isEmpty
          ? '-'
          : b.latestStatus.trim();
      final byRank =
          (rank[aStatus] ?? ordered.length) - (rank[bStatus] ?? ordered.length);
      if (byRank != 0) return byRank;

      final aHours = a.timeStuckHours ?? -1;
      final bHours = b.timeStuckHours ?? -1;
      final byHours = bHours.compareTo(aHours);
      if (byHours != 0) return byHours;

      return a.shipmentId.compareTo(b.shipmentId);
    });
    return sorted;
  }

  /// Hitungan per status, terurut jumlah terbanyak (lalu alfabetis).
  static Map<String, int> statusCounts(List<StuckOrder> rows) {
    final counts = <String, int>{};
    for (final row in rows) {
      final status = row.latestStatus.trim().isEmpty
          ? 'N/A'
          : row.latestStatus.trim();
      counts[status] = (counts[status] ?? 0) + 1;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
    return Map.unmodifiable(Map.fromEntries(entries));
  }

  static int countStatus(List<StuckOrder> rows, String status) {
    final needle = status.trim().toLowerCase();
    return rows
        .where((row) => row.latestStatus.trim().toLowerCase() == needle)
        .length;
  }

  static int countBucket(List<StuckOrder> rows, String bucket) {
    return rows.where((row) => row.timeStuckBucket == bucket).length;
  }
}
