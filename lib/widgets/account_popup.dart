import 'dart:async';

import 'package:flutter/material.dart';

import '../models/spx_station.dart';
import '../services/session_store.dart';
import '../services/spx_api_service.dart';
import '../theme/app_colors.dart';
import 'email_avatar.dart';
import 'toast_banner.dart';

/// Hasil penyegaran modul dari popup akun.
typedef AccountPopupRefreshResult = ({
  SpxActiveModule? module,
  List<SpxStation> stations,
  Session? session,
});

/// Hasil pergantian modul dari popup akun.
typedef AccountPopupSwitchResult = ({
  SpxActiveModule module,
  List<SpxStation> stations,
});

typedef AccountPopupRefresh = Future<AccountPopupRefreshResult> Function();

typedef AccountPopupSwitch = Future<AccountPopupSwitchResult> Function(
  SpxStation station,
);

/// Popup profil pengguna yang sama persis di semua menu.
///
/// Widget ini adalah implementasi asli dari menu Penalty (StatisticsScreen),
/// dipakai bersama oleh header Penalty maupun header menu lain (POH, Stuck
/// Order, Pickup RR, STD) melalui [AppHeader]. Perbedaan antar halaman hanya
/// pada data dan callback yang diberikan pemanggil.
///
/// Modul Akses meluas inline di dalam popup (bukan sheet terpisah), akun
/// tersimpan bisa masuk cepat / reauth / dihapus, dan tersedia menu
/// "Perbarui Password / Login".
Future<void> showAccountPopup(
  BuildContext context, {
  required Session? activeSession,
  required List<Session> savedAccounts,
  required List<SpxStation> stations,
  required SpxActiveModule? activeModule,
  required bool loadingModule,
  required bool moduleLoadFailed,
  required String? packageVersion,
  required AccountPopupRefresh onRefreshModule,
  required AccountPopupSwitch onSwitchStation,
  required String Function(Object error) friendlyError,
  required VoidCallback onToggleTheme,
  required Future<void> Function() onLogin,
  required Future<void> Function(Session account) onQuickLogin,
  required Future<void> Function(Session account) onReauth,
  required Future<void> Function(Session account) onRemoveAccount,
  required Future<void> Function() onLogout,
}) async {
  final stationSearchController = TextEditingController();
  final stationSectionExpanded = ValueNotifier<bool>(false);
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Profil Pengguna',
      barrierColor: Colors.black.withValues(alpha: 0.35),
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return _AccountPopupContent(
          activeSession: activeSession,
          savedAccounts: savedAccounts,
          stations: stations,
          activeModule: activeModule,
          loadingModule: loadingModule,
          moduleLoadFailed: moduleLoadFailed,
          packageVersion: packageVersion,
          stationSearchController: stationSearchController,
          stationSectionExpanded: stationSectionExpanded,
          onRefreshModule: onRefreshModule,
          onSwitchStation: onSwitchStation,
          friendlyError: friendlyError,
          onToggleTheme: onToggleTheme,
          onLogin: onLogin,
          onQuickLogin: onQuickLogin,
          onReauth: onReauth,
          onRemoveAccount: onRemoveAccount,
          onLogout: onLogout,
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
  } finally {
    stationSearchController.dispose();
    stationSectionExpanded.dispose();
  }
}

class _AccountPopupContent extends StatefulWidget {
  const _AccountPopupContent({
    required this.activeSession,
    required this.savedAccounts,
    required this.stations,
    required this.activeModule,
    required this.loadingModule,
    required this.moduleLoadFailed,
    required this.packageVersion,
    required this.stationSearchController,
    required this.stationSectionExpanded,
    required this.onRefreshModule,
    required this.onSwitchStation,
    required this.friendlyError,
    required this.onToggleTheme,
    required this.onLogin,
    required this.onQuickLogin,
    required this.onReauth,
    required this.onRemoveAccount,
    required this.onLogout,
  });

