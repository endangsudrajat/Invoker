import 'dart:async';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../models/penalty_driver.dart';
import '../models/spx_station.dart';
import '../providers/finance_provider.dart';
import '../services/cookie_extractor.dart';
import '../services/module_controller.dart';
import '../services/session_store.dart';
import '../services/spx_api_service.dart';
import '../services/station_store.dart';
import '../theme/app_colors.dart';
import '../utils/date_formatter.dart';
import '../widgets/account_popup.dart';
import '../widgets/email_avatar.dart';
import '../widgets/toast_banner.dart';
import 'login_screen.dart';

class StatisticsScreen extends StatefulWidget {
  final FinanceProvider provider;

  /// Controller modul bersama (dipakai header & POH). Jika diberikan,
  /// perubahan sesi/modul dari halaman ini disinkronkan ke controller
  /// dari cache station agar guard Last Mile di POH selalu terbaru.
  final ModuleController? controller;

  const StatisticsScreen({super.key, required this.provider, this.controller});

  /// Filter courier untuk search pada sheet "Semua Courier Berpenalty".
  ///
  /// Keyword dicocokkan tanpa peka huruf besar/kecil terhadap nama courier,
  /// agency, nama station, dan ID courier. Keyword kosong menampilkan semua.
  static List<PenaltyDriver> filterPenaltyDrivers(
    List<PenaltyDriver> drivers,
    String keyword,
  ) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return drivers;

    bool matches(PenaltyDriver driver) {
      if (driver.driverName.toLowerCase().contains(query)) return true;
      if (driver.agencyName.toLowerCase().contains(query)) return true;
      if ('${driver.driverId}'.contains(query)) return true;
      for (final station in driver.stations) {
        if (station.toLowerCase().contains(query)) return true;
      }
      return false;
    }

