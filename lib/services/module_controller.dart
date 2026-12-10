import 'package:flutter/foundation.dart';

import '../models/spx_station.dart';
import 'cookie_extractor.dart';
import 'session_store.dart';
import 'spx_api_service.dart';
import 'station_store.dart';

/// Sumber data bersama untuk sesi SPX dan modul/station aktif.
///
/// Dipakai oleh header aplikasi dan menu POH agar perubahan station langsung
/// terlihat di semua halaman yang memakai controller ini.
class ModuleController extends ChangeNotifier {
  ModuleController({
    SpxApiService? apiService,
    SessionStore? sessionStore,
    StationStore? stationStore,
  }) : _apiService = apiService ?? SpxApiService(),
       _sessionStore = sessionStore ?? SessionStore(),
       _stationStore = stationStore ?? StationStore();

  final SpxApiService _apiService;
  final SessionStore _sessionStore;
  final StationStore _stationStore;

  Session? _session;
  List<SpxStation> _stations = const [];
  SpxActiveModule? _activeModule;
  bool _loading = false;
  bool _failed = false;
  int? _switchingStationId;
  bool _disposed = false;

  Session? get session => _session;

  List<SpxStation> get stations => _stations;

  SpxActiveModule? get activeModule => _activeModule;

  bool get loading => _loading;

  bool get failed => _failed;

  int? get switchingStationId => _switchingStationId;

  bool get isLoggedIn => _session?.looksLoggedIn ?? false;

  SpxStation? get activeStation {
    final id = _activeModule?.stationId;
    if (id == null) return null;
    for (final station in _stations) {
      if (station.id == id) return station;
    }
    return null;
  }

  /// True jika modul aktif termasuk station Hub (admin / first mile hub).
  bool get isHubModule {
    final station = activeStation;
    if (station != null) return station.isHub;

    final active = _activeModule;
    if (active == null) return false;
    return SpxStation(
      id: active.stationId ?? 0,
      name: active.name,
      code: active.stationCode,
    ).isHub;
  }

  List<SpxStation> get hubStations =>
      _stations.where((station) => station.isHub).toList(growable: false);

  /// Jenis modul station yang sedang aktif.
  SpxStationModuleKind get activeModuleKind {
    final station = activeStation;
    if (station != null) return station.moduleKind;

    final active = _activeModule;
    if (active == null) return SpxStationModuleKind.other;
    return SpxStation(
      id: active.stationId ?? 0,
      name: active.name,
      code: active.stationCode,
    ).moduleKind;
  }

  /// True jika modul aktif termasuk Last Mile (Hub biasa).
  ///
  /// First Mile Hub dan Admin bukan modul Last Mile, sehingga data POH
  /// tidak boleh dicari di modul tersebut.
  bool get isLastMileModule =>
      _activeModule != null &&
      activeModuleKind == SpxStationModuleKind.lastMile;

  List<SpxStation> get lastMileStations =>
      _stations.where((station) => station.isLastMile).toList(growable: false);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  /// Memuat sesi dan modul aktif. Cache station dipakai lebih dulu agar UI
  /// langsung terisi, lalu data terbaru diambil dari server.
  Future<void> load({bool remote = true}) async {
    _session = await _sessionStore.load();

    final session = _session;
    if (session != null && session.looksLoggedIn) {
      final cached = await _stationStore.load(session.accountId);
      if (cached != null) {
        _stations = cached.stations;
        _activeModule = SpxApiService.activeModuleFrom(cached);
      }
    } else {
      _stations = const [];
      _activeModule = null;
    }
    _notify();

    if (remote && session != null && session.looksLoggedIn) {
      await refresh();
    }
  }