  final Session? activeSession;
  final List<Session> savedAccounts;
  final List<SpxStation> stations;
  final SpxActiveModule? activeModule;
  final bool loadingModule;
  final bool moduleLoadFailed;
  final String? packageVersion;
  final TextEditingController stationSearchController;
  final ValueNotifier<bool> stationSectionExpanded;
  final AccountPopupRefresh onRefreshModule;
  final AccountPopupSwitch onSwitchStation;
  final String Function(Object error) friendlyError;
  final VoidCallback onToggleTheme;
  final Future<void> Function() onLogin;
  final Future<void> Function(Session account) onQuickLogin;
  final Future<void> Function(Session account) onReauth;
  final Future<void> Function(Session account) onRemoveAccount;
  final Future<void> Function() onLogout;

  @override
  State<_AccountPopupContent> createState() => _AccountPopupContentState();
}

class _AccountPopupContentState extends State<_AccountPopupContent> {
  var _showAccounts = false;
  late SpxActiveModule? _popupModule = widget.activeModule;
  late List<SpxStation> _popupStations = widget.stations;
  late bool _popupLoading = widget.loadingModule;
  late bool _popupModuleFailed = widget.moduleLoadFailed;
  late Session? _popupSession = widget.activeSession;
  int? _popupSwitchingStationId;

  Session? get _activeSession =>
      _popupSession != null && _popupSession!.looksLoggedIn
      ? _popupSession
      : null;

  void _closePopup() => Navigator.of(context).pop();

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
    final loggedIn = _activeSession != null;

