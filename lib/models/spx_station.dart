/// Jenis modul dari sebuah station SPX.
///
/// Contoh: `Subang Hub` = [lastMile], `Subang First Mile Hub` =
/// [firstMileHub], `Admin` = [admin]. Program POH hanya mencari data
/// untuk modul Last Mile.
enum SpxStationModuleKind {
  /// Hub Last Mile biasa (mis. `Subang Hub`).
  lastMile,

  /// First Mile Hub (mis. `Subang First Mile Hub`).
  firstMileHub,

  /// Modul Admin (bukan Last Mile maupun First Mile Hub).
  admin,

  /// Bukan Hub Last Mile, First Mile Hub, maupun Admin (mis. sorting
  /// center, pickup point, agency).
  other,
}

/// Satu station SPX yang bisa diakses oleh akun yang sedang login.
class SpxStation {
  const SpxStation({required this.id, required this.name, this.code});

  final int id;
  final String name;
  final String? code;

  /// True jika station termasuk Hub (admin / first mile hub).
  ///
  /// Modul non-Hub seperti sorting center, pickup point, atau agency tidak
  /// bisa dipakai untuk data POH.
  bool get isHub {
    final normalizedName = name.toLowerCase();
    final normalizedCode = (code ?? '').toLowerCase();
    final combined = '$normalizedName $normalizedCode';

    final isFirstMile =
        normalizedName.contains('first mile') ||
        normalizedName.contains('firstmile') ||
        normalizedName.contains('fm hub') ||
        normalizedCode.contains('fmh');
    final isAdmin =
        normalizedName.contains('admin') || normalizedCode.contains('admin');

    return combined.contains('hub') || isFirstMile || isAdmin;
  }

  /// Jenis modul station ini: Last Mile, First Mile Hub, Admin, atau
  /// bukan Hub.
  ///
  /// First Mile dicek lebih dulu karena namanya juga mengandung "Hub"
  /// (mis. `Subang First Mile Hub` bukan modul Last Mile). Admin adalah
  /// modul tersendiri, bukan Last Mile maupun First Mile Hub.
  SpxStationModuleKind get moduleKind {
    final normalizedName = name.toLowerCase();
    final normalizedCode = (code ?? '').toLowerCase();

    final isFirstMile =
        normalizedName.contains('first mile') ||
        normalizedName.contains('firstmile') ||
        normalizedName.contains('fm hub') ||
        normalizedName.contains('fmhub') ||
        normalizedCode.contains('fmh');
    if (isFirstMile) return SpxStationModuleKind.firstMileHub;

    final isAdmin =
        normalizedName.contains('admin') || normalizedCode.contains('admin');
    if (isAdmin) return SpxStationModuleKind.admin;

    if (normalizedName.contains('hub') || normalizedCode.contains('hub')) {
      return SpxStationModuleKind.lastMile;
    }
    return SpxStationModuleKind.other;
  }

  /// True jika station termasuk modul Last Mile (Hub biasa).
  bool get isLastMile => moduleKind == SpxStationModuleKind.lastMile;

  /// True jika station termasuk modul Admin.
  bool get isAdminModule => moduleKind == SpxStationModuleKind.admin;

  /// True jika station termasuk First Mile Hub.
  bool get isFirstMileHub => moduleKind == SpxStationModuleKind.firstMileHub;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (code != null) 'code': code,
  };

  factory SpxStation.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final id = rawId is num
        ? rawId.toInt()
        : int.tryParse(rawId?.toString() ?? '') ?? 0;
    return SpxStation(
      id: id,
      name: (json['name'] ?? json['station_name'] ?? '').toString(),
      code: json['code']?.toString(),
    );
  }
}

/// Hasil endpoint `current_user/station_list`.
class SpxStationList {
  const SpxStationList({
    required this.stations,
    this.currentStationId,
    this.currentStationName,
    this.currentStationCode,
  });

  final List<SpxStation> stations;
  final int? currentStationId;
  final String? currentStationName;
  final String? currentStationCode;

  Map<String, dynamic> toJson() => {
    'stations': stations.map((station) => station.toJson()).toList(),
    if (currentStationId != null) 'currentStationId': currentStationId,
    if (currentStationName != null) 'currentStationName': currentStationName,
    if (currentStationCode != null) 'currentStationCode': currentStationCode,
  };

  factory SpxStationList.fromJson(Map<String, dynamic> json) {
    final rawStations = json['stations'];
    final stations = <SpxStation>[];
    if (rawStations is List) {
      for (final item in rawStations) {
        if (item is Map<String, dynamic>) {
          final station = SpxStation.fromJson(item);
          if (station.id != 0 && station.name.isNotEmpty) {
            stations.add(station);
          }
        }
      }
    }
    final rawId = json['currentStationId'];
    return SpxStationList(
      stations: stations,
      currentStationId: rawId is num
          ? rawId.toInt()
          : int.tryParse(rawId?.toString() ?? ''),
      currentStationName: json['currentStationName']?.toString(),
      currentStationCode: json['currentStationCode']?.toString(),
    );
  }
}
