import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/poh_order.dart';
import '../providers/finance_provider.dart';
import '../services/module_controller.dart';
import '../services/poh_api_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_header.dart';
import '../widgets/station_picker_sheet.dart';
import '../widgets/toast_banner.dart';

/// Halaman POH (Delivery On-Hold).
///
/// Menampilkan data yang sama dengan halaman "Delivery On-Hold Details"
/// pada dashboard AM_V2: daftar order on-hold, status validasi recipient,
/// sisa percobaan pengiriman, dan reminder Re-OnHold untuk Validation Failed.
class PohScreen extends StatefulWidget {
  const PohScreen({
    super.key,
    required this.provider,
    required this.controller,
  });

  final FinanceProvider provider;
  final ModuleController controller;

  @override
  State<PohScreen> createState() => _PohScreenState();
}

enum _PohFilter { all, failed, passed, noRecord }

class _PohScreenState extends State<PohScreen> {
  static const _failedColor = Color(0xFFEF4444);
  static const _passedColor = Color(0xFF10B981);
  static const _noRecordColor = Color(0xFF94A3B8);

  final PohApiService _api = PohApiService();
  final TextEditingController _searchController = TextEditingController();
  int? _lastStationId;

  PohDataset? _dataset;
  bool _loading = false;
  bool _hasLoaded = false;
  String? _error;
  int _validationDone = 0;
  int _validationTotal = 0;
  String _query = '';
  _PohFilter _filter = _PohFilter.all;

