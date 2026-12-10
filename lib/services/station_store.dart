import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/spx_station.dart';

/// Menyimpan daftar station per akun SPX di perangkat.
///
/// Key memakai hash akun agar aman dipakai sebagai nama key
/// SharedPreferences dan tidak bergantung pada karakter cookie.
class StationStore {
  static const _keyPrefix = 'spx_stations_';

  String _keyFor(String accountId) {
    final digest = md5.convert(utf8.encode(accountId)).toString();
    return '$_keyPrefix$digest';
  }

  Future<void> save(String accountId, SpxStationList stationList) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyFor(accountId), jsonEncode(stationList.toJson()));
  }

  Future<SpxStationList?> load(String accountId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyFor(accountId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SpxStationList.fromJson(decoded);
      }
    } catch (_) {
      // Abaikan cache yang rusak.
    }
    return null;
  }

  Future<void> clear(String accountId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_keyFor(accountId));
  }
}