    if (loggedIn) {
      final session = _activeSession!;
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

  /// Ganti modul aktif lewat callback pemanggil, lalu segarkan daftar
  /// station agar status modul di popup ikut berubah.
  Future<void> _switchStation(SpxStation station) async {
    if (_activeSession == null) return;
    if (_popupSwitchingStationId != null) return;
    if (station.id == _popupModule?.stationId) return;

    setState(() => _popupSwitchingStationId = station.id);

    try {
      final result = await widget.onSwitchStation(station);

      if (!mounted) return;
      setState(() {
        _popupModule = result.module;
        _popupStations = result.stations;
        _popupModuleFailed = false;
      });
      ToastBanner.show(
        context,
        message: 'Modul aktif diganti ke ${result.module.name}',
        icon: Icons.swap_horiz_rounded,
      );
    } catch (error) {
      if (!mounted) return;
      ToastBanner.show(
        context,
        message: widget.friendlyError(error),
        icon: Icons.error_outline_rounded,
        iconColor: const Color(0xFFEF4444),
      );
    } finally {
      if (mounted) {
        setState(() => _popupSwitchingStationId = null);
      }
    }
  }

  Future<void> _refreshModule() async {
    setState(() => _popupLoading = true);
    final stopwatch = Stopwatch()..start();
    try {
      final result = await widget.onRefreshModule();
      if (!mounted) return;
      setState(() {
        _popupSession = result.session;
        _popupModule = result.module;
        _popupStations = result.stations;
        _popupModuleFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _popupModuleFailed = true);
    } finally {
      final elapsed = stopwatch.elapsed;
      const minimumDuration = Duration(milliseconds: 900);
      if (elapsed < minimumDuration) {
        await Future<void>.delayed(minimumDuration - elapsed);
      }
      if (mounted) {
        setState(() => _popupLoading = false);
      }
    }
  }

  Widget _accountMenuItem({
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

  /// Baris kecil berisi icon kartu ID + nomor (pengganti teks "ID").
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

  Widget _buildPopupStations({
    required List<SpxStation> stations,
    required int? currentStationId,
    required int? switchingStationId,
    required ValueChanged<SpxStation> onSelect,
    required TextEditingController searchController,
    required VoidCallback onSearchChanged,
    required bool isDark,
    required ThemeData theme,
  }) {
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final heading = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;
    final actionColor = isDark ? AppColors.primaryFixed : AppColors.primary;
    const activeColor = Color(0xFF10B981);
    final rawQuery = searchController.text.trim();
    final query = rawQuery.toLowerCase();
    final filteredStations = query.isEmpty
        ? stations
        : stations.where((station) {
            if (station.name.toLowerCase().contains(query)) return true;
            if ((station.code ?? '').toLowerCase().contains(query)) {
              return true;
            }
            return '${station.id}'.contains(query);
          }).toList();

    if (stations.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Text(
          'Belum ada modul tersimpan. Tekan refresh di atas untuk memuat.',
          style: theme.textTheme.bodySmall?.copyWith(
            fontSize: 11,
            color: muted,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: searchController,
            onChanged: (_) => onSearchChanged(),
            textInputAction: TextInputAction.search,
            cursorColor: actionColor,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 11.5,
              color: heading,
            ),
            decoration: InputDecoration(
              hintText: 'Cari modul...',
              hintStyle: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 11,
                color: muted,
              ),
              prefixIcon: Icon(Icons.search_rounded, size: 15, color: muted),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 28,
                minHeight: 28,
              ),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Hapus pencarian',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 28,
                        height: 28,
                      ),
                      icon: Icon(Icons.clear_rounded, size: 15, color: muted),
                      onPressed: () {
                        searchController.clear();
                        onSearchChanged();
                      },
                    ),
              suffixIconConstraints: const BoxConstraints(
                minWidth: 28,
                minHeight: 28,
              ),
              isDense: true,
              constraints: const BoxConstraints.tightFor(height: 38),
              filled: true,
              fillColor: isDark
                  ? AppColors.surfaceContainerHighDark
                  : AppColors.surfaceContainerHighLight,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(
                  color: isDark
                      ? AppColors.outlineVariantDark
                      : AppColors.outlineVariantLight,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: actionColor),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 6,
              ),
            ),
          ),
          const SizedBox(height: 4),
          if (filteredStations.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Tidak ada modul yang cocok dengan "$rawQuery".',
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: muted,
                ),
              ),
            )
          else
            for (final station in filteredStations)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap:
                      station.id == currentStationId ||
                          switchingStationId != null
                      ? null
                      : () => onSelect(station),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 2,
                      vertical: 6,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.dashboard_rounded,
                          size: 18,
                          color: station.id == currentStationId
                              ? activeColor
                              : muted,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                station.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: heading,
                                ),
                              ),
                              const SizedBox(height: 1),
                              _idBadge(
                                id: '${station.id}',
                                muted: muted,
                                fontSize: 10,
                                suffix: station.code != null
                                    ? ' · ${station.code}'
                                    : null,
                              ),
                            ],
                          ),
                        ),
                        if (switchingStationId == station.id)
                          Padding(
                            padding: const EdgeInsets.only(top: 2, left: 6),
                            child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: actionColor,
                              ),
                            ),
                          )
                        else if (station.id == currentStationId)
                          Text(
                            'Aktif',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: activeColor,
                            ),
                          )
                        else
                          Text(
                            'Gunakan',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: actionColor,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
        ],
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
    final savedAccounts = widget.savedAccounts;

    if (savedAccounts.isEmpty) {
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
        for (final account in savedAccounts)
          InkWell(
            onTap: () {
              closePopup();
              unawaited(widget.onQuickLogin(account));
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  EmailAvatar(
                    email: account.accountEmail,
                    radius: 15,
                    backgroundColor: isDark
                        ? AppColors.surfaceContainerHighDark
                        : AppColors.surfaceContainerHighLight,
                    fallbackChild: Icon(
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
                          _activeSession != null &&
                                  account.isSameAccount(_activeSession!)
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
                      unawaited(widget.onReauth(account));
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
                      unawaited(widget.onRemoveAccount(account));
                    },
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final heading = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final activeSession = _activeSession;
    final displayName = activeSession?.prettyDisplayName ?? 'Belum Masuk';
    final email = activeSession?.accountEmail;
    final showEmail = email != null && email != activeSession?.displayName;
    final subtitle = activeSession == null
        ? 'Login to your SPX account'
        : showEmail
        ? email
        : 'Connected to Server SPX';
    final subtitleColor = activeSession != null && !showEmail
        ? const Color(0xFF10B981)
        : muted;

    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: EdgeInsets.only(
          top: MediaQuery.of(context).padding.top + 68,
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
              maxHeight: MediaQuery.of(context).size.height * 0.72,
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
                                          activeSession != null && !showEmail
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                      color: subtitleColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            InkWell(
                              borderRadius: BorderRadius.circular(6),
                              onTap: activeSession == null
                                  ? null
                                  : () => setState(
                                      () =>
                                          widget.stationSectionExpanded.value =
                                              !widget
                                                  .stationSectionExpanded
                                                  .value,
                                    ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 1,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.dashboard_rounded,
                                      size: 14,
                                      color: _popupLoading
                                          ? muted
                                          : _popupModule != null
                                          ? const Color(0xFF10B981)
                                          : muted,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: _popupLoading
                                          ? _UpdatingDots(
                                              label: 'Check module active',
                                              dotsBefore: true,
                                              color: muted,
                                              fontSize: 11,
                                            )
                                          : Text(
                                              activeSession == null
                                                  ? 'Tidak ada modul aktif'
                                                  : _popupModuleFailed &&
                                                        _popupModule == null
                                                  ? 'Modul aktif belum dapat dimuat'
                                                  : _popupModule?.name ??
                                                        'Tidak ada modul aktif',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontFamily: 'Plus Jakarta Sans',
                                                fontSize: 11,
                                                fontWeight: _popupModule != null
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                                color: _popupModule != null
                                                    ? heading
                                                    : muted,
                                              ),
                                            ),
                                    ),
                                  ],
                                ),
                              ),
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
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: _popupLoading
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
                        onPressed: activeSession == null || _popupLoading
                            ? null
                            : _refreshModule,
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
                        if (activeSession != null) ...[
                          _accountMenuItem(
                            icon: Icons.dashboard_rounded,
                            label: 'Modul Akses (${_popupStations.length})',
                            trailing: Icon(
                              widget.stationSectionExpanded.value
                                  ? Icons.expand_less_rounded
                                  : Icons.expand_more_rounded,
                              size: 16,
                              color: muted,
                            ),
                            onTap: () => setState(
                              () => widget.stationSectionExpanded.value =
                                  !widget.stationSectionExpanded.value,
                            ),
                          ),
                          AnimatedSize(
                            duration: const Duration(milliseconds: 250),
                            curve: Curves.easeInOut,
                            alignment: Alignment.topCenter,
                            child: widget.stationSectionExpanded.value
                                ? _buildPopupStations(
                                    stations: _popupStations,
                                    currentStationId: _popupModule?.stationId,
                                    switchingStationId:
                                        _popupSwitchingStationId,
                                    onSelect: _switchStation,
                                    searchController:
                                        widget.stationSearchController,
                                    onSearchChanged: () => setState(() {}),
                                    isDark: isDark,
                                    theme: Theme.of(context),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                        _accountMenuItem(
                          icon: Icons.account_circle_outlined,
                          label: 'Kelola Akun SPX',
                          trailing: Icon(
                            _showAccounts
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 16,
                            color: muted,
                          ),
                          onTap: () =>
                              setState(() => _showAccounts = !_showAccounts),
                        ),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 250),
                          curve: Curves.easeInOut,
                          alignment: Alignment.topCenter,
                          child: _showAccounts
                              ? _buildPopupSavedAccounts(
                                  isDark: isDark,
                                  theme: Theme.of(context),
                                  closePopup: _closePopup,
                                )
                              : const SizedBox.shrink(),
                        ),
                        _accountMenuItem(
                          icon: widget.savedAccounts.isEmpty
                              ? Icons.login_rounded
                              : Icons.person_add_alt_1_rounded,
                          label: widget.savedAccounts.isEmpty
                              ? 'Masuk Akun SPX'
                              : 'Tambah Akun',
                          onTap: () {
                            _closePopup();
                            unawaited(widget.onLogin());
                          },
                        ),
                        if (activeSession != null)
                          _accountMenuItem(
                            icon: Icons.key_rounded,
                            label: 'Perbarui Password / Login',
                            onTap: () {
                              _closePopup();
                              unawaited(widget.onReauth(activeSession));
                            },
                          ),
                        _accountMenuItem(
                          icon: isDark
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                          label: isDark ? 'Mode Terang' : 'Mode Gelap',
                          onTap: () {
                            _closePopup();
                            widget.onToggleTheme();
                          },
                        ),
                        Divider(height: 1, color: borderColor),
                        if (activeSession != null)
                          _accountMenuItem(
                            icon: Icons.logout_rounded,
                            label: 'Keluar Akun',
                            color: const Color(0xFFEF4444),
                            onTap: () {
                              _closePopup();
                              unawaited(widget.onLogout());
                            },
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                          child: Column(
                            children: [
                              if (widget.packageVersion != null) ...[
                                Text(
                                  'Version ${widget.packageVersion}',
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
                                '© 2026 Last Mile. All rights reserved.',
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
  }
}

/// Titik animasi "Check module active..." pada popup akun.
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