    return drivers.where(matches).toList();
  }

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  final SpxApiService _spxApiService = SpxApiService();
  final SessionStore _sessionStore = SessionStore();
  final StationStore _stationStore = StationStore();

  Session? _accountSession;
  List<Session> _savedAccounts = const [];
  List<SpxStation> _stations = const [];
  PackageInfo? _packageInfo;
  SpxActiveModule? _activeModule;
  bool _loadingModule = false;
  bool _moduleLoadFailed = false;
  bool _loadingAccount = true;

  PenaltyResult? _penaltyResult;
  Map<int, PenaltyDetail> _penaltyDetails = const {};
  List<SpxStation> _penaltyStations = const [];
  DateTime? _penaltyUpdatedAt;
  bool _penaltyLoading = false;
  bool _penaltyHasLoaded = false;
  String? _penaltyError;

  static const _months = <String>[
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  Future<String> _resolveCookie() async {
    try {
      final cookie = (await CookieExtractor.readAllShopeeCookies()).trim();
      if (cookie.isNotEmpty && CookieExtractor.hasSession(cookie)) {
        return cookie;
      }
    } catch (_) {
      // Lanjut ke cookie sesi tersimpan.
    }

    final session = await SessionStore().load();
    final savedCookie = session?.cookie.trim() ?? '';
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

  @override
  void initState() {
    super.initState();
    _loadAccount();
    _loadPackageInfo();
  }

  Future<void> _loadPackageInfo() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _packageInfo = packageInfo);
    } catch (_) {
      // Versi tetap bisa ditampilkan setelah info paket berhasil dibaca.
    }
  }

  Future<void> _loadAccount() async {
    final session = await _sessionStore.load();
    final accounts = await _sessionStore.loadAccounts();
    SpxStationList? cachedStations;
    if (session != null && session.looksLoggedIn) {
      cachedStations = await _stationStore.load(session.accountId);
    }
    if (!mounted) return;
    setState(() {
      _accountSession = session;
      _savedAccounts = accounts;
      _stations = cachedStations?.stations ?? const [];
      _loadingAccount = false;
      _activeModule = null;
      _moduleLoadFailed = false;
      _penaltyResult = null;
      _penaltyDetails = const {};
      _penaltyStations = const [];
      _penaltyUpdatedAt = null;
      _penaltyHasLoaded = false;
      _penaltyError = null;
    });
    widget.provider.setSpxAccountName(
      session != null && session.looksLoggedIn
          ? session.prettyDisplayName
          : null,
    );
    _syncModuleController();

    if (session != null && session.looksLoggedIn) {
      unawaited(_loadActiveModule(session));
    }
  }

  Future<void> _loadActiveModule(Session? session) async {
    if (session == null ||
        !session.looksLoggedIn ||
        session.cookie.trim().isEmpty) {
      if (!mounted) return;
      setState(() {
        _activeModule = null;
        _moduleLoadFailed = false;
        _loadingModule = false;
      });
      return;
    }

    if (_loadingModule) return;

    setState(() {
      _loadingModule = true;
      _moduleLoadFailed = false;
    });

    try {
      final result = await _fetchActiveStations(session);
      if (result != null) {
        try {
          await _stationStore.save(session.accountId, result);
        } catch (_) {
          // Gagal menyimpan cache tidak boleh menggagalkan modul aktif.
        }
      }
      if (!mounted) return;
      setState(() {
        _activeModule = SpxApiService.activeModuleFrom(result);
        if (result != null) _stations = result.stations;
        _moduleLoadFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _moduleLoadFailed = true);
    } finally {
      if (mounted) {
        setState(() => _loadingModule = false);
      }
    }
  }

  /// Mengambil modul aktif beserta seluruh station dengan prioritas cookie
  /// browser/WebView terbaru.
  ///
  /// Cookie browser dibaca dari semua cookie domain Shopee/SPX. Jika WebView
  /// belum mempunyai session, cookie sesi tersimpan disinkronkan ke WebView
  /// lalu dibaca ulang. Cookie tersimpan tetap menjadi fallback terakhir.
  Future<SpxStationList?> _fetchActiveStations(Session? session) async {
    final savedCookie = session?.cookie.trim() ?? '';
    String? browserCookie;

    try {
      final cookie = (await CookieExtractor.readAllShopeeCookies()).trim();
      if (cookie.isNotEmpty && CookieExtractor.hasSession(cookie)) {
        browserCookie = cookie;
      }
    } catch (_) {
      // Cookie tersimpan akan disinkronkan ke browser/WebView di bawah.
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
        return await _spxApiService.fetchStationList(cookie);
      } catch (error) {
        lastError = error;
      }
    }

    throw lastError ?? const FormatException('Cookie SPX tidak tersedia');
  }

  /// Baris kecil berisi icon kartu ID + nomor (pengganti teks "ID").
  ///
  /// ID dan code selalu tampil penuh satu baris tanpa patah kata (enter)
  /// dan tanpa terpotong (crop): teks tidak membungkus dan tidak di-ellipsis.
  Widget _idBadge({
    required String id,
    required Color muted,
    double fontSize = 9.5,
    String? suffix,
  }) {
    final style = TextStyle(
      fontFamily: 'Plus Jakarta Sans',
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      color: muted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final text = suffix == null ? id : '$id$suffix';

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Icon(Icons.badge_outlined, size: fontSize + 2.5, color: muted),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: style,
          ),
        ),
      ],
    );
  }

  /// Metrik station sebaris ("1 courier", "485 poin") sejajar ID station.
  ///
  /// Angka dan label tidak dipotong: label membungkus ke baris berikutnya
  /// bila ruang sempit.
  Widget _stationMetricInline({
    required String value,
    required String label,
    required Color valueColor,
    required Color muted,
  }) {
    return Wrap(
      alignment: WrapAlignment.end,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 3,
      children: [
        Text(
          value,
          style: TextStyle(
            fontFamily: 'Plus Jakarta Sans',
            fontSize: 11.5,
            height: 1.1,
            fontWeight: FontWeight.w800,
            color: valueColor,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          label,
          style: TextStyle(
            fontFamily: 'Plus Jakarta Sans',
            fontSize: 9.5,
            height: 1.1,
            fontWeight: FontWeight.w600,
            color: muted,
          ),
        ),
      ],
    );
  }

  bool _isHubStation(SpxStation station) {
    final name = station.name.toLowerCase();
    final code = (station.code ?? '').toLowerCase();
    final isFirstMile =
        name.contains('first mile') ||
        name.contains('firstmile') ||
        name.contains('fm hub') ||
        code.contains('fmh');
    if (isFirstMile) return false;
    return name.contains('hub') || code.contains('hub');
  }

  Future<void> _loadPenalty({List<SpxStation>? stations}) async {
    if (_penaltyLoading) return;

    setState(() {
      _penaltyLoading = true;
      _penaltyError = null;
      _penaltyHasLoaded = false;
      // Refresh dimulai: semua data lama dibersihkan agar hanya animasi
      // loading yang tampil sampai data baru siap.
      _penaltyResult = null;
      _penaltyDetails = const {};
      _penaltyStations = const [];
      _penaltyUpdatedAt = null;
    });

    try {
      final session = await _sessionStore.load();
      if (session == null || !session.looksLoggedIn) {
        throw const FormatException(
          'Sesi SPX belum tersedia. Login SPX terlebih dahulu.',
        );
      }

      final cookie = await _resolveCookie();
      if (cookie.trim().isEmpty) {
        throw const FormatException(
          'Sesi SPX belum tersedia. Login SPX terlebih dahulu.',
        );
      }

      var allStations = stations ?? _stations;
      if (allStations.isEmpty) {
        final cached = await _stationStore.load(session.accountId);
        allStations = cached?.stations ?? const [];
      }
      if (allStations.isEmpty) {
        final stationList = await _spxApiService.fetchStationList(cookie);
        if (stationList != null) {
          allStations = stationList.stations;
          try {
            await _stationStore.save(session.accountId, stationList);
          } catch (_) {
            // Cache gagal disimpan tidak menggagalkan data penalty.
          }
          if (mounted) {
            setState(() => _stations = stationList.stations);
          }
        }
      }

      final hubStations = allStations.where(_isHubStation).toList();
      if (hubStations.isEmpty) {
        throw const FormatException(
          'Tidak ada station Hub pada akses akun ini.',
        );
      }

      final rawResult = await _spxApiService.fetchPenaltyDrivers(
        cookie: cookie,
        stationIds: hubStations.map((station) => station.id).toList(),
      );

      // Flow: dari data Penalty Point, courier yang berpenalty saja yang
      // dicek statusnya ke driver/list. Hanya yang statusnya 0 yang
      // ditampilkan dan dihitung; selain itu disisihkan.
      final flaggedIds = <int>{
        for (final driver in rawResult.drivers)
          if (driver.hasPenalty && driver.driverId > 0) driver.driverId,
      };
      final activeIds = flaggedIds.isEmpty
          ? const <int>{}
          : await _spxApiService.fetchDriverIdsWithStatusZero(
              cookie: cookie,
              driverIds: flaggedIds,
            );
      final result = PenaltyResult(
        total: rawResult.total,
        drivers: rawResult.drivers
            .where(
              (driver) =>
                  !driver.hasPenalty || activeIds.contains(driver.driverId),
            )
            .toList(),
      );

      // Ambil detail pelanggaran courier aktif yang berpenalty, untuk
      // dropdown per courier dan summary violation_case terbanyak.
      // Kegagalan sebagian tidak menggagalkan data penalty utama.
      final activeFlaggedIds = <int>{
        for (final driver in result.drivers)
          if (driver.hasPenalty && driver.driverId > 0) driver.driverId,
      };
      var penaltyDetails = const <int, PenaltyDetail>{};
      if (activeFlaggedIds.isNotEmpty) {
        try {
          penaltyDetails = await _spxApiService.fetchPenaltyDetails(
            cookie: cookie,
            driverIds: activeFlaggedIds,
          );
        } catch (_) {
          penaltyDetails = const {};
        }
      }

      if (!mounted) return;
      setState(() {
        _penaltyStations = hubStations;
        _penaltyResult = result;
        _penaltyDetails = penaltyDetails;
        _penaltyUpdatedAt = DateTime.now();
        _penaltyHasLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _penaltyError = _penaltyFriendlyError(error));
    } finally {
      if (mounted) {
        setState(() => _penaltyLoading = false);
      }
    }
  }

  String _penaltyFriendlyError(Object error) {
    final text = error.toString();
    if (text.contains('401')) {
      return 'Sesi SPX tidak valid atau kedaluwarsa. '
          'Login ulang SPX terlebih dahulu.';
    }
    if (error is FormatException) return error.message;
    return 'Gagal memuat data Penalty Point. Coba lagi.';
  }

  String _moduleFriendlyError(Object error) {
    final text = error.toString();
    if (text.contains('401')) {
      return 'Sesi SPX tidak valid atau kedaluwarsa. '
          'Login ulang SPX terlebih dahulu.';
    }
    if (error is FormatException) return error.message;
    return 'Gagal mengganti modul. Coba lagi.';
  }

  List<PenaltyDriver> _flaggedDrivers(PenaltyResult? result) {
    final byId = <int, PenaltyDriver>{};
    if (result != null) {
      for (final driver in result.drivers) {
        if (!driver.hasPenalty) continue;
        final existing = byId[driver.driverId];
        if (existing == null ||
            driver.currentPenaltyPoints > existing.currentPenaltyPoints) {
          byId[driver.driverId] = driver;
        }
      }
    }
    return byId.values.toList()..sort(
      (a, b) => b.currentPenaltyPoints.compareTo(a.currentPenaltyPoints),
    );
  }

  List<_PenaltyStationStat> _penaltyStationStats(PenaltyResult? result) {
    final stats = <int, _PenaltyStationStat>{
      for (final station in _penaltyStations)
        station.id: _PenaltyStationStat(station),
    };
    if (result != null) {
      // Satu courier dihitung sekali per station, meski API mengembalikan
      // baris yang sama lebih dari sekali.
      final seenByStation = <int, Set<int>>{};
      for (final driver in result.drivers) {
        if (!driver.hasPenalty) continue;
        for (final stationId in driver.stationIds) {
          final stat = stats[stationId];
          if (stat == null) continue;
          final seen = seenByStation.putIfAbsent(stationId, () => <int>{});
          if (!seen.add(driver.driverId)) continue;
          stat.drivers += 1;
          stat.points += driver.currentPenaltyPoints;
        }
      }
    }
    final list = stats.values.toList()
      ..sort((a, b) {
        final byPoints = b.points.compareTo(a.points);
        if (byPoints != 0) return byPoints;
        return b.drivers.compareTo(a.drivers);
      });
    return list;
  }

  /// Ringkasan `violation_case` terbanyak dari pelanggaran pembentuk poin
  /// seluruh courier aktif yang berpenalty.
  List<_PenaltyCaseStat> _penaltyCaseStats() {
    final stats = <String, _PenaltyCaseStat>{};
    for (final entry in _penaltyDetails.entries) {
      for (final item in entry.value.contributingItems) {
        final caseText = item.violationCase.trim();
        if (caseText.isEmpty) continue;
        final stat = stats.putIfAbsent(
          caseText,
          () => _PenaltyCaseStat(caseText),
        );
        stat.violations += 1;
        stat.points += item.penaltyPoints;
        stat.driverIds.add(entry.key);
      }
    }
    final list = stats.values.toList()
      ..sort((a, b) {
        final byPoints = b.points.compareTo(a.points);
        if (byPoints != 0) return byPoints;
        return b.violations.compareTo(a.violations);
      });
    return list;
  }

  /// Ringkasan `violation_case` pada satu station, terurut poin terbanyak.
  List<_PenaltyCaseStat> _penaltyCaseStatsForStation(int stationId) {
    // Hubungkan tiap courier ke semua station pada record-nya.
    final stationIdsByDriver = <int, Set<int>>{};
    final result = _penaltyResult;
    if (result != null) {
      for (final driver in result.drivers) {
        stationIdsByDriver
            .putIfAbsent(driver.driverId, () => <int>{})
            .addAll(driver.stationIds);
      }
    }

    final stats = <String, _PenaltyCaseStat>{};
    for (final entry in _penaltyDetails.entries) {
      final driverStations = stationIdsByDriver[entry.key];
      if (driverStations == null || !driverStations.contains(stationId)) {
        continue;
      }
      for (final item in entry.value.contributingItems) {
        final caseText = item.violationCase.trim();
        if (caseText.isEmpty) continue;
        final stat = stats.putIfAbsent(
          caseText,
          () => _PenaltyCaseStat(caseText),
        );
        stat.violations += 1;
        stat.points += item.penaltyPoints;
        stat.driverIds.add(entry.key);
      }
    }
    final list = stats.values.toList()
      ..sort((a, b) {
        final byPoints = b.points.compareTo(a.points);
        if (byPoints != 0) return byPoints;
        return b.violations.compareTo(a.violations);
      });
    return list;
  }

  Future<void> _loginSpx() async {
    final addingAccount = _savedAccounts.isNotEmpty;
    if (addingAccount) {
      await CookieExtractor.clearAll();
    } else {
      await CookieExtractor.clear();
    }
    if (!mounted) return;

    final cookie = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            LoginScreen(autoReturn: true, addAccount: addingAccount),
      ),
    );
    if (cookie == null || cookie.trim().isEmpty) return;

    final newSession = Session(
      cookie: cookie,
      savedAt: DateTime.now(),
      source: 'webview',
    );
    final alreadySaved = _savedAccounts.any(
      (account) => account.isSameAccount(newSession),
    );

    await _sessionStore.save(cookie, source: 'webview');
    await _loadAccount();
    if (!mounted) return;
    ToastBanner.show(
      context,
      message: alreadySaved
          ? 'Akun SPX berhasil diperbarui.'
          : (addingAccount
                ? 'Akun SPX baru berhasil ditambahkan.'
                : 'Login SPX berhasil disimpan.'),
      icon: alreadySaved ? Icons.sync_rounded : Icons.check_circle,
    );
  }

  Future<void> _quickLoginAccount(Session account) async {
    await _sessionStore.switchTo(account);
    await _loadAccount();
    if (!mounted) return;
    ToastBanner.show(
      context,
      message: 'Masuk kembali sebagai ${account.prettyDisplayName}',
      icon: Icons.login,
    );
  }

  Future<void> _removeSavedAccount(Session account) async {
    final wasActive =
        _accountSession != null && account.isSameAccount(_accountSession!);
    await _sessionStore.removeAccount(account);
    if (wasActive) {
      await CookieExtractor.clear();
    }
    await _loadAccount();
  }

  Future<void> _confirmRemoveSavedAccount(Session account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Hapus akun?',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: Text(
            '${account.fullAccountLabel}\nAkun ini akan dihapus dari daftar.',
            style: const TextStyle(fontSize: 12.5, height: 1.35),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Hapus'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;

    await _removeSavedAccount(account);
    if (!mounted) return;
    ToastBanner.show(
      context,
      message: 'Akun tersimpan dihapus.',
      icon: Icons.delete_outline_rounded,
    );
  }

  Future<void> _reauthAccount(Session account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 36),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: const Text(
            'Perbarui password',
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: Text(
            '${account.fullAccountLabel}\n'
            'Masukkan password terbaru di halaman login resmi untuk '
            'memperbarui sesi akun ini.',
            style: const TextStyle(fontSize: 12.5, height: 1.35),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Lanjutkan'),
            ),
          ],
        );
      },
    );
    if (confirmed != true) return;

    await CookieExtractor.clearAll();
    if (!mounted) return;

    final cookie = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const LoginScreen(
          autoReturn: true,
          title: 'Perbarui Login',
          notice:
              'Masukkan password terbaru di halaman resmi. '
              'Sesi akun akan diperbarui setelah login berhasil.',
        ),
      ),
    );
    if (cookie == null || cookie.trim().isEmpty) return;

    final updated = Session(
      cookie: cookie,
      savedAt: DateTime.now(),
      source: 'webview',
    );
    final sameAccount = account.isSameAccount(updated);

    await _sessionStore.save(cookie, source: 'webview');
    await _loadAccount();
    if (!mounted) return;
    ToastBanner.show(
      context,
      message: sameAccount
          ? 'Login berhasil. Sesi ${account.prettyDisplayName} diperbarui.'
          : 'Login berhasil. Akun berbeda ditambahkan ke daftar.',
      icon: sameAccount
          ? Icons.verified_rounded
          : Icons.person_add_alt_1_rounded,
    );
  }

  Future<void> _logoutSpx() async {
    await CookieExtractor.clear();
    await _sessionStore.clear();
    widget.provider.setSpxAccountName(null);
    await _loadAccount();
    if (!mounted) return;
    ToastBanner.show(
      context,
      message: 'Sesi SPX aktif telah dikeluarkan.',
      icon: Icons.logout,
    );
  }

  String _initialsFrom(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
    return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
        .toUpperCase();
  }

  Widget _buildUserAvatar({required double radius}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final loggedIn = _accountSession != null && _accountSession!.looksLoggedIn;

    if (loggedIn) {
      final session = _accountSession!;
      return EmailAvatar(
        email: session.accountEmail,
        radius: radius,
        backgroundColor: AppColors.primaryFixed,
        fallbackChild: Text(
          _initialsFrom(session.prettyDisplayName),
          style: TextStyle(
            fontFamily: 'Plus Jakarta Sans',
            fontSize: radius * 0.8,
            fontWeight: FontWeight.w700,
            color: AppColors.onPrimaryFixed,
          ),
        ),
      );
    }

    return CircleAvatar(
      radius: radius,
      backgroundColor: isDark
          ? AppColors.surfaceContainerHighDark
          : AppColors.surfaceContainerHighLight,
      child: Icon(
        Icons.person_rounded,
        size: radius * 1.05,
        color: isDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight,
      ),
    );
  }

  Future<void> _showAccountPopup() async {
    await showAccountPopup(
      context,
      activeSession: _accountSession,
      savedAccounts: _savedAccounts,
      stations: _stations,
      activeModule: _activeModule,
      loadingModule: _loadingModule,
      moduleLoadFailed: _moduleLoadFailed,
      packageVersion: _packageInfo?.version,
      onRefreshModule: _refreshModuleForPopup,
      onSwitchStation: _switchStationForPopup,
      friendlyError: _moduleFriendlyError,
      onToggleTheme: () => widget.provider.toggleTheme(),
      onLogin: _loginSpx,
      onQuickLogin: _quickLoginAccount,
      onReauth: _reauthAccount,
      onRemoveAccount: _confirmRemoveSavedAccount,
      onLogout: _logoutSpx,
    );
  }

  /// Sinkronkan controller bersama dari cache station yang baru disimpan
  /// Penalty (tanpa request jaringan tambahan).
  void _syncModuleController() {
    final controller = widget.controller;
    if (controller == null) return;
    unawaited(controller.load(remote: false));
  }

  Future<AccountPopupRefreshResult> _refreshModuleForPopup() async {
    try {
      final session = await _sessionStore.load();
      final result = await _fetchActiveStations(session);
      if (result != null && session != null) {
        try {
          await _stationStore.save(session.accountId, result);
        } catch (_) {
          // Abaikan kegagalan cache.
        }
      }
      final module = SpxApiService.activeModuleFrom(result);
      final stations = result?.stations ?? _stations;
      if (mounted) {
        setState(() {
          _activeModule = module;
          _stations = stations;
          _moduleLoadFailed = false;
          _accountSession = session;
        });
      }
      if (result != null) _syncModuleController();
      return (module: module, stations: stations, session: session);
    } catch (_) {
      if (mounted) {
        setState(() => _moduleLoadFailed = true);
      }
      rethrow;
    }
  }

  /// Ganti modul aktif lewat API `change_station`, lalu segarkan daftar
  /// station agar status modul di popup dan data penalty ikut berubah.
  Future<AccountPopupSwitchResult> _switchStationForPopup(
    SpxStation station,
  ) async {
    final cookie = await _resolveCookie();
    if (cookie.trim().isEmpty) {
      throw const FormatException(
        'Sesi SPX belum tersedia. Login SPX terlebih dahulu.',
      );
    }

    await _spxApiService.changeStation(cookie: cookie, stationId: station.id);

    final session = await _sessionStore.load();
    SpxStationList? result;
    try {
      result = await _fetchActiveStations(session);
    } catch (_) {
      // Perubahan station tetap berhasil walau refresh gagal.
    }

    if (result != null && session != null) {
      try {
        await _stationStore.save(session.accountId, result);
      } catch (_) {
        // Abaikan kegagalan cache.
      }
    }

    final newModule =
        SpxApiService.activeModuleFrom(result) ??
        SpxActiveModule(
          name: station.name,
          stationId: station.id,
          stationCode: station.code,
        );
    final newStations = result?.stations ?? _stations;

    if (mounted) {
      setState(() {
        _activeModule = newModule;
        _stations = newStations;
        _moduleLoadFailed = false;
      });
    }
    if (result != null) _syncModuleController();

    unawaited(_loadPenalty(stations: newStations));
    return (module: newModule, stations: newStations);
  }

  String _formatDateTime(DateTime date) {
    String two(int part) => part.toString().padLeft(2, '0');
    return '${date.day} ${_months[date.month - 1]} ${date.year}, '
        '${two(date.hour)}:${two(date.minute)}:${two(date.second)} WIB';
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.provider;
    final isDark = provider.isDarkMode;
    final theme = Theme.of(context);
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              DateFormatter.formatGreeting(DateTime.now()),
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                color: muted,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              provider.hasSpxAccount ? 'Halo, ${provider.userName}!' : 'Halo!',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: Icon(isDark ? Icons.light_mode : Icons.dark_mode, size: 20),
            tooltip: isDark ? 'Mode Terang' : 'Mode Gelap',
            onPressed: () => provider.toggleTheme(),
          ),
          IconButton(
            icon: _buildUserAvatar(radius: 16),
            tooltip: 'Profil Pengguna',
            onPressed: _loadingAccount ? null : _showAccountPopup,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _buildPenaltyBody(isDark: isDark, theme: theme, muted: muted),
    );
  }

  Widget _buildPenaltyBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
  }) {
    final result = _penaltyResult;
    final flagged = _flaggedDrivers(result);
    final stationStats = _penaltyStationStats(result);
    final stationsWithPenalty = stationStats
        .where((stat) => stat.drivers > 0)
        .length;
    final totalFlagged = flagged.length;
    final totalPoints = flagged.fold<int>(
      0,
      (sum, driver) => sum + driver.currentPenaltyPoints,
    );
    final lastUpdateText = _penaltyUpdatedAt != null
        ? 'Last update: ${_formatDateTime(_penaltyUpdatedAt!)}'
        : null;

    // Saat refresh/update berjalan, semua data lama sudah dibersihkan di
    // _loadPenalty — tampilkan hanya animasi loading penuh sampai data baru
    // siap, agar user tahu aplikasi sedang mengupdate.
    if (_penaltyLoading && result == null) {
      return _buildPenaltyLoadingBody(
        isDark: isDark,
        theme: theme,
        muted: muted,
      );
    }

    // Data penalty sengaja tidak dimuat otomatis saat aplikasi dibuka.
    // User memulai pencarian lewat tombol di state awal ini.
    if (!_penaltyHasLoaded && result == null && _penaltyError == null) {
      return _buildPenaltyIdleBody(isDark: isDark, theme: theme, muted: muted);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        if (_penaltyError != null) ...[
          _buildErrorBanner(_penaltyError!, isDark, theme),
          const SizedBox(height: 12),
        ],
        _buildPenaltySummaryCard(
          isDark: isDark,
          theme: theme,
          totalFlagged: totalFlagged,
          totalPoints: totalPoints,
          stationsWithPenalty: stationsWithPenalty,
          stationCount: _penaltyStations.length,
          lastUpdateText: lastUpdateText,
          isRefreshing: _penaltyLoading,
          onRefresh: () => _loadPenalty(stations: _stations),
        ),
        const SizedBox(height: 12),
        _buildPenaltyStationSummary(
          isDark: isDark,
          theme: theme,
          stats: stationStats,
          muted: muted,
        ),
        const SizedBox(height: 12),
        _buildPenaltyViolationSummary(
          isDark: isDark,
          theme: theme,
          stats: _penaltyCaseStats(),
          muted: muted,
        ),
        const SizedBox(height: 12),
        _buildPenaltyDriverList(
          isDark: isDark,
          theme: theme,
          drivers: flagged,
          muted: muted,
        ),
      ],
    );
  }

  /// State awal halaman Penalty sebelum user memulai pencarian.
  ///
  /// Data tidak dimuat otomatis saat aplikasi dibuka; user menekan tombol
  /// "Cari Data" untuk memulai request ke server SPX.
  Widget _buildPenaltyIdleBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
  }) {
    final accent = isDark ? AppColors.tertiaryFixedDim : AppColors.tertiary;
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
          decoration: BoxDecoration(
            color: theme.cardTheme.color,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.manage_search_rounded,
                  size: 26,
                  color: accent,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Data penalty belum dimuat',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: headingColor,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Tekan tombol di bawah untuk mencari data penalty terbaru '
                'dari server SPX.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  height: 1.35,
                  color: muted,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () => _loadPenalty(stations: _stations),
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('Cari Data'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: isDark
                      ? AppColors.onTertiaryFixed
                      : AppColors.onTertiary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  textStyle: const TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Animasi loading penuh saat data penalty sedang dimuat/diupdate.
  ///
  /// Ditampilkan menggantikan seluruh konten Penalty setelah data lama
  /// dibersihkan, sampai hasil baru siap ditampilkan.
  Widget _buildPenaltyLoadingBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
  }) {
    final accent = isDark ? AppColors.tertiaryFixedDim : AppColors.tertiary;
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
          decoration: BoxDecoration(
            color: theme.cardTheme.color,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  strokeWidth: 3.5,
                  color: accent,
                ),
              ),
              const SizedBox(height: 16),
              _UpdatingDots(
                label: 'Memuat data penalty',
                color: muted,
                fontSize: 12,
              ),
              const SizedBox(height: 6),
              Text(
                'Mohon tunggu, data penalty sedang diperbarui.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: muted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < 3; i++) ...[
          Container(
            height: 92,
            decoration: BoxDecoration(
              color: theme.cardTheme.color,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor),
            ),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 130,
                  height: 12,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  height: 10,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 180,
                  height: 10,
                  decoration: BoxDecoration(
                    color: muted.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(5),
                  ),
                ),
              ],
            ),
          ),
          if (i < 2) const SizedBox(height: 12),
        ],
      ],
    );
  }

  Widget _buildPenaltySummaryCard({
    required bool isDark,
    required ThemeData theme,
    required int totalFlagged,
    required int totalPoints,
    required int stationsWithPenalty,
    required int stationCount,
    required String? lastUpdateText,
    required bool isRefreshing,
    required VoidCallback onRefresh,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final accent = isDark ? AppColors.tertiaryFixedDim : AppColors.tertiary;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.gavel_rounded, size: 23, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Courier dengan Penalty',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '$totalFlagged',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 28,
                        height: 1.1,
                        fontWeight: FontWeight.w800,
                        color: accent,
                      ),
                    ),
                    Text(
                      'Total courier berstatus active yang memiliki '
                      'Penalty Point',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Muat ulang data penalty',
                onPressed: isRefreshing ? null : onRefresh,
                icon: isRefreshing
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: muted,
                        ),
                      )
                    : Icon(Icons.refresh_rounded, size: 20, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(
            height: 1,
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          ),
          const SizedBox(height: 8),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _penaltyMetric(
                    theme: theme,
                    isDark: isDark,
                    muted: muted,
                    headingColor: headingColor,
                    accent: accent,
                    icon: Icons.gavel_rounded,
                    label: 'Total Poin',
                    value: '$totalPoints',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _penaltyMetric(
                    theme: theme,
                    isDark: isDark,
                    muted: muted,
                    headingColor: headingColor,
                    accent: accent,
                    icon: Icons.dashboard_rounded,
                    label: 'Berpenalty',
                    value: '$stationsWithPenalty',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _penaltyMetric(
                    theme: theme,
                    isDark: isDark,
                    muted: muted,
                    headingColor: headingColor,
                    accent: accent,
                    icon: Icons.dashboard_rounded,
                    label: 'Total Hub',
                    value: '$stationCount',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Summary courier berpenalty di station Hub saja.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 10,
              color: muted,
            ),
          ),
          if (lastUpdateText != null) ...[
            const SizedBox(height: 2),
            Text(
              lastUpdateText,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 9.5,
                color: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _penaltyMetric({
    required ThemeData theme,
    required bool isDark,
    required Color muted,
    required Color headingColor,
    required Color accent,
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.surfaceContainerHighDark
            : AppColors.surfaceContainerHighLight,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: accent),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 14.5,
                    height: 1.05,
                    fontWeight: FontWeight.w800,
                    color: headingColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            label,
            maxLines: 2,
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 8.5,
              height: 1.1,
              fontWeight: FontWeight.w600,
              color: muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPenaltyStationSummary({
    required bool isDark,
    required ThemeData theme,
    required List<_PenaltyStationStat> stats,
    required Color muted,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final accent = isDark ? AppColors.tertiaryFixedDim : AppColors.tertiary;
    // Hanya 5 station teratas yang tampil di halaman utama. Sisanya
    // bisa dilihat lewat tombol "Lihat Semua".
    final visibleStats = stats
        .where((stat) => stat.drivers > 0)
        .take(5)
        .toList();
    final hasMoreStations = stats.length > visibleStats.length;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    'Top 5 Station',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: headingColor,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.surfaceContainerHighDark
                          : AppColors.surfaceContainerHighLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${stats.length} Station',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasMoreStations)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _penaltyLoading
                      ? null
                      : () => _showAllPenaltyStationsSheet(stats),
                  child: const Text(
                    'Lihat Semua',
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          Divider(
            height: 14,
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          ),
          if (stats.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceContainerHighDark
                    : AppColors.surfaceContainerHighLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(Icons.inventory_2_outlined, size: 18, color: muted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _penaltyLoading
                          ? 'Memuat station...'
                          : 'Belum ada station Hub yang bisa dihitung.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else if (visibleStats.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceContainerHighDark
                    : AppColors.surfaceContainerHighLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_outlined,
                    size: 18,
                    color: Color(0xFF5B8C6A),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Tidak ada station dengan courier berpenalty > 0.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final (index, stat) in visibleStats.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 22,
                          child: Text(
                            '#${index + 1}',
                            style: TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.dashboard_rounded,
                          size: 15,
                          color: stat.drivers > 0 ? accent : muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            stat.station.name,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.visible,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: headingColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        const SizedBox(width: 30),
                        _idBadge(
                          id: '${stat.station.id}',
                          muted: muted,
                          suffix: stat.station.code != null
                              ? ' · ${stat.station.code}'
                              : null,
                        ),
                        const Spacer(),
                        Text(
                          '${stat.drivers} courier',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: stat.drivers > 0 ? accent : muted,
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 58,
                          child: Text(
                            '${stat.points} poin',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 9.5,
                              color: muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          if (hasMoreStations && visibleStats.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Klik Lihat Semua untuk melihat semua station.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildPenaltyViolationSummary({
    required bool isDark,
    required ThemeData theme,
    required List<_PenaltyCaseStat> stats,
    required Color muted,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final accent = isDark ? AppColors.tertiaryFixedDim : AppColors.tertiary;
    final visibleStats = stats.take(5).toList();
    final hasMoreCases = stats.length > visibleStats.length;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    'Top Violation Case',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: headingColor,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.surfaceContainerHighDark
                          : AppColors.surfaceContainerHighLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${stats.length} Kasus',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasMoreCases)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _penaltyLoading
                      ? null
                      : () => _showAllPenaltyCasesSheet(stats),
                  child: const Text(
                    'Lihat Semua',
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          Divider(
            height: 14,
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          ),
          if (stats.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceContainerHighDark
                    : AppColors.surfaceContainerHighLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Icon(
                    _penaltyLoading
                        ? Icons.schedule_rounded
                        : Icons.report_problem_outlined,
                    size: 18,
                    color: muted,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _penaltyLoading
                          ? 'Memuat data pelanggaran...'
                          : 'Belum ada data pelanggaran yang bisa dihitung.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
            )
          else
            for (final (index, stat) in visibleStats.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '#${index + 1}',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                    Icon(Icons.report_problem_rounded, size: 15, color: accent),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            stat.violationCase,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: headingColor,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '${stat.driverIds.length} courier',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 9.5,
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${stat.violations} pelanggaran',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: accent,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '${stat.points} poin',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 9.5,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          if (hasMoreCases && visibleStats.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Klik Lihat Semua untuk melihat semua violation case.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showAllPenaltyCasesSheet(List<_PenaltyCaseStat> stats) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final sheetIsDark =
            Theme.of(sheetContext).brightness == Brightness.dark;
        final sheetTheme = Theme.of(sheetContext);
        final sheetBorderColor = sheetIsDark
            ? const Color(0xFF334155)
            : const Color(0xFFE2E8F0);
        final muted = sheetIsDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight;
        final headingColor = sheetIsDark
            ? AppColors.onSurfaceDark
            : AppColors.onSurfaceLight;
        final accent = sheetIsDark
            ? AppColors.tertiaryFixedDim
            : AppColors.tertiary;

        return Container(
          height: MediaQuery.of(sheetContext).size.height * 0.75,
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: sheetIsDark ? AppColors.surfaceDark : AppColors.surfaceLight,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Semua Violation Case',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sheetTheme.textTheme.titleLarge?.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: sheetIsDark
                            ? AppColors.surfaceContainerHighDark
                            : AppColors.surfaceContainerHighLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${stats.length} Kasus',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: muted,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: stats.isEmpty
                    ? Center(
                        child: Text(
                          'Belum ada data pelanggaran yang bisa dihitung.',
                          style: sheetTheme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            color: muted,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: stats.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final stat = stats[index];
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: sheetTheme.cardTheme.color,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: sheetBorderColor),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 26,
                                  child: Text(
                                    '#${index + 1}',
                                    style: TextStyle(
                                      fontFamily: 'Plus Jakarta Sans',
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: accent,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.report_problem_rounded,
                                  size: 16,
                                  color: accent,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        stat.violationCase,
                                        style: sheetTheme.textTheme.bodyMedium
                                            ?.copyWith(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color: headingColor,
                                            ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        '${stat.driverIds.length} courier',
                                        style: sheetTheme.textTheme.bodySmall
                                            ?.copyWith(
                                              fontSize: 9.5,
                                              color: muted,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      '${stat.violations} pelanggaran',
                                      style: sheetTheme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            color: accent,
                                          ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      '${stat.points} poin',
                                      style: sheetTheme.textTheme.bodySmall
                                          ?.copyWith(
                                            fontSize: 10,
                                            color: muted,
                                          ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPenaltyDriverList({
    required bool isDark,
    required ThemeData theme,
    required List<PenaltyDriver> drivers,
    required Color muted,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final accent = isDark ? AppColors.tertiaryFixedDim : AppColors.tertiary;
    // Drivers sudah terurut dari poin tertinggi. Hanya 5 teratas yang
    // tampil di halaman utama, sisanya lewat tombol "Lihat Semua".
    final visibleDrivers = drivers.take(5).toList();
    final hasMoreDrivers = drivers.length > visibleDrivers.length;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text(
                    'Top 5 Courier Berpenalty',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: headingColor,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.surfaceContainerHighDark
                          : AppColors.surfaceContainerHighLight,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${drivers.length} Courier',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 9.5,
                        fontWeight: FontWeight.w600,
                        color: muted,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasMoreDrivers)
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: _penaltyLoading
                      ? null
                      : () => _showAllPenaltyDriversSheet(drivers),
                  child: const Text(
                    'Lihat Semua',
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          Divider(
            height: 14,
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          ),
          if (drivers.isEmpty)
            Text(
              'Tidak ada courier dengan penalty point > 0.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            )
          else
            for (final (index, driver) in visibleDrivers.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text(
                        '#${index + 1}',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                    CircleAvatar(
                      radius: 15,
                      backgroundColor: accent.withValues(alpha: 0.12),
                      child: Text(
                        _initialsFrom(driver.driverName),
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            driver.driverName.isEmpty
                                ? 'Driver ${driver.driverId}'
                                : driver.driverName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: headingColor,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  '${driver.agencyName.isNotEmpty ? driver.agencyName : '-'}'
                                  '${driver.contractGroup.isNotEmpty ? ' · ${driver.contractGroup}' : ''}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    fontSize: 9.5,
                                    color: muted,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              _idBadge(id: '${driver.driverId}', muted: muted),
                            ],
                          ),
                          if (driver.stations.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              driver.stations.toSet().join(', '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 9,
                                color: muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${driver.currentPenaltyPoints}',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          if (hasMoreDrivers) ...[
            const SizedBox(height: 6),
            Text(
              'Klik Lihat Semua untuk melihat semua courier dengan penalty.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showAllPenaltyStationsSheet(List<_PenaltyStationStat> stats) {
    final expandedStationId = ValueNotifier<int?>(null);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final sheetIsDark =
            Theme.of(sheetContext).brightness == Brightness.dark;
        final sheetTheme = Theme.of(sheetContext);
        final sheetBorderColor = sheetIsDark
            ? const Color(0xFF334155)
            : const Color(0xFFE2E8F0);
        final muted = sheetIsDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight;
        final headingColor = sheetIsDark
            ? AppColors.onSurfaceDark
            : AppColors.onSurfaceLight;
        final accent = sheetIsDark
            ? AppColors.tertiaryFixedDim
            : AppColors.tertiary;

        return Container(
          height: MediaQuery.of(sheetContext).size.height * 0.75,
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: sheetIsDark ? AppColors.surfaceDark : AppColors.surfaceLight,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Text(
                      'Semua Station',
                      style: sheetTheme.textTheme.titleLarge?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: sheetIsDark
                            ? AppColors.surfaceContainerHighDark
                            : AppColors.surfaceContainerHighLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${stats.length} Station',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          color: muted,
                        ),
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
              ),
              if (stats.any((stat) => stat.drivers == 0 && stat.points == 0))
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                  child: Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: sheetIsDark
                              ? const Color(0xFF1F4D2E)
                              : const Color(0xFFE3EFE5),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: const Color(0xFF5B8C6A)),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Hijau = station tanpa penalty point',
                        style: sheetTheme.textTheme.bodySmall?.copyWith(
                          fontSize: 9.5,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: stats.isEmpty
                    ? Center(
                        child: Text(
                          'Belum ada station Hub yang bisa dihitung.',
                          style: sheetTheme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            color: muted,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        itemCount: stats.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final stat = stats[index];
                          final isClean = stat.drivers == 0 && stat.points == 0;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: isClean
                                  ? (sheetIsDark
                                        ? const Color(0xFF1F4D2E)
                                        : const Color(0xFFE3EFE5))
                                  : sheetTheme.cardTheme.color,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: isClean
                                    ? const Color(0xFF5B8C6A)
                                    : sheetBorderColor,
                              ),
                            ),
                            child: ValueListenableBuilder<int?>(
                              valueListenable: expandedStationId,
                              builder: (context, expandedId, _) {
                                final isExpanded =
                                    expandedId == stat.station.id;
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    InkWell(
                                      onTap: () {
                                        expandedStationId.value = isExpanded
                                            ? null
                                            : stat.station.id;
                                      },
                                      child: _penaltyStationSheetRow(
                                        stat,
                                        rank: index + 1,
                                        theme: sheetTheme,
                                        muted: muted,
                                        headingColor: headingColor,
                                        accent: accent,
                                        isExpanded: isExpanded,
                                      ),
                                    ),
                                    AnimatedSize(
                                      duration: const Duration(
                                        milliseconds: 250,
                                      ),
                                      curve: Curves.easeInOut,
                                      alignment: Alignment.topCenter,
                                      child: isExpanded
                                          ? _buildPenaltyStationViolations(
                                              stat,
                                              theme: sheetTheme,
                                              muted: muted,
                                              headingColor: headingColor,
                                              accent: accent,
                                            )
                                          : const SizedBox.shrink(),
                                    ),
                                  ],
                                );
                              },
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _penaltyStationSheetRow(
    _PenaltyStationStat stat, {
    required int rank,
    required ThemeData theme,
    required Color muted,
    required Color headingColor,
    required Color accent,
    bool isExpanded = false,
  }) {
    // Layout dua baris agar nama station dan ID/code selalu tampil penuh
    // satu baris tanpa patah kata (enter) dan tanpa terpotong (crop):
    // baris atas = rank + pin + nama station (lebar penuh),
    // baris bawah = icon ID + nomor/code di kiri, metrik di kanan.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            SizedBox(
              width: 26,
              child: Text(
                '#$rank',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
            Icon(
              Icons.dashboard_rounded,
              size: 16,
              color: stat.drivers > 0 ? accent : muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                stat.station.name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.visible,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: headingColor,
                ),
              ),
            ),
            const SizedBox(width: 4),
            AnimatedRotation(
              turns: isExpanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              child: Icon(Icons.expand_more_rounded, size: 16, color: muted),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            const SizedBox(width: 34),
            _idBadge(
              id: '${stat.station.id}',
              muted: muted,
              suffix: stat.station.code != null
                  ? ' · ${stat.station.code}'
                  : null,
            ),
            const Spacer(),
            _stationMetricInline(
              value: '${stat.drivers}',
              label: 'courier',
              valueColor: stat.drivers > 0 ? accent : muted,
              muted: muted,
            ),
            const SizedBox(width: 12),
            _stationMetricInline(
              value: '${stat.points}',
              label: 'poin',
              valueColor: headingColor,
              muted: muted,
            ),
          ],
        ),
      ],
    );
  }

  /// Daftar violation case pada satu station (dropdown saat nama Hub diklik).
  ///
  /// Urutan mengikuti poin terbanyak ke terkecil (sama seperti Top Violation
  /// Case); jumlah pelanggaran menjadi penentu bila poin sama.
  Widget _buildPenaltyStationViolations(
    _PenaltyStationStat stat, {
    required ThemeData theme,
    required Color muted,
    required Color headingColor,
    required Color accent,
  }) {
    final caseStats = _penaltyCaseStatsForStation(stat.station.id)
      ..sort((a, b) {
        final byPoints = b.points.compareTo(a.points);
        if (byPoints != 0) return byPoints;
        return b.violations.compareTo(a.violations);
      });

    return Padding(
      padding: const EdgeInsets.only(left: 36, top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: accent.withValues(alpha: 0.25)),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(Icons.report_problem_rounded, size: 13, color: accent),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  'Violation Case di ${stat.station.name}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: headingColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (caseStats.isEmpty)
            Text(
              'Tidak ada violation case pada station ini.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            )
          else
            for (final (index, caseStat) in caseStats.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        '#${index + 1}',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            caseStat.violationCase,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: headingColor,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            '${caseStat.driverIds.length} courier · '
                            '${caseStat.violations} pelanggaran',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 9.5,
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${caseStat.points} poin',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  void _showAllPenaltyDriversSheet(List<PenaltyDriver> drivers) {
    final expandedDriverId = ValueNotifier<int?>(null);
    final searchQuery = ValueNotifier<String>('');
    final searchController = TextEditingController();

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        final sheetIsDark =
            Theme.of(sheetContext).brightness == Brightness.dark;
        final sheetTheme = Theme.of(sheetContext);
        final sheetBorderColor = sheetIsDark
            ? const Color(0xFF334155)
            : const Color(0xFFE2E8F0);
        final muted = sheetIsDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight;
        final headingColor = sheetIsDark
            ? AppColors.onSurfaceDark
            : AppColors.onSurfaceLight;
        final accent = sheetIsDark
            ? AppColors.tertiaryFixedDim
            : AppColors.tertiary;

        return Container(
          height: MediaQuery.of(sheetContext).size.height * 0.75,
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: sheetIsDark ? AppColors.surfaceDark : AppColors.surfaceLight,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Column(
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Semua Courier Berpenalty',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sheetTheme.textTheme.titleLarge?.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: sheetIsDark
                            ? AppColors.surfaceContainerHighDark
                            : AppColors.surfaceContainerHighLight,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: ValueListenableBuilder<String>(
                        valueListenable: searchQuery,
                        builder: (context, query, _) {
                          final filteredCount =
                              StatisticsScreen.filterPenaltyDrivers(
                                drivers,
                                query,
                              ).length;
                          return Text(
                            query.trim().isEmpty
                                ? '${drivers.length} Courier'
                                : '$filteredCount dari ${drivers.length} Courier',
                            style: TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 9.5,
                              fontWeight: FontWeight.w600,
                              color: muted,
                            ),
                          );
                        },
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(sheetContext).pop(),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: TextField(
                  controller: searchController,
                  onChanged: (value) => searchQuery.value = value,
                  style: sheetTheme.textTheme.bodyMedium?.copyWith(
                    fontSize: 13,
                    color: headingColor,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Cari nama courier, station, agency, atau ID...',
                    hintStyle: sheetTheme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      color: muted,
                    ),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: muted,
                    ),
                    suffixIcon: ValueListenableBuilder<String>(
                      valueListenable: searchQuery,
                      builder: (context, query, _) {
                        if (query.isEmpty) return const SizedBox.shrink();
                        return IconButton(
                          tooltip: 'Hapus pencarian',
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            searchController.clear();
                            searchQuery.value = '';
                          },
                        );
                      },
                    ),
                    filled: true,
                    fillColor: sheetIsDark
                        ? AppColors.surfaceContainerHighDark
                        : AppColors.surfaceContainerHighLight,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: sheetBorderColor),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: accent),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: ValueListenableBuilder<String>(
                  valueListenable: searchQuery,
                  builder: (context, query, _) {
                    final filteredDrivers =
                        StatisticsScreen.filterPenaltyDrivers(drivers, query);

                    if (drivers.isEmpty) {
                      return Center(
                        child: Text(
                          'Tidak ada courier dengan penalty point > 0.',
                          style: sheetTheme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            color: muted,
                          ),
                        ),
                      );
                    }

                    if (filteredDrivers.isEmpty) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Text(
                            'Tidak ada courier yang cocok dengan '
                            '"${query.trim()}".',
                            textAlign: TextAlign.center,
                            style: sheetTheme.textTheme.bodyMedium?.copyWith(
                              fontSize: 13,
                              color: muted,
                            ),
                          ),
                        ),
                      );
                    }

                    return ListView.separated(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      itemCount: filteredDrivers.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final driver = filteredDrivers[index];
                        final rank = drivers.indexOf(driver) + 1;
                        return Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: sheetTheme.cardTheme.color,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: sheetBorderColor),
                          ),
                          child: ValueListenableBuilder<int?>(
                            valueListenable: expandedDriverId,
                            builder: (context, expandedId, _) {
                              final isExpanded = expandedId == driver.driverId;
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  InkWell(
                                    onTap: () {
                                      expandedDriverId.value = isExpanded
                                          ? null
                                          : driver.driverId;
                                    },
                                    child: _penaltyDriverSheetRow(
                                      driver,
                                      rank: rank,
                                      theme: sheetTheme,
                                      muted: muted,
                                      headingColor: headingColor,
                                      accent: accent,
                                      isExpanded: isExpanded,
                                    ),
                                  ),
                                  AnimatedSize(
                                    duration: const Duration(milliseconds: 250),
                                    curve: Curves.easeInOut,
                                    alignment: Alignment.topCenter,
                                    child: isExpanded
                                        ? _buildPenaltyDriverViolations(
                                            driver,
                                            theme: sheetTheme,
                                            muted: muted,
                                            headingColor: headingColor,
                                            accent: accent,
                                          )
                                        : const SizedBox.shrink(),
                                  ),
                                ],
                              );
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _penaltyDriverSheetRow(
    PenaltyDriver driver, {
    required int rank,
    required ThemeData theme,
    required Color muted,
    required Color headingColor,
    required Color accent,
    bool isExpanded = false,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 26,
          child: Text(
            '#$rank',
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ),
        CircleAvatar(
          radius: 15,
          backgroundColor: accent.withValues(alpha: 0.12),
          child: Text(
            _initialsFrom(driver.driverName),
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                driver.driverName.isEmpty
                    ? 'Driver ${driver.driverId}'
                    : driver.driverName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: headingColor,
                ),
              ),
              const SizedBox(height: 1),
              Row(
                children: [
                  Flexible(
                    child: Text(
                      '${driver.agencyName.isNotEmpty ? driver.agencyName : '-'}'
                      '${driver.contractGroup.isNotEmpty ? ' · ${driver.contractGroup}' : ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 9.5,
                        color: muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _idBadge(id: '${driver.driverId}', muted: muted),
                ],
              ),
              if (driver.stations.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  driver.stations.toSet().join(', '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 9,
                    color: muted,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            '${driver.currentPenaltyPoints}',
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
        ),
        const SizedBox(width: 4),
        AnimatedRotation(
          turns: isExpanded ? 0.5 : 0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          child: Icon(Icons.expand_more_rounded, size: 16, color: muted),
        ),
      ],
    );
  }

  /// Daftar pelanggaran pembentuk poin satu courier (dropdown).
  Widget _buildPenaltyDriverViolations(
    PenaltyDriver driver, {
    required ThemeData theme,
    required Color muted,
    required Color headingColor,
    required Color accent,
  }) {
    final detail = _penaltyDetails[driver.driverId];

    return Padding(
      padding: const EdgeInsets.only(left: 36, top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Divider(height: 1, color: accent.withValues(alpha: 0.25)),
          const SizedBox(height: 8),
          if (detail == null)
            Text(
              'Detail pelanggaran belum tersedia.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            )
          else if (detail.contributingItems.isEmpty)
            Text(
              'Tidak ada pelanggaran pembentuk poin.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10.5,
                color: muted,
              ),
            )
          else ...[
            Row(
              children: [
                Icon(Icons.report_problem_rounded, size: 13, color: accent),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    'Pelanggaran pembentuk poin '
                    '(${detail.contributingItems.length})',
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: headingColor,
                    ),
                  ),
                ),
              ],
            ),
            if (detail.penaltyTierMessage.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                detail.penaltyTierMessage,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 9.5,
                  color: muted,
                ),
              ),
            ],
            const SizedBox(height: 6),
            for (final item in detail.contributingItems)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '+${item.penaltyPoints}',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.violationCase.isEmpty
                                ? '-'
                                : item.violationCase,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: headingColor,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            item.violationDate.isEmpty
                                ? '+${item.penaltyPoints} poin'
                                : '${item.violationDate} · '
                                      '+${item.penaltyPoints} poin',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 9.5,
                              color: muted,
                            ),
                          ),
                          if (item.violationDescription.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              item.violationDescription,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontSize: 9.5,
                                color: muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message, bool isDark, ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444).withValues(alpha: isDark ? 0.16 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFFEF4444).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: Color(0xFFEF4444),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: isDark
                    ? const Color(0xFFFCA5A5)
                    : const Color(0xFFB91C1C),
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Statistik penalty untuk satu station Hub.
class _PenaltyStationStat {
  _PenaltyStationStat(this.station);

  final SpxStation station;
  int drivers = 0;
  int points = 0;
}

/// Statistik untuk satu `violation_case`.
class _PenaltyCaseStat {
  _PenaltyCaseStat(this.violationCase);

  final String violationCase;
  int violations = 0;
  int points = 0;
  final Set<int> driverIds = {};
}

class _UpdatingDots extends StatefulWidget {
  const _UpdatingDots({
    this.label = '',
    required this.color,
    this.fontSize = 11,
  });

  final String label;
  final Color color;
  final double fontSize;

  @override
  State<_UpdatingDots> createState() => _UpdatingDotsState();
}

class _UpdatingDotsState extends State<_UpdatingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final dotCount = ((_controller.value * 3).floor() % 3) + 1;
        final dots = '.' * dotCount;
        return Text(
          '${widget.label}$dots',
          style: TextStyle(
            fontFamily: 'Plus Jakarta Sans',
            fontSize: widget.fontSize,
            fontWeight: FontWeight.w700,
            color: widget.color,
          ),
        );
      },
    );
  }
}