  @override
  void initState() {
    super.initState();
    _lastStationId = widget.controller.activeModule?.stationId;
    widget.controller.addListener(_handleModuleChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleModuleChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _handleModuleChanged() {
    final stationId = widget.controller.activeModule?.stationId;
    if (stationId == _lastStationId) return;
    _lastStationId = stationId;
    if (!mounted) return;
    setState(() {
      _dataset = null;
      _hasLoaded = false;
      _error = null;
      _validationDone = 0;
      _validationTotal = 0;
    });
  }

  Future<String> _resolveCookie() => widget.controller.resolveCookie();

  /// Memastikan modul aktif adalah station Hub. Jika bukan, arahkan user
  /// untuk mengganti modul lewat daftar station yang hanya berisi Hub.
  Future<bool> _ensureLastMileModule() async {
    if (widget.controller.activeModule == null) {
      await widget.controller.load(remote: true);
    }
    if (!mounted) return false;
    if (widget.controller.isLastMileModule) return true;

    final currentName =
        widget.controller.activeModule?.name ?? 'Belum ada modul aktif';
    final shouldPick = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final isDark = Theme.of(dialogContext).brightness == Brightness.dark;
        final muted = isDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight;
        return AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          icon: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: _failedColor.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.swap_horiz_rounded,
              size: 24,
              color: _failedColor,
            ),
          ),
          title: const Text(
            'Modul aktif bukan Last Mile',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Modul yang sedang aktif:',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 10.5,
                  color: muted,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                currentName,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Data POH hanya tersedia di modul Last Mile (contoh: '
                'Subang Hub = Last Mile). Subang First Mile Hub termasuk '
                'First Mile Hub dan tidak dapat digunakan untuk POH. '
                'Ganti modul terlebih dahulu untuk melanjutkan.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 11,
                  height: 1.4,
                ),
              ),
            ],
          ),
          actionsAlignment: MainAxisAlignment.center,
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Batal'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.dashboard_rounded, size: 16),
              label: const Text('Pilih Modul Last Mile'),
            ),
          ],
        );
      },
    );

    if (shouldPick != true || !mounted) return false;

    final switched = await showStationPickerSheet(
      context,
      controller: widget.controller,
      lastMileOnly: true,
    );
    if (!mounted) return false;
    if (switched && widget.controller.isLastMileModule) {
      ToastBanner.show(
        context,
        message:
            'Modul diganti ke ${widget.controller.activeModule?.name ?? 'station Last Mile'}.',
        icon: Icons.swap_horiz_rounded,
      );
      return true;
    }
    return false;
  }

  Future<void> _loadData() async {
    if (_loading) return;
    if (!await _ensureLastMileModule()) return;
    if (!mounted) return;

    setState(() {
      _loading = true;
      _error = null;
      _dataset = null;
      _hasLoaded = false;
      _validationDone = 0;
      _validationTotal = 0;
    });

    try {
      final cookie = await _resolveCookie();
      if (cookie.isEmpty) {
        throw const FormatException(
          'Sesi SPX tidak ditemukan. Silakan login ulang terlebih dahulu.',
        );
      }

      final dataset = await _api.fetchDataset(cookie: cookie);
      if (!mounted) return;
      setState(() => _dataset = dataset);

      final shipmentIds = dataset.orders
          .map((order) => order.spxTn)
          .where((id) => id.isNotEmpty && id != '-')
          .toList(growable: false);

      if (shipmentIds.isEmpty) {
        if (!mounted) return;
        setState(() => _hasLoaded = true);
        return;
      }

      setState(() => _validationTotal = shipmentIds.length);

      final validations = await _api.fetchValidations(
        cookie: cookie,
        shipmentIds: shipmentIds,
        onProgress: (completed, total) {
          if (!mounted) return;
          setState(() {
            _validationDone = completed;
            _validationTotal = total;
          });
        },
      );

      if (!mounted) return;
      setState(() {
        _dataset = dataset.withValidations(validations);
        _hasLoaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = _friendlyError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _friendlyError(Object error) {
    if (error is FormatException) {
      final message = error.message.toString().trim();
      return message.isEmpty
          ? 'Gagal mengambil data Delivery On-Hold.'
          : message;
    }
    if (error is HttpException) {
      return 'Gagal terhubung ke server SPX: ${error.message}';
    }
    if (error is SocketException) {
      return 'Tidak ada koneksi internet. Periksa jaringan lalu coba lagi.';
    }
    return 'Gagal mengambil data Delivery On-Hold: $error';
  }

  List<PohOrder> _filteredOrders(PohDataset dataset) {
    final query = _query.trim().toLowerCase();

    return dataset.orders
        .where((order) {
          final validation = order.validation;
          final statusMatch = switch (_filter) {
            _PohFilter.all => true,
            _PohFilter.failed => validation?.isFailed ?? false,
            _PohFilter.passed => validation?.isPassed ?? false,
            _PohFilter.noRecord => !(validation?.hasRecord ?? false),
          };
          if (!statusMatch) return false;

          if (query.isEmpty) return true;
          if (order.spxTn.toLowerCase().contains(query)) return true;
          if (order.reason.toLowerCase().contains(query)) return true;
          if (order.driverName.toLowerCase().contains(query)) return true;
          for (final value in order.values.values) {
            if (value.toLowerCase().contains(query)) return true;
          }
          return false;
        })
        .toList(growable: false);
  }

  Future<void> _copyReminder(PohDataset dataset) async {
    if (!dataset.hasValidation) {
      ToastBanner.show(
        context,
        message: 'Tunggu sampai data validasi selesai dimuat.',
        icon: Icons.hourglass_empty_rounded,
        iconColor: _noRecordColor,
      );
      return;
    }
    if (dataset.failed == 0) {
      ToastBanner.show(
        context,
        message: 'Tidak ada order dengan Validation Failed.',
        icon: Icons.check_circle_rounded,
        iconColor: _passedColor,
      );
      return;
    }

    await Clipboard.setData(ClipboardData(text: dataset.buildReminderText()));
    if (!mounted) return;
    ToastBanner.show(
      context,
      message: 'Reminder Re-OnHold berhasil disalin.',
      iconColor: _passedColor,
    );
  }

  void _showOrderDetail(PohOrder order) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final heading = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          initialChildSize: 0.72,
          minChildSize: 0.4,
          maxChildSize: 0.94,
          expand: false,
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: isDark
                    ? AppColors.surfaceContainerLowestDark
                    : AppColors.surfaceContainerLowestLight,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(20),
                ),
                border: Border.all(
                  color: isDark
                      ? AppColors.outlineVariantDark
                      : AppColors.outlineVariantLight,
                ),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.outlineDark
                          : AppColors.outlineVariantLight,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                order.spxTn.isEmpty ? '-' : order.spxTn,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: heading,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Detail Delivery On-Hold',
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _StatusChip(
                          validation: order.validation,
                          passedColor: _passedColor,
                          failedColor: _failedColor,
                          noRecordColor: _noRecordColor,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: _DetailStat(
                            label: 'Last Record OH',
                            value: order.validation?.time ?? '-',
                            color: heading,
                            muted: muted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _DetailStat(
                            label: 'Remaining OH',
                            value: order.validation?.remainingText ?? '-',
                            color: heading,
                            muted: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    color: isDark
                        ? AppColors.outlineVariantDark
                        : AppColors.outlineVariantLight,
                  ),
                  Expanded(
                    child: ListView(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
                      children: [
                        for (final entry in order.values.entries)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: Text(
                                    entry.key,
                                    style: TextStyle(
                                      fontFamily: 'Plus Jakarta Sans',
                                      fontSize: 10.5,
                                      color: muted,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  flex: 5,
                                  child: Text(
                                    entry.value.trim().isEmpty
                                        ? '-'
                                        : entry.value,
                                    textAlign: TextAlign.right,
                                    style: TextStyle(
                                      fontFamily: 'Plus Jakarta Sans',
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: heading,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: order.spxTn),
                            );
                            if (!sheetContext.mounted) return;
                            Navigator.of(sheetContext).pop();
                            if (!mounted) return;
                            ToastBanner.show(
                              context,
                              message: 'SPX TN disalin.',
                              iconColor: _passedColor,
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('Salin SPX TN'),
                          style: FilledButton.styleFrom(
                            backgroundColor: isDark
                                ? AppColors.primaryFixedDim
                                : AppColors.primary,
                            foregroundColor: isDark
                                ? AppColors.onPrimaryFixed
                                : AppColors.onPrimary,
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
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final heading = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;
    final accent = isDark ? AppColors.primaryFixedDim : AppColors.primary;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        return Scaffold(
          appBar: AppHeader(
            provider: widget.provider,
            controller: widget.controller,
          ),
          body: Column(
            children: [
              _buildModuleCard(
                isDark: isDark,
                theme: theme,
                muted: muted,
                heading: heading,
                accent: accent,
              ),
              Expanded(
                child: _buildBody(
                  isDark: isDark,
                  theme: theme,
                  muted: muted,
                  heading: heading,
                  accent: accent,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _openStationPicker() async {
    if (widget.controller.loading) return;
    final switched = await showStationPickerSheet(
      context,
      controller: widget.controller,
      lastMileOnly: true,
    );
    if (!mounted || !switched) return;
    ToastBanner.show(
      context,
      message:
          'Modul aktif diganti ke ${widget.controller.activeModule?.name ?? 'station baru'}.',
      icon: Icons.swap_horiz_rounded,
    );
  }

  Widget _buildModuleCard({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    final active = widget.controller.activeModule;
    final isLastMile = widget.controller.isLastMileModule;
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final warningColor = _failedColor;
    final showWarning = !isLastMile && active != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 10),
        decoration: BoxDecoration(
          color: theme.cardTheme.color,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: showWarning
                ? warningColor.withValues(alpha: 0.35)
                : borderColor,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'POH',
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: heading,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '· Delivery On-Hold',
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 9.5,
                    color: muted,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: widget.controller.loading
                      ? null
                      : _openStationPicker,
                  icon: Icon(Icons.swap_horiz_rounded, size: 15, color: accent),
                  label: Text(
                    'Ganti Modul',
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(
                  Icons.dashboard_rounded,
                  size: 15,
                  color: isLastMile ? accent : muted,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Modul aktif',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 8.5,
                          color: muted,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        widget.controller.loading && active == null
                            ? 'Memuat modul...'
                            : active?.name ?? 'Belum ada modul aktif',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: active != null ? heading : muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Muat ulang data POH',
                  child: FilledButton.icon(
                    onPressed: _loading ? null : _loadData,
                    icon: _loading
                        ? SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: accent,
                            ),
                          )
                        : Icon(Icons.refresh_rounded, size: 14, color: accent),
                    label: const Text(
                      'Update Data',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent.withValues(alpha: 0.14),
                      foregroundColor: accent,
                      disabledBackgroundColor: accent.withValues(alpha: 0.08),
                      disabledForegroundColor: accent.withValues(alpha: 0.6),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      minimumSize: const Size(0, 30),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (showWarning) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 13,
                    color: warningColor,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Modul ini bukan modul Last Mile. Data POH hanya '
                      'tersedia di modul Last Mile (contoh: Subang Hub = '
                      'Last Mile).',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 9.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: warningColor,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    if (_loading) {
      return _buildLoadingBody(
        isDark: isDark,
        theme: theme,
        muted: muted,
        accent: accent,
      );
    }
    if (_error != null) {
      return _buildErrorBody(
        isDark: isDark,
        theme: theme,
        muted: muted,
        heading: heading,
        accent: accent,
      );
    }

    final dataset = _dataset;
    if (dataset == null) {
      return _buildIdleBody(
        isDark: isDark,
        theme: theme,
        muted: muted,
        heading: heading,
        accent: accent,
      );
    }

    final filtered = _filteredOrders(dataset);

    return RefreshIndicator(
      onRefresh: _loadData,
      color: accent,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildSummaryCard(
                    dataset: dataset,
                    isLoadingValidation: !_hasLoaded,
                    isDark: isDark,
                    theme: theme,
                    muted: muted,
                    heading: heading,
                    accent: accent,
                  ),
                  const SizedBox(height: 12),
                  _buildSearchField(
                    isDark: isDark,
                    muted: muted,
                    heading: heading,
                    accent: accent,
                  ),
                  const SizedBox(height: 8),
                  _buildFilters(
                    dataset: dataset,
                    isDark: isDark,
                    muted: muted,
                    accent: accent,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${filtered.length} order ditampilkan',
                          style: TextStyle(
                            fontFamily: 'Plus Jakarta Sans',
                            fontSize: 10.5,
                            color: muted,
                          ),
                        ),
                      ),
                      if (dataset.hasValidation)
                        Text(
                          'Diperbarui ${_formatTime(dataset.updatedAt)}',
                          style: TextStyle(
                            fontFamily: 'Plus Jakarta Sans',
                            fontSize: 10,
                            color: muted,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _buildEmptyFiltered(
                muted: muted,
                heading: heading,
                noDataAtAll: dataset.orders.isEmpty,
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              sliver: SliverList.builder(
                itemCount: filtered.length,
                itemBuilder: (context, index) {
                  return _buildOrderCard(
                    filtered[index],
                    isDark: isDark,
                    theme: theme,
                    muted: muted,
                    heading: heading,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildIdleBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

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
                'Data POH belum dimuat',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: heading,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Tekan tombol di bawah untuk mengambil data Delivery On-Hold '
                'terbaru dari server SPX.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  height: 1.35,
                  color: muted,
                ),
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.search_rounded, size: 18),
                label: const Text('Cari Data'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: isDark
                      ? AppColors.onPrimaryFixed
                      : AppColors.onPrimary,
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

  Widget _buildLoadingBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color accent,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final statusText = _validationTotal > 0
        ? 'Memvalidasi $_validationDone/$_validationTotal order...'
        : 'Mengunduh data on-hold dari server SPX...';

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
                width: 42,
                height: 42,
                child: CircularProgressIndicator(strokeWidth: 3, color: accent),
              ),
              const SizedBox(height: 16),
              Text(
                'Mengambil Data POH',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: isDark
                      ? AppColors.onSurfaceDark
                      : AppColors.onSurfaceLight,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                statusText,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: muted,
                ),
              ),
              if (_validationTotal > 0) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    value: _validationTotal == 0
                        ? null
                        : _validationDone / _validationTotal,
                    backgroundColor: accent.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildErrorBody({
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 24),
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
                  color: _failedColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.cloud_off_rounded,
                  size: 26,
                  color: _failedColor,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Gagal memuat data POH',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: heading,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _error ?? '',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  height: 1.4,
                  color: muted,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadData,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Coba Lagi'),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: isDark
                      ? AppColors.onPrimaryFixed
                      : AppColors.onPrimary,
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

  Widget _buildSummaryCard({
    required PohDataset dataset,
    required bool isLoadingValidation,
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);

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
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.inventory_2_rounded, size: 20, color: accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Delivery On-Hold',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: heading,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isLoadingValidation
                          ? 'Mengambil status validasi...'
                          : 'Ringkasan validasi order on-hold',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 10,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (dataset.failed > 0)
                Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _copyReminder(dataset),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.copy_rounded, size: 13, color: accent),
                          const SizedBox(width: 4),
                          Text(
                            'Salin',
                            style: TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.inventory_2_rounded,
                  label: 'Total Order',
                  value: '${dataset.total}',
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.cancel_rounded,
                  label: 'Failed',
                  value: '${dataset.failed}',
                  color: _failedColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.check_circle_rounded,
                  label: 'Passed',
                  value: '${dataset.passed}',
                  color: _passedColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.help_rounded,
                  label: 'No Record',
                  value: '${dataset.noRecord}',
                  color: _noRecordColor,
                ),
              ),
            ],
          ),
          if (dataset.failed > 0) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _failedColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _failedColor.withValues(alpha: 0.25)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 15,
                    color: _failedColor,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Ada ${dataset.failed} Order ID yang harus di-reminder '
                      'ke courier bahwa order id yang failed validation '
                      'di re-onhold.',
                      style: const TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 10,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: _failedColor,
                      ),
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

  Widget _buildSearchField({
    required bool isDark,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    return TextField(
      controller: _searchController,
      onChanged: (value) => setState(() => _query = value),
      textInputAction: TextInputAction.search,
      cursorColor: accent,
      style: TextStyle(
        fontFamily: 'Plus Jakarta Sans',
        fontSize: 11.5,
        color: heading,
      ),
      decoration: InputDecoration(
        hintText: 'Cari SPX TN, driver, atau alasan...',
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
        suffixIcon: _query.isEmpty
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
                  _searchController.clear();
                  setState(() => _query = '');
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
          borderSide: BorderSide(color: accent),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      ),
    );
  }

  Widget _buildFilters({
    required PohDataset dataset,
    required bool isDark,
    required Color muted,
    required Color accent,
  }) {
    final filters = <({_PohFilter value, String label, int count})>[
      (value: _PohFilter.all, label: 'Semua', count: dataset.total),
      (value: _PohFilter.failed, label: 'Failed', count: dataset.failed),
      (value: _PohFilter.passed, label: 'Passed', count: dataset.passed),
      (value: _PohFilter.noRecord, label: 'No Record', count: dataset.noRecord),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final filter in filters) ...[
            ChoiceChip(
              selected: _filter == filter.value,
              label: Text(
                '${filter.label} (${filter.count})',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: _filter == filter.value ? accent : muted,
                ),
              ),
              labelPadding: const EdgeInsets.symmetric(horizontal: 3),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              selectedColor: accent.withValues(alpha: 0.14),
              backgroundColor: isDark
                  ? AppColors.surfaceContainerHighDark
                  : AppColors.surfaceContainerHighLight,
              side: BorderSide(
                color: _filter == filter.value
                    ? accent.withValues(alpha: 0.5)
                    : (isDark
                          ? AppColors.outlineVariantDark
                          : AppColors.outlineVariantLight),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              onSelected: (_) => setState(() => _filter = filter.value),
            ),
            const SizedBox(width: 6),
          ],
        ],
      ),
    );
  }

  Widget _buildEmptyFiltered({
    required Color muted,
    required Color heading,
    required bool noDataAtAll,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 40),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            noDataAtAll ? Icons.inventory_2_outlined : Icons.search_off_rounded,
            size: 38,
            color: muted,
          ),
          const SizedBox(height: 10),
          Text(
            noDataAtAll
                ? 'Tidak ada order Delivery On-Hold'
                : 'Tidak ada order yang cocok',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: heading,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            noDataAtAll
                ? 'Saat ini tidak ada order yang masuk kategori Delivery '
                      'On-Hold pada modul aktif. Coba muat ulang beberapa saat '
                      'lagi.'
                : 'Coba ubah kata kunci atau filter status validasi.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10.5,
              height: 1.35,
              color: muted,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCard(
    PohOrder order, {
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final validation = order.validation;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: theme.cardTheme.color,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _showOrderDetail(order),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: borderColor),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        order.spxTn.isEmpty ? '-' : order.spxTn,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: heading,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _StatusChip(
                      validation: validation,
                      passedColor: _passedColor,
                      failedColor: _failedColor,
                      noRecordColor: _noRecordColor,
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                _InfoLine(
                  icon: Icons.dashboard_rounded,
                  text: order.reason.trim().isEmpty
                      ? 'Tanpa alasan on-hold'
                      : order.reason,
                  color: heading,
                  muted: muted,
                  maxLines: 2,
                ),
                if (order.driverName.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _InfoLine(
                    icon: Icons.person_outline_rounded,
                    text: order.driverName,
                    color: muted,
                    muted: muted,
                    maxLines: 1,
                  ),
                ],
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _MiniInfo(
                        label: 'Last Record OH',
                        value: validation?.time ?? '-',
                        muted: muted,
                        heading: heading,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _MiniInfo(
                        label: 'Remaining OH',
                        value: validation?.remainingText ?? '-',
                        muted: muted,
                        heading: validation?.remainingAttempts == 0
                            ? _failedColor
                            : heading,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    'Lihat detail ›',
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? AppColors.primaryFixedDim
                          : AppColors.primary,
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

  String _formatTime(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: color,
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 9.5,
                    fontWeight: FontWeight.w500,
                    color: color.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({
    required this.validation,
    required this.passedColor,
    required this.failedColor,
    required this.noRecordColor,
  });

  final PohValidation? validation;
  final Color passedColor;
  final Color failedColor;
  final Color noRecordColor;

  @override
  Widget build(BuildContext context) {
    final status = validation;
    final Color color;
    final IconData icon;
    if (status?.isFailed ?? false) {
      color = failedColor;
      icon = Icons.cancel_rounded;
    } else if (status?.isPassed ?? false) {
      color = passedColor;
      icon = Icons.check_circle_rounded;
    } else {
      color = noRecordColor;
      icon = Icons.help_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            status?.label ?? 'No Record',
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 8.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({
    required this.icon,
    required this.text,
    required this.color,
    required this.muted,
    this.maxLines = 1,
  });

  final IconData icon;
  final String text;
  final Color color;
  final Color muted;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 13, color: muted),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10.5,
              height: 1.3,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniInfo extends StatelessWidget {
  const _MiniInfo({
    required this.label,
    required this.value,
    required this.muted,
    required this.heading,
  });

  final String label;
  final String value;
  final Color muted;
  final Color heading;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: muted.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 8.5,
              color: muted,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: heading,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailStat extends StatelessWidget {
  const _DetailStat({
    required this.label,
    required this.value,
    required this.color,
    required this.muted,
  });

  final String label;
  final String value;
  final Color color;
  final Color muted;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: muted.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 9,
              color: muted,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