  /// Mengambil ulang daftar station dan modul aktif dari server SPX.
  Future<void> refresh() async {
    if (_loading) return;

    final session = _session ?? await _sessionStore.load();
    _session = session;

    if (session == null || !session.looksLoggedIn) {
      _activeModule = null;
      _loading = false;
      _notify();
      return;
    }

    _loading = true;
    _failed = false;
    _notify();

    try {
      final result = await _fetchStations(session);
      if (result != null) {
        _stations = result.stations;
        _activeModule = SpxApiService.activeModuleFrom(result) ?? _activeModule;
        try {
          await _stationStore.save(session.accountId, result);
        } catch (_) {
          // Cache gagal disimpan tidak menggagalkan modul aktif.
        }
      }
      _failed = false;
    } catch (_) {
      _failed = true;
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// Mengganti modul aktif lewat `change_station`, lalu menyegarkan daftar
  /// station agar status aktif dan cache ikut berubah.
  Future<void> switchStation(SpxStation station) async {
    if (_switchingStationId != null) return;
    if (station.id == _activeModule?.stationId) return;

    _switchingStationId = station.id;
    _notify();

    try {
      final cookie = await resolveCookie();
      if (cookie.isEmpty) {
        throw const FormatException(
          'Sesi SPX belum tersedia. Login SPX terlebih dahulu.',
        );
      }

      await _apiService.changeStation(cookie: cookie, stationId: station.id);

      final session = _session ?? await _sessionStore.load();
      _session = session;

      SpxStationList? result;
      try {
        result = await _fetchStations(session);
      } catch (_) {
        result = null;
      }

      if (result != null) {
        _stations = result.stations;
        _activeModule =
            SpxApiService.activeModuleFrom(result) ??
            SpxActiveModule(
              name: station.name,
              stationId: station.id,
              stationCode: station.code,
            );
        if (session != null) {
          try {
            await _stationStore.save(session.accountId, result);
          } catch (_) {
            // Abaikan kegagalan cache.
          }
        }
      } else {
        _activeModule = SpxActiveModule(
          name: station.name,
          stationId: station.id,
          stationCode: station.code,
        );
      }

      _failed = false;
    } finally {
      _switchingStationId = null;
      _notify();
    }
  }

  /// Membersihkan state setelah logout.
  void clear() {
    _session = null;
    _stations = const [];
    _activeModule = null;
    _loading = false;
    _failed = false;
    _switchingStationId = null;
    _notify();
  }

  /// Cookie aktif dengan prioritas cookie WebView terbaru.
  Future<String> resolveCookie() async {
    final savedCookie = _session?.cookie.trim() ?? '';

    try {
      final cookie = (await CookieExtractor.readAllShopeeCookies()).trim();
      if (cookie.isNotEmpty && CookieExtractor.hasSession(cookie)) {
        return cookie;
      }
    } catch (_) {
      // Lanjut ke cookie tersimpan.
    }

    if (savedCookie.isEmpty) return '';

    await CookieExtractor.syncCookie(savedCookie);
    try {
      final cookie = (await CookieExtractor.readAllShopeeCookies()).trim();
      if (cookie.isNotEmpty && CookieExtractor.hasSession(cookie)) {
        return cookie;
      }
    } catch (_) {
      // Gunakan cookie tersimpan sebagai fallback.
    }

    return savedCookie;
  }

  Future<SpxStationList?> _fetchStations(Session? session) async {
    final savedCookie = session?.cookie.trim() ?? '';
    String? browserCookie;

    try {
      final cookie = (await CookieExtractor.readAllShopeeCookies()).trim();
      if (cookie.isNotEmpty && CookieExtractor.hasSession(cookie)) {
        browserCookie = cookie;
      }
    } catch (_) {
      // Cookie tersimpan akan disinkronkan di bawah.
    }

    if (browserCookie == null && savedCookie.isNotEmpty) {
      await CookieExtractor.syncCookie(savedCookie);
      try {
        final cookie = (await CookieExtractor.readAllShopeeCookies()).trim();
        if (cookie.isNotEmpty && CookieExtractor.hasSession(cookie)) {
          browserCookie = cookie;
        }
      } catch (_) {
        // Gunakan cookie tersimpan sebagai fallback.
      }
    }

    final candidates = <String>[];
    if (browserCookie != null) candidates.add(browserCookie);
    if (savedCookie.isNotEmpty && !candidates.contains(savedCookie)) {
      candidates.add(savedCookie);
    }
    if (candidates.isEmpty) return null;

    Object? lastError;
    for (final cookie in candidates) {
      try {
        return await _apiService.fetchStationList(cookie);
      } catch (error) {
        lastError = error;
      }
    }

    throw lastError ?? const FormatException('Cookie SPX tidak tersedia');
  }

  static String friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('401')) {
      return 'Sesi SPX tidak valid atau kedaluwarsa. '
          'Login ulang SPX terlebih dahulu.';
    }
    if (error is FormatException) return error.message;
    return 'Gagal mengganti modul. Coba lagi.';
  }
}
