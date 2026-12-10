/// Satu courier pada daftar Penalty Point SPX.
class PenaltyDriver {
  const PenaltyDriver({
    required this.driverId,
    required this.driverName,
    required this.stations,
    required this.currentPenaltyPoints,
    this.driverFunctionType = const [],
    this.contractGroup = '',
    this.agencyId,
    this.agencyName = '',
  });

  final int driverId;
  final String driverName;
  final List<String> stations;
  final int currentPenaltyPoints;
  final List<String> driverFunctionType;
  final String contractGroup;
  final int? agencyId;
  final String agencyName;

  bool get hasPenalty => currentPenaltyPoints > 0;

  /// Station ID diambil dari format `"[1846] Subang Hub"`.
  Set<int> get stationIds {
    final ids = <int>{};
    final pattern = RegExp(r'\[(\d+)\]');
    for (final station in stations) {
      final match = pattern.firstMatch(station);
      final id = int.tryParse(match?.group(1) ?? '');
      if (id != null) ids.add(id);
    }
    return ids;
  }

  factory PenaltyDriver.fromJson(Map<String, dynamic> json) {
    final stations = <String>[];
    final rawStations = json['station'];
    if (rawStations is List) {
      for (final item in rawStations) {
        final text = item?.toString().trim() ?? '';
        if (text.isNotEmpty) stations.add(text);
      }
    }

    final functions = <String>[];
    final rawFunctions = json['driver_function_type'];
    if (rawFunctions is List) {
      for (final item in rawFunctions) {
        final text = item?.toString().trim() ?? '';
        if (text.isNotEmpty) functions.add(text);
      }
    }

    final rawPoints = json['current_penalty_points'];
    final points = rawPoints is num
        ? rawPoints.toInt()
        : int.tryParse(rawPoints?.toString() ?? '') ?? 0;
    final rawDriverId = json['driver_id'];
    final driverId = rawDriverId is num
        ? rawDriverId.toInt()
        : int.tryParse(rawDriverId?.toString() ?? '') ?? 0;
    final rawAgencyId = json['agency_id'];

    return PenaltyDriver(
      driverId: driverId,
      driverName: (json['driver_name'] ?? '').toString().trim(),
      stations: stations,
      currentPenaltyPoints: points,
      driverFunctionType: functions,
      contractGroup: (json['contract_group'] ?? '').toString().trim(),
      agencyId: rawAgencyId is num
          ? rawAgencyId.toInt()
          : int.tryParse(rawAgencyId?.toString() ?? ''),
      agencyName: (json['agency_name'] ?? '').toString().trim(),
    );
  }
}

/// Hasil lengkap (semua halaman) endpoint penalty list.
class PenaltyResult {
  const PenaltyResult({required this.total, required this.drivers});

  final int total;
  final List<PenaltyDriver> drivers;
}

/// Satu item pelanggaran pada detail penalty courier.
class PenaltyViolationItem {
  const PenaltyViolationItem({
    required this.driverId,
    required this.violationDate,
    required this.violationCase,
    required this.violationDescription,
    required this.addOrSubtract,
    required this.penaltyPoints,
    required this.caseId,
    required this.createTime,
  });

  final int driverId;
  final String violationDate;
  final String violationCase;
  final String violationDescription;
  final String addOrSubtract;
  final int penaltyPoints;
  final int caseId;
  final int createTime;

  bool get isAdd => addOrSubtract == '+';

  factory PenaltyViolationItem.fromJson(Map<String, dynamic> json) {
    int toInt(dynamic value) => value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '') ?? 0;

    return PenaltyViolationItem(
      driverId: toInt(json['driver_id']),
      violationDate: (json['violation_date'] ?? '').toString().trim(),
      violationCase: (json['violation_case'] ?? '').toString().trim(),
      violationDescription: (json['violation_description'] ?? '')
          .toString()
          .trim(),
      addOrSubtract: (json['add_or_subtract'] ?? '').toString().trim(),
      penaltyPoints: toInt(json['penalty_points']),
      caseId: toInt(json['case_id']),
      createTime: toInt(json['create_time']),
    );
  }
}

/// Detail penalty satu courier dari endpoint `penalty/detail`.
class PenaltyDetail {
  const PenaltyDetail({
    required this.driverId,
    required this.driverName,
    required this.currentPenaltyPoints,
    required this.items,
    this.penaltyTierMessage = '',
  });

  final int driverId;
  final String driverName;
  final int currentPenaltyPoints;

  /// Seluruh `penalty_item`, terurut dari API (terbaru di atas).
  final List<PenaltyViolationItem> items;
  final String penaltyTierMessage;

  /// Item `"+"` pembentuk poin saat ini.
  ///
  /// Dihitung dari atas ke bawah: item `"+"` menambah poin berjalan,
  /// item `"-"` (banding diterima / reset) menguranginya. Pengambilan
  /// berhenti begitu poin berjalan sama dengan [currentPenaltyPoints];
  /// hanya item `"+"` yang sampai titik itu yang dikembalikan.
  List<PenaltyViolationItem> get contributingItems {
    if (currentPenaltyPoints <= 0) return const [];

    final contributing = <PenaltyViolationItem>[];
    var running = 0;
    for (final item in items) {
      if (item.isAdd) {
        running += item.penaltyPoints;
        contributing.add(item);
      } else if (item.addOrSubtract == '-') {
        running -= item.penaltyPoints;
      }
      if (running == currentPenaltyPoints) break;
    }
    return contributing;
  }

  factory PenaltyDetail.fromJson(Map<String, dynamic> json) {
    int toInt(dynamic value) => value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '') ?? 0;

    final items = <PenaltyViolationItem>[];
    final rawItems = json['penalty_item'];
    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is Map<String, dynamic>) {
          items.add(PenaltyViolationItem.fromJson(item));
        }
      }
    }

    var tierMessage = '';
    final tierInfo = json['penalty_tier_info'];
    if (tierInfo is Map<String, dynamic>) {
      tierMessage = (tierInfo['penalty_tier_message'] ?? '').toString().trim();
    }

    return PenaltyDetail(
      driverId: toInt(json['driver_id']),
      driverName: (json['driver_name'] ?? '').toString().trim(),
      currentPenaltyPoints: toInt(json['current_penalty_points']),
      items: items,
      penaltyTierMessage: tierMessage,
    );
  }
}
