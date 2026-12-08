import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../providers/finance_provider.dart';
import '../services/cookie_extractor.dart';
import '../services/session_store.dart';
import '../services/spx_api_service.dart';
import '../theme/app_colors.dart';
import '../utils/date_formatter.dart';
import '../widgets/toast_banner.dart';
import 'login_screen.dart';

class StatisticsScreen extends StatefulWidget {
  final FinanceProvider provider;

  const StatisticsScreen({super.key, required this.provider});

  @override
  State<StatisticsScreen> createState() => _StatisticsScreenState();
}

class _StatisticsScreenState extends State<StatisticsScreen> {
  final SpxApiService _spxApiService = SpxApiService();
  final SessionStore _sessionStore = SessionStore();

  Session? _accountSession;
  List<Session> _savedAccounts = const [];
  PackageInfo? _packageInfo;
  SpxActiveModule? _activeModule;
  bool _loadingModule = false;
  bool _moduleLoadFailed = false;
  bool _loadingAccount = true;

  DateTime _selectedDate = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );
  BulkyMeasurementResult? _result;
  DateTime? _lastUpdatedAt;
  bool _loading = false;
  bool _hasLoaded = false;
  bool _showAllReceivers = false;
  String? _expandedOrderId;
  String? _error;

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
    if (!mounted) return;
    setState(() {
      _accountSession = session;
      _savedAccounts = accounts;
      _loadingAccount = false;
      _activeModule = null;
      _moduleLoadFailed = false;
    });
    widget.provider.setSpxAccountName(
      session != null && session.looksLoggedIn
          ? session.prettyDisplayName
          : null,
    );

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
      final module = await _fetchActiveModule(session);
      if (!mounted) return;
      setState(() {
        _activeModule = module;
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

  /// Mengambil modul aktif dengan prioritas cookie browser/WebView terbaru.
  ///
  /// Cookie browser dibaca dari semua cookie domain Shopee/SPX. Jika WebView
  /// belum mempunyai session, cookie sesi tersimpan disinkronkan ke WebView
  /// lalu dibaca ulang. Cookie tersimpan tetap menjadi fallback terakhir.
  Future<SpxActiveModule?> _fetchActiveModule(Session? session) async {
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
        return await _spxApiService.fetchCurrentModule(cookie);
      } catch (error) {
        lastError = error;
      }
    }

    throw lastError ?? const FormatException('Cookie SPX tidak tersedia');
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

  Widget _buildUserAvatar({required double radius}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final loggedIn = _accountSession != null && _accountSession!.looksLoggedIn;

    if (loggedIn) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: AppColors.primaryFixed,
        backgroundImage: const AssetImage('assets/images/me.png'),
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
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Profil Pengguna',
      barrierColor: Colors.black.withValues(alpha: 0.35),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        var showAccounts = false;
        var popupModule = _activeModule;
        var popupLoading = _loadingModule;
        var popupModuleFailed = _moduleLoadFailed;

        return StatefulBuilder(
          builder: (context, setModalState) {
            final isDark =
                Theme.of(dialogContext).brightness == Brightness.dark;
            final muted = isDark
                ? AppColors.onSurfaceVariantDark
                : AppColors.onSurfaceVariantLight;
            final heading = isDark
                ? AppColors.onSurfaceDark
                : AppColors.onSurfaceLight;
            final borderColor = isDark
                ? const Color(0xFF334155)
                : const Color(0xFFE2E8F0);
            final activeSession =
                _accountSession != null && _accountSession!.looksLoggedIn
                ? _accountSession!
                : null;
            final displayName =
                activeSession?.prettyDisplayName ?? 'Belum Masuk';
            final email = activeSession?.accountEmail;
            final showEmail =
                email != null && email != activeSession?.displayName;
            final subtitle = activeSession == null
                ? 'Login to your SPX account'
                : showEmail
                ? email
                : 'Connected to Server SPX';
            final subtitleColor = activeSession != null && !showEmail
                ? const Color(0xFF10B981)
                : muted;
            void closePopup() => Navigator.of(dialogContext).pop();

            return Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.only(
                  top: MediaQuery.of(dialogContext).padding.top + 68,
                  right: 12,
                  left: 36,
                ),
                child: Material(
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  elevation: 10,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 300,
                      maxHeight:
                          MediaQuery.of(dialogContext).size.height * 0.72,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              _buildUserAvatar(radius: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'Plus Jakarta Sans',
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: heading,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        Icon(
                                          activeSession != null
                                              ? Icons.check_circle_rounded
                                              : Icons.lock_outline_rounded,
                                          size: 13,
                                          color: activeSession != null
                                              ? const Color(0xFF10B981)
                                              : muted,
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            subtitle,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontFamily: 'Plus Jakarta Sans',
                                              fontSize: 11,
                                              fontWeight:
                                                  activeSession != null &&
                                                      !showEmail
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                              color: subtitleColor,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Icon(
                                          Icons.hub_outlined,
                                          size: 13,
                                          color: popupLoading
                                              ? muted
                                              : popupModule != null
                                              ? const Color(0xFF10B981)
                                              : muted,
                                        ),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: popupLoading
                                              ? _UpdatingDots(
                                                  label: 'Check module active',
                                                  dotsBefore: true,
                                                  color: muted,
                                                  fontSize: 11,
                                                )
                                              : Text(
                                                  activeSession == null
                                                      ? 'Tidak ada modul aktif'
                                                      : popupModuleFailed &&
                                                            popupModule == null
                                                      ? 'Modul aktif belum dapat dimuat'
                                                      : popupModule?.name ?? 'Tidak ada modul aktif',
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontFamily:
                                                        'Plus Jakarta Sans',
                                                    fontSize: 11,
                                                    fontWeight:
                                                        popupModule != null
                                                        ? FontWeight.w600
                                                        : FontWeight.w400,
                                                    color: popupModule != null
                                                        ? heading
                                                        : muted,
                                                  ),
                                                ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: 'Perbarui modul aktif',
                                visualDensity: VisualDensity.compact,
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(32, 32),
                                  padding: EdgeInsets.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: popupLoading
                                    ? SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: muted,
                                        ),
                                      )
                                    : Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
                                        color: muted,
                                      ),
                                onPressed: activeSession == null || popupLoading
                                    ? null
                                    : () async {
                                        setModalState(
                                          () => popupLoading = true,
                                        );
                                        final stopwatch = Stopwatch()..start();
                                        try {
                                          final session = await _sessionStore
                                              .load();
                                          final module =
                                              await _fetchActiveModule(session);
                                          if (!mounted) return;
                                          setState(() {
                                            _activeModule = module;
                                            _moduleLoadFailed = false;
                                            _accountSession = session;
                                          });
                                          if (dialogContext.mounted) {
                                            setModalState(() {
                                              popupModule = module;
                                              popupModuleFailed = false;
                                            });
                                          }
                                        } catch (_) {
                                          if (!mounted) return;
                                          setState(
                                            () => _moduleLoadFailed = true,
                                          );
                                          if (dialogContext.mounted) {
                                            setModalState(() {
                                              popupModuleFailed = true;
                                            });
                                          }
                                        } finally {
                                          final elapsed = stopwatch.elapsed;
                                          const minimumDuration = Duration(
                                            milliseconds: 900,
                                          );
                                          if (elapsed < minimumDuration) {
                                            await Future<void>.delayed(
                                              minimumDuration - elapsed,
                                            );
                                          }
                                          if (dialogContext.mounted) {
                                            setModalState(
                                              () => popupLoading = false,
                                            );
                                          }
                                        }
                                      },
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 1, color: borderColor),
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _accountMenuItem(
                                  context: dialogContext,
                                  icon: Icons.account_circle_outlined,
                                  label: 'Kelola Akun SPX',
                                  trailing: Icon(
                                    showAccounts
                                        ? Icons.expand_less_rounded
                                        : Icons.expand_more_rounded,
                                    size: 16,
                                    color: muted,
                                  ),
                                  onTap: () => setModalState(
                                    () => showAccounts = !showAccounts,
                                  ),
                                ),
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 250),
                                  curve: Curves.easeInOut,
                                  alignment: Alignment.topCenter,
                                  child: showAccounts
                                      ? _buildPopupSavedAccounts(
                                          isDark: isDark,
                                          theme: Theme.of(dialogContext),
                                          closePopup: closePopup,
                                        )
                                      : const SizedBox.shrink(),
                                ),
                                _accountMenuItem(
                                  context: dialogContext,
                                  icon: _savedAccounts.isEmpty
                                      ? Icons.login_rounded
                                      : Icons.person_add_alt_1_rounded,
                                  label: _savedAccounts.isEmpty
                                      ? 'Masuk Akun SPX'
                                      : 'Tambah Akun',
                                  onTap: () {
                                    closePopup();
                                    _loginSpx();
                                  },
                                ),
                                if (activeSession != null)
                                  _accountMenuItem(
                                    context: dialogContext,
                                    icon: Icons.key_rounded,
                                    label: 'Perbarui Password / Login',
                                    onTap: () {
                                      closePopup();
                                      _reauthAccount(activeSession);
                                    },
                                  ),
                                _accountMenuItem(
                                  context: dialogContext,
                                  icon: isDark
                                      ? Icons.light_mode_outlined
                                      : Icons.dark_mode_outlined,
                                  label: isDark ? 'Mode Terang' : 'Mode Gelap',
                                  onTap: () {
                                    closePopup();
                                    widget.provider.toggleTheme();
                                  },
                                ),
                                Divider(height: 1, color: borderColor),
                                if (activeSession != null)
                                  _accountMenuItem(
                                    context: dialogContext,
                                    icon: Icons.logout_rounded,
                                    label: 'Keluar Akun',
                                    color: const Color(0xFFEF4444),
                                    onTap: () {
                                      closePopup();
                                      _logoutSpx();
                                    },
                                  ),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    10,
                                    16,
                                    12,
                                  ),
                                  child: Column(
                                    children: [
                                      if (_packageInfo != null) ...[
                                        Text(
                                          'Version ${_packageInfo!.version}',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontFamily: 'Plus Jakarta Sans',
                                            fontSize: 10,
                                            color: muted,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                      ],
                                      Text(
                                        '© 2026 Invoker. All rights reserved.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontFamily: 'Plus Jakarta Sans',
                                          fontSize: 10,
                                          color: muted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    );
  }

  Widget _accountMenuItem({
    required BuildContext context,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? color,
    Widget? trailing,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final actualColor =
        color ?? (isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 18, color: actualColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: actualColor,
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  Widget _buildPopupSavedAccounts({
    required bool isDark,
    required ThemeData theme,
    required VoidCallback closePopup,
  }) {
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final heading = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;

    if (_savedAccounts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Text(
          'Belum ada akun tersimpan.',
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 11,
            color: muted,
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
          child: Text(
            'AKUN TERSIMPAN',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10,
              letterSpacing: 0.5,
              fontWeight: FontWeight.w700,
              color: muted,
            ),
          ),
        ),
        for (final account in _savedAccounts)
          InkWell(
            onTap: () {
              closePopup();
              _quickLoginAccount(account);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.surfaceContainerHighDark
                          : AppColors.surfaceContainerHighLight,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.person_rounded,
                      size: 16,
                      color: isDark
                          ? AppColors.primaryFixedDim
                          : AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          account.prettyDisplayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'Plus Jakarta Sans',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: heading,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _accountSession != null &&
                                  account.isSameAccount(_accountSession!)
                              ? 'Sedang aktif'
                              : 'Ketuk untuk masuk',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10,
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Perbarui password / login ulang',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.key_rounded, size: 18),
                    onPressed: () {
                      closePopup();
                      _reauthAccount(account);
                    },
                  ),
                  IconButton(
                    tooltip: 'Hapus akun tersimpan',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: Color(0xFFEF4444),
                    ),
                    onPressed: () {
                      closePopup();
                      _confirmRemoveSavedAccount(account);
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _loadBulky() async {
    if (_loading) return;

    setState(() {
      _loading = true;
      _error = null;
      _result = null;
      _lastUpdatedAt = null;
      _hasLoaded = false;
      _showAllReceivers = false;
      _expandedOrderId = null;
    });

    try {
      final cookie = await _resolveCookie();
      if (cookie.trim().isEmpty) {
        throw const FormatException(
          'Sesi SPX belum tersedia. Login SPX terlebih dahulu.',
        );
      }

      final result = await _spxApiService.fetchBulkyMeasurement(
        cookie: cookie,
        refDate: _selectedDate,
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _lastUpdatedAt = DateTime.now();
        _hasLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    if (text.contains('401')) {
      return 'Sesi SPX tidak valid atau kedaluwarsa. Login ulang SPX terlebih dahulu.';
    }
    if (error is FormatException) return error.message;
    return 'Gagal memuat Bulky Measurement Status. Coba lagi.';
  }

  Future<void> _pickDate() async {
    if (_loading) return;

    var tempDate = _selectedDate;
    final picked = await showDialog<DateTime>(
      context: context,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        final muted = isDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight;
        final heading = isDark
            ? AppColors.onSurfaceDark
            : AppColors.onSurfaceLight;

        return StatefulBuilder(
          builder: (context, setModalState) {
            final firstDay = DateTime(tempDate.year, tempDate.month, 1);
            final daysInMonth = DateTime(
              tempDate.year,
              tempDate.month + 1,
              0,
            ).day;
            final leadingBlanks = firstDay.weekday - 1;
            final cellCount = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;
            final today = DateTime(
              DateTime.now().year,
              DateTime.now().month,
              DateTime.now().day,
            );

            return Dialog(
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 36,
                vertical: 24,
              ),
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            tooltip: 'Bulan sebelumnya',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.chevron_left_rounded,
                              size: 20,
                            ),
                            onPressed: firstDay.isAfter(DateTime(2019, 1, 1))
                                ? () => setModalState(
                                    () => tempDate = DateTime(
                                      tempDate.year,
                                      tempDate.month - 1,
                                      1,
                                    ),
                                  )
                                : null,
                          ),
                          Expanded(
                            child: Text(
                              '${_months[tempDate.month - 1]} ${tempDate.year}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: heading,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Bulan berikutnya',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.chevron_right_rounded,
                              size: 20,
                            ),
                            onPressed: firstDay.isBefore(DateTime(2100, 12, 1))
                                ? () => setModalState(
                                    () => tempDate = DateTime(
                                      tempDate.year,
                                      tempDate.month + 1,
                                      1,
                                    ),
                                  )
                                : null,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          for (final label in const [
                            'Sen',
                            'Sel',
                            'Rab',
                            'Kam',
                            'Jum',
                            'Sab',
                            'Min',
                          ])
                            Expanded(
                              child: Text(
                                label,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: muted,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 7,
                              mainAxisSpacing: 2,
                              crossAxisSpacing: 2,
                            ),
                        itemCount: cellCount,
                        itemBuilder: (context, index) {
                          final dayNumber = index - leadingBlanks + 1;
                          if (dayNumber < 1 || dayNumber > daysInMonth) {
                            return const SizedBox.shrink();
                          }

                          final date = DateTime(
                            tempDate.year,
                            tempDate.month,
                            dayNumber,
                          );
                          final isSelected =
                              date.year == tempDate.year &&
                              date.month == tempDate.month &&
                              date.day == tempDate.day;
                          final isToday = date == today;

                          return InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: () => setModalState(() => tempDate = date),
                            child: Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: isSelected
                                    ? AppColors.primary
                                    : Colors.transparent,
                                border: isToday && !isSelected
                                    ? Border.all(color: AppColors.primary)
                                    : null,
                              ),
                              child: Text(
                                '$dayNumber',
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 11,
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: isSelected ? Colors.white : heading,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size.fromHeight(34),
                                foregroundColor: muted,
                                side: BorderSide(
                                  color: isDark
                                      ? const Color(0xFF475569)
                                      : const Color(0xFFE2E8F0),
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: const Text('Batal'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton(
                              onPressed: () =>
                                  Navigator.of(dialogContext).pop(tempDate),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(34),
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                textStyle: const TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              child: const Text('Pilih'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = DateTime(picked.year, picked.month, picked.day);
    });
  }

  String _formatDisplayDate(DateTime date) {
    return '${date.day} ${_months[date.month - 1]} ${date.year}';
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
    final result = _result;
    final totalParcel = result?.totalParcelBulky ?? 0;
    final totalUpload = result?.totalUploadToFMS ?? 0;
    final totalUnPackaging = result?.totalUnPackagingBulky ?? 0;
    final successRateText = result?.successRate ?? '0%';
    final successRateValue = result?.successRateValue ?? 0.0;
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final lastUpdateText = _lastUpdatedAt != null
        ? 'Last update: ${_formatDateTime(_lastUpdatedAt!)}'
        : null;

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
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _buildSearchControls(context, isDark, theme),
          if (_loading) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.schedule_rounded, size: 13, color: muted),
                const SizedBox(width: 4),
                _UpdatingDots(label: 'Update data', color: muted, fontSize: 10),
              ],
            ),
          ] else if (lastUpdateText != null) ...[
            const SizedBox(height: 6),
            Text(
              lastUpdateText,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                color: muted,
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            _buildErrorBanner(_error!, isDark, theme),
          ],
          const SizedBox(height: 12),
          _buildSummaryCard(
            context: context,
            isDark: isDark,
            theme: theme,
            totalParcel: totalParcel,
            totalUpload: totalUpload,
            totalUnPackaging: totalUnPackaging,
            successRateText: successRateText,
            successRateValue: successRateValue,
          ),
          const SizedBox(height: 12),
          _buildReceiverSection(isDark: isDark, theme: theme),
          const SizedBox(height: 12),
          _buildOrderTableSection(isDark: isDark, theme: theme),
        ],
      ),
    );
  }

  Widget _buildSearchControls(
    BuildContext context,
    bool isDark,
    ThemeData theme,
  ) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

    return Row(
      children: [
        Expanded(
          child: InkWell(
            onTap: _loading ? null : _pickDate,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 34,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: theme.cardTheme.color,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.calendar_month_outlined,
                    size: 16,
                    color: isDark
                        ? AppColors.onSurfaceVariantDark
                        : AppColors.onSurfaceVariantLight,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _formatDisplayDate(_selectedDate),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.arrow_drop_down_rounded,
                    size: 18,
                    color: isDark
                        ? AppColors.onSurfaceVariantDark
                        : AppColors.onSurfaceVariantLight,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _loading ? null : _loadBulky,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            minimumSize: const Size(76, 34),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            textStyle: const TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
          child: _loading
              ? const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Search'),
        ),
      ],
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

  Widget _buildSummaryCard({
    required BuildContext context,
    required bool isDark,
    required ThemeData theme,
    required int totalParcel,
    required int totalUpload,
    required int totalUnPackaging,
    required String successRateText,
    required double successRateValue,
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
    final donutColor = totalParcel == 0
        ? headingColor
        : successRateValue >= 1
        ? const Color(0xFF10B981)
        : const Color(0xFFEF4444);
    final trackColor = isDark
        ? AppColors.surfaceContainerHighDark
        : const Color(0xFFE5E7EB);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Bulky Measurement Status',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: headingColor,
            ),
          ),
          Divider(
            height: 14,
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 68,
                height: 68,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(68, 68),
                      painter: _BulkyDonutPainter(
                        rate: successRateValue,
                        total: totalParcel,
                        color: donutColor,
                        trackColor: trackColor,
                      ),
                    ),
                    Text(
                      successRateText,
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: donutColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Bulky Measurement Metrics',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: headingColor,
                      ),
                    ),
                    const SizedBox(height: 4),
                    _metricRow(
                      Icons.inventory_2_outlined,
                      'Total Parcel Bulky',
                      totalParcel,
                      theme,
                      muted,
                    ),
                    _metricRow(
                      Icons.cloud_upload_outlined,
                      'Total Upload to FMS',
                      totalUpload,
                      theme,
                      muted,
                    ),
                    _metricRow(
                      Icons.block_outlined,
                      'Total Un Packaging Bulky',
                      totalUnPackaging,
                      theme,
                      muted,
                    ),
                  ],
                ),
              ),
            ],
          ),
          Divider(
            height: 16,
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
          ),
          Text(
            'Summarizes achievement status for bulky parcel weight and dimension input.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 10,
              color: muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _metricRow(
    IconData icon,
    String label,
    int value,
    ThemeData theme,
    Color muted,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: 18, child: Icon(icon, size: 13, color: muted)),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                color: muted,
              ),
            ),
          ),
          SizedBox(
            width: 14,
            child: Text(
              ':',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                color: muted,
              ),
            ),
          ),
          SizedBox(
            width: 48,
            child: _loading
                ? Align(
                    alignment: Alignment.centerRight,
                    child: _UpdatingDots(color: muted, fontSize: 11),
                  )
                : Text(
                    '$value',
                    textAlign: TextAlign.right,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildReceiverSection({
    required bool isDark,
    required ThemeData theme,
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
    final rows = _result?.rows ?? const <BulkyMeasurementRow>[];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _loading || rows.isEmpty
          ? null
          : () => setState(() => _showAllReceivers = !_showAllReceivers),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: theme.cardTheme.color,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Top 5 Receiver',
              style: theme.textTheme.titleSmall?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: headingColor,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              'Overview of tracked parcels across top 5 receiver stations',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                color: muted,
              ),
            ),
            const SizedBox(height: 8),
            if (_loading && _result == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: _UpdatingDots(
                    label: 'Memuat data',
                    color: muted,
                    fontSize: 12,
                  ),
                ),
              )
            else
              AnimatedSize(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeInOut,
                alignment: Alignment.topCenter,
                child: _buildReceiverBars(
                  rows,
                  isDark,
                  theme,
                  showAll: _showAllReceivers,
                ),
              ),
            Divider(
              height: 16,
              color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
            ),
            Text(
              _showAllReceivers
                  ? 'Tap this box again to close all receiver data.'
                  : 'Tap this box to view all receiver data.',
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                color: muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReceiverBars(
    List<BulkyMeasurementRow> rows,
    bool isDark,
    ThemeData theme, {
    bool showAll = false,
  }) {
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;

    if (rows.isEmpty) {
      return Column(
        children: [
          for (var i = 0; i < 5; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(
                      '—',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 10.5,
                        color: muted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Container(
                      height: 7,
                      decoration: BoxDecoration(
                        color: isDark
                            ? AppColors.surfaceContainerHighDark
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(3.5),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 100,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          width: 34,
                          child: Text(
                            '0',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10.5,
                              color: muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 12,
                          child: Text(
                            '·',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10.5,
                              color: muted,
                            ),
                          ),
                        ),
                        SizedBox(
                          width: 40,
                          child: Text(
                            '0.0%',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              color: muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Text(
            _hasLoaded
                ? 'Tidak ada data receiver.'
                : 'Belum ada data. Tekan Search untuk memuat data.',
            style: theme.textTheme.bodySmall?.copyWith(
              fontSize: 10,
              color: muted,
            ),
          ),
        ],
      );
    }

    final counts = <String, int>{};
    final firstIndex = <String, int>{};
    for (var i = 0; i < rows.length; i++) {
      final receiver = rows[i].receiver.trim().isEmpty
          ? 'Unknown'
          : rows[i].receiver.trim();
      counts[receiver] = (counts[receiver] ?? 0) + 1;
      firstIndex.putIfAbsent(receiver, () => i);
    }

    final entries = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        return byCount != 0
            ? byCount
            : firstIndex[a.key]!.compareTo(firstIndex[b.key]!);
      });
    final topReceivers = showAll ? entries : entries.take(5).toList();
    final maxCount = topReceivers.first.value;
    final redCount = rows.where((row) => row.needsMeasurement).length;
    const colors = <Color>[
      Color(0xFF93C5FD),
      Color(0xFF60A5FA),
      Color(0xFF3B82F6),
      Color(0xFF2563EB),
      Color(0xFF1D4ED8),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < topReceivers.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 92,
                  child: Text(
                    topReceivers[i].key,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: headingColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    height: 7,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.surfaceContainerHighDark
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(3.5),
                    ),
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: (topReceivers[i].value / maxCount).clamp(
                        0.0,
                        1.0,
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          color: colors[i % colors.length],
                          borderRadius: BorderRadius.circular(3.5),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 100,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: 34,
                        child: Text(
                          '${topReceivers[i].value}',
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: headingColor,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 12,
                        child: Text(
                          '·',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                            color: muted,
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${(topReceivers[i].value / rows.length * 100).toStringAsFixed(1)}%',
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10,
                            color: muted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (redCount > 0) ...[
          const SizedBox(height: 2),
          Row(
            children: [
              const Icon(
                Icons.info_outline_rounded,
                size: 12,
                color: Color(0xFFEF4444),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Terdapat $redCount Order ID, belum submit ukuran di FMS.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontSize: 10,
                    color: const Color(0xFFEF4444),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildOrderTableSection({
    required bool isDark,
    required ThemeData theme,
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
    final rows = _result?.rows ?? const <BulkyMeasurementRow>[];
    final visibleRows = rows.take(5).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Text(
                  'Data Detail Order ID',
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 14,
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
                    '${rows.length} Bulky',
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
            TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: _loading || rows.isEmpty
                  ? null
                  : () => _showAllOrderSheet(isDark, theme),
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
        const SizedBox(height: 4),
        Container(
          decoration: BoxDecoration(
            color: theme.cardTheme.color,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: borderColor),
          ),
          child: _loading && _result == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: _UpdatingDots(
                      label: 'Memuat data',
                      color: muted,
                      fontSize: 12,
                    ),
                  ),
                )
              : rows.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 36,
                          color: theme.colorScheme.outline,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _hasLoaded ? 'No data available.' : 'Belum ada data. Tekan Search untuk memuat data.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                            color: muted,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < visibleRows.length; i++) ...[
                      _buildOrderTableRow(
                        visibleRows[i],
                        isDark,
                        theme,
                        isExpanded:
                            _expandedOrderId == _orderKey(visibleRows[i]),
                      ),
                      if (i < visibleRows.length - 1)
                        Divider(
                          height: 1,
                          indent: 14,
                          endIndent: 14,
                          color: isDark
                              ? const Color(0xFF334155)
                              : const Color(0xFFF1F5F9),
                        ),
                    ],
                    if (rows.length > 5) ...[
                      Divider(
                        height: 1,
                        indent: 14,
                        endIndent: 14,
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFF1F5F9),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        child: Text(
                          'Klik Lihat Semua untuk melihat semua data Order ID.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 10.5,
                            color: muted,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  String _orderKey(BulkyMeasurementRow row) {
    return '${row.orderId}|${row.toNumber}|${row.receiver}';
  }

  void _showAllOrderSheet(bool isDark, ThemeData theme) {
    final rows = _result?.rows ?? const <BulkyMeasurementRow>[];
    final unuploadedIds = <String>[];
    final seenIds = <String>{};
    for (final row in rows) {
      if (!row.needsMeasurement) continue;
      final orderId = row.orderId.trim();
      if (orderId.isNotEmpty && seenIds.add(orderId)) {
        unuploadedIds.add(orderId);
      }
    }
    String? expandedKey;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final sheetIsDark =
                Theme.of(sheetContext).brightness == Brightness.dark;
            final sheetBorderColor = sheetIsDark
                ? const Color(0xFF334155)
                : const Color(0xFFE2E8F0);
            final muted = sheetIsDark
                ? AppColors.onSurfaceVariantDark
                : AppColors.onSurfaceVariantLight;

            return Container(
              height: MediaQuery.of(sheetContext).size.height * 0.75,
              padding: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: sheetIsDark
                    ? AppColors.surfaceDark
                    : AppColors.surfaceLight,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(14),
                ),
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Text(
                          'Semua Order ID',
                          style: Theme.of(sheetContext).textTheme.titleLarge
                              ?.copyWith(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                        if (unuploadedIds.isNotEmpty)
                          IconButton(
                            tooltip: 'Salin Order ID belum diupload',
                            visualDensity: VisualDensity.compact,
                            style: IconButton.styleFrom(
                              minimumSize: const Size(32, 32),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            icon: const Icon(
                              Icons.content_copy_rounded,
                              size: 18,
                            ),
                            onPressed: () async {
                              await Clipboard.setData(
                                ClipboardData(text: unuploadedIds.join('\n')),
                              );
                              if (!sheetContext.mounted) return;
                              ToastBanner.show(
                                sheetContext,
                                message: 'Order ID yang belum diupload berhasil disalin.',
                                icon: Icons.content_copy_rounded,
                              );
                            },
                          ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.of(sheetContext).pop(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: rows.isEmpty
                        ? Center(
                            child: Text(
                              'No data available.',
                              style: theme.textTheme.bodyMedium?.copyWith(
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
                            itemCount: rows.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 8),
                            itemBuilder: (context, index) {
                              final row = rows[index];
                              final key = _orderKey(row);
                              return Container(
                                decoration: BoxDecoration(
                                  color: Theme.of(sheetContext).cardTheme.color,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: sheetBorderColor),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: _buildOrderTableRow(
                                  row,
                                  sheetIsDark,
                                  theme,
                                  isExpanded: expandedKey == key,
                                  onTap: () => setModalState(
                                    () => expandedKey = expandedKey == key
                                        ? null
                                        : key,
                                  ),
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
      },
    );
  }

  Widget _buildOrderTableRow(
    BulkyMeasurementRow row,
    bool isDark,
    ThemeData theme, {
    bool isExpanded = false,
    VoidCallback? onTap,
  }) {
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final outlineColor = isDark
        ? AppColors.outlineDark
        : AppColors.outlineVariantLight;
    final iconColor = row.needsMeasurement
        ? const Color(0xFFEF4444)
        : (isDark ? AppColors.primaryFixedDim : AppColors.primary);
    final statusColor = row.needsMeasurement
        ? const Color(0xFFEF4444)
        : const Color(0xFF10B981);
    final key = _orderKey(row);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap:
              onTap ??
              () => setState(
                () => _expandedOrderId = _expandedOrderId == key ? null : key,
              ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: isDark ? 0.22 : 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.inventory_2_outlined,
                    size: 15,
                    color: iconColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        row.orderId.isEmpty ? '-' : row.orderId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: row.needsMeasurement
                              ? const Color(0xFFEF4444)
                              : headingColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            Icons.place_outlined,
                            size: 11.5,
                            color: outlineColor,
                          ),
                          const SizedBox(width: 3),
                          Expanded(
                            child: Text(
                              row.receiver.isEmpty ? '-' : row.receiver,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 11,
                                color: muted,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            row.needsMeasurement
                                ? Icons.cancel_rounded
                                : Icons.check_circle_rounded,
                            size: 14,
                            color: statusColor,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            row.needsMeasurement
                                ? 'Belum diupload'
                                : 'Sudah diupload',
                            style: TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: statusColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: isExpanded
              ? _buildExpandedOrderDetail(row, isDark, theme)
              : const SizedBox.shrink(),
        ),
      ],
    );
  }

  Widget _buildExpandedOrderDetail(
    BulkyMeasurementRow row,
    bool isDark,
    ThemeData theme,
  ) {
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final headingColor = isDark
        ? AppColors.onSurfaceDark
        : AppColors.onSurfaceLight;
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

    return Padding(
      padding: const EdgeInsets.only(left: 52, right: 12, top: 2, bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _popupField('TO Number', row.toNumber, theme, muted, headingColor),
          _popupField('Operator', row.operator, theme, muted, headingColor),
          _popupField(
            'Create Time',
            row.createTime,
            theme,
            muted,
            headingColor,
          ),
          _popupField(
            'Complete Time',
            row.completeTime,
            theme,
            muted,
            headingColor,
          ),
          Divider(height: 14, color: borderColor),
          Row(
            children: [
              _popupMeasurementCell(
                'Weight',
                row.weight,
                theme,
                muted,
                headingColor,
              ),
              _popupMeasurementCell(
                'Length',
                row.length,
                theme,
                muted,
                headingColor,
              ),
              _popupMeasurementCell(
                'Width',
                row.width,
                theme,
                muted,
                headingColor,
              ),
              _popupMeasurementCell(
                'Height',
                row.height,
                theme,
                muted,
                headingColor,
              ),
              _popupMeasurementCell(
                'Volume',
                row.volume,
                theme,
                muted,
                headingColor,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _popupField(
    String label,
    String value,
    ThemeData theme,
    Color muted,
    Color headingColor,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              label,
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 11,
                color: muted,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value.isEmpty ? '-' : value,
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: headingColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _popupMeasurementCell(
    String label,
    String value,
    ThemeData theme,
    Color muted,
    Color headingColor,
  ) {
    final isEmpty = value == '-' || value.isEmpty;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: muted,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              isEmpty ? '-' : value,
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: isEmpty ? const Color(0xFFEF4444) : headingColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _UpdatingDots extends StatefulWidget {
  const _UpdatingDots({
    this.label = '',
    required this.color,
    this.fontSize = 11,
    this.dotsBefore = false,
  });

  final String label;
  final Color color;
  final double fontSize;
  final bool dotsBefore;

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
          widget.dotsBefore ? '$dots ${widget.label}' : '${widget.label}$dots',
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

class _BulkyDonutPainter extends CustomPainter {
  const _BulkyDonutPainter({
    required this.rate,
    required this.total,
    required this.color,
    required this.trackColor,
  });

  final double rate;
  final int total;
  final Color color;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 7.0;
    final rect = Rect.fromLTWH(
      strokeWidth / 2,
      strokeWidth / 2,
      size.width - strokeWidth,
      size.height - strokeWidth,
    );
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawArc(rect, 0, 3.141592653589793 * 2, false, trackPaint);

    if (total <= 0 || rate <= 0) return;
    final valuePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..color = color;
    canvas.drawArc(
      rect,
      -3.141592653589793 / 2,
      3.141592653589793 * 2 * rate.clamp(0.0, 1.0),
      false,
      valuePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _BulkyDonutPainter oldDelegate) {
    return oldDelegate.rate != rate ||
        oldDelegate.total != total ||
        oldDelegate.color != color ||
        oldDelegate.trackColor != trackColor;
  }
}
