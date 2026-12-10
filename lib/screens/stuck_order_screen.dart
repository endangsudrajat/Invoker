import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/stuck_order.dart';
import '../providers/finance_provider.dart';
import '../services/module_controller.dart';
import '../services/stuck_order_api_service.dart';
import '../theme/app_colors.dart';
import '../widgets/app_header.dart';
import '../widgets/station_picker_sheet.dart';
import '../widgets/toast_banner.dart';

/// Halaman Stuck Order (Backlog).
///
/// Menampilkan data yang sama dengan halaman Backlog pada dashboard AM_V2:
/// export `export_backlog_total_v2`, ringkasan status, daftar Priority
/// Monitoring (status bukan Delivering dengan Destination Station sesuai
/// modul aktif), Time Stuck dari Latest Operation Time, serta pencarian
/// dan filter status/Time Stuck.
///
/// Kolom Buyer Name, Buyer Contact, Product Name, COD Ammount, dan
/// Buyer Address beserta API enrichment-nya tidak dipakai, begitu juga
/// Manual FU, Status FU, dan Note.
class StuckOrderScreen extends StatefulWidget {
  const StuckOrderScreen({
    super.key,
    required this.provider,
    required this.controller,
  });

  final FinanceProvider provider;
  final ModuleController controller;

  @override
  State<StuckOrderScreen> createState() => _StuckOrderScreenState();
}

enum _StuckScope { priority, all }

class _StuckOrderScreenState extends State<StuckOrderScreen> {
  static const _redColor = Color(0xFFEF4444);
  static const _orangeColor = Color(0xFFF97316);
  static const _amberColor = Color(0xFFF59E0B);
  static const _greenColor = Color(0xFF10B981);
  static const _blueColor = Color(0xFF3B82F6);

  final StuckOrderApiService _api = StuckOrderApiService();
  final TextEditingController _searchController = TextEditingController();
  String? _lastStationKey;

  StuckOrderDataset? _dataset;
  bool _loading = false;
  String? _error;
  String _query = '';
  _StuckScope _scope = _StuckScope.priority;
  String? _selectedStatus;
  String? _selectedBucket;

  @override
  void initState() {
    super.initState();
    _lastStationKey = _stationKey();
    widget.controller.addListener(_handleModuleChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_handleModuleChanged);
    _searchController.dispose();
    super.dispose();
  }

  String _stationKey() {
    final active = widget.controller.activeModule;
    return '${active?.stationId ?? ''}|${active?.name ?? ''}';
  }

  void _handleModuleChanged() {
    final key = _stationKey();
    if (key == _lastStationKey) return;
    _lastStationKey = key;
    if (!mounted) return;
    setState(() {
      _dataset = null;
      _error = null;
      _scope = _StuckScope.priority;
      _selectedStatus = null;
      _selectedBucket = null;
    });
  }

  /// Memastikan modul aktif adalah modul Last Mile. Jika bukan, arahkan
  /// user mengganti modul lewat daftar station yang khusus Last Mile
  /// (hardblock First Mile Hub, Admin, dan non-Hub di picker).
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
              color: _redColor.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.swap_horiz_rounded,
              size: 24,
              color: _redColor,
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
                'Data Stuck Order hanya tersedia di modul Last Mile '
                '(contoh: Subang Hub = Last Mile). Subang First Mile Hub '
                'termasuk First Mile Hub dan tidak dapat digunakan untuk '
                'Stuck Order. Ganti modul terlebih dahulu untuk '
                'melanjutkan.',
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
      _selectedStatus = null;
      _selectedBucket = null;
    });

    try {
      final cookie = await widget.controller.resolveCookie();
      if (cookie.isEmpty) {
        throw const FormatException(
          'Sesi SPX tidak ditemukan. Silakan login ulang terlebih dahulu.',
        );
      }

      final dataset = await _api.fetchDataset(cookie: cookie);
      if (!mounted) return;
      setState(() => _dataset = dataset);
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
      return message.isEmpty ? 'Gagal mengambil data Stuck Order.' : message;
    }
    if (error is HttpException) {
      return 'Gagal terhubung ke server SPX: ${error.message}';
    }
    if (error is SocketException) {
      return 'Tidak ada koneksi internet. Periksa jaringan lalu coba lagi.';
    }
    return 'Gagal mengambil data Stuck Order: $error';
  }

  List<StuckOrder> _priorityRows(StuckOrderDataset dataset) {
    final active = widget.controller.activeModule;
    return dataset.priorityOrdersFor(
      stationId: active?.stationId,
      stationName: active?.name,
    );
  }

  List<StuckOrder> _filtered(List<StuckOrder> rows) {
    final query = _query.trim().toLowerCase();
    final tokens = query
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();

    return rows
        .where((order) {
          if (_selectedStatus != null &&
              order.latestStatus.trim() != _selectedStatus) {
            return false;
          }
          if (_selectedBucket != null &&
              order.timeStuckBucket != _selectedBucket) {
            return false;
          }
          if (tokens.isEmpty) return true;
          final haystack = order.searchText;
          return tokens.every((token) => haystack.contains(token));
        })
        .toList(growable: false);
  }

  Color _statusColor(String status) {
    final clean = status.trim();
    if (clean.equalsIgnoreCase('Delivering')) return _greenColor;
    if (clean.toLowerCase().contains('return')) return _orangeColor;
    if (clean == 'LMHub_Received') return _redColor;
    if (clean.toLowerCase().contains('soc')) return _amberColor;
    if (clean.isEmpty || clean == '-') return const Color(0xFF94A3B8);
    return _blueColor;
  }

  Color _timeStuckColor(StuckOrder order, Color heading, Color muted) {
    final bucket = order.timeStuckBucket;
    if (bucket == '> 2 Hari') return _redColor;
    if (bucket.endsWith('hari')) return _orangeColor;
    if (bucket == '-') return muted;
    return heading;
  }

  int _bucketSortKey(String bucket) {
    if (bucket == '-') return 1 << 30;
    if (bucket == '> 2 Hari') return 49;
    final first = bucket.split(' ').first;
    final value = int.tryParse(first) ?? 999;
    if (bucket.endsWith('hari')) return value * 24;
    return value;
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
                ? _redColor.withValues(alpha: 0.35)
                : borderColor,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Stuck Order',
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: heading,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '· Backlog',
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
                  message: 'Muat ulang data Stuck Order',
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
              const Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 13, color: _redColor),
                  SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      'Modul ini bukan modul Last Mile. Data Stuck Order '
                      'hanya tersedia di modul Last Mile (contoh: Subang '
                      'Hub = Last Mile).',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 9.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: _redColor,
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
        heading: heading,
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

    final priority = _priorityRows(dataset);
    final scopeRows = _scope == _StuckScope.priority
        ? priority
        : StuckOrderDataset.sortedPriority(dataset.orders);
    final filtered = _filtered(scopeRows);
    final statusCounts = StuckOrderDataset.statusCounts(scopeRows);
    final bucketCounts = <String, int>{};
    for (final row in scopeRows) {
      bucketCounts[row.timeStuckBucket] =
          (bucketCounts[row.timeStuckBucket] ?? 0) + 1;
    }
    final buckets = bucketCounts.keys.toList()
      ..sort((a, b) => _bucketSortKey(a).compareTo(_bucketSortKey(b)));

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
                    priority: priority,
                    isDark: isDark,
                    theme: theme,
                    muted: muted,
                    heading: heading,
                    accent: accent,
                  ),
                  const SizedBox(height: 12),
                  _buildScopeChips(
                    priorityCount: priority.length,
                    allCount: dataset.total,
                    isDark: isDark,
                    muted: muted,
                    accent: accent,
                  ),
                  const SizedBox(height: 8),
                  _buildSearchField(
                    isDark: isDark,
                    muted: muted,
                    heading: heading,
                    accent: accent,
                  ),
                  const SizedBox(height: 8),
                  _buildChipRow(
                    items: [
                      _ChipItem(
                        label: 'Semua Status',
                        selected: _selectedStatus == null,
                        onTap: () => setState(() => _selectedStatus = null),
                      ),
                      for (final entry in statusCounts.entries)
                        _ChipItem(
                          label: '${entry.key} (${entry.value})',
                          selected: _selectedStatus == entry.key,
                          onTap: () =>
                              setState(() => _selectedStatus = entry.key),
                        ),
                    ],
                    isDark: isDark,
                    muted: muted,
                    accent: accent,
                  ),
                  const SizedBox(height: 6),
                  _buildChipRow(
                    items: [
                      _ChipItem(
                        label: 'Semua Waktu',
                        selected: _selectedBucket == null,
                        onTap: () => setState(() => _selectedBucket = null),
                      ),
                      for (final bucket in buckets)
                        _ChipItem(
                          label: '$bucket (${bucketCounts[bucket]})',
                          selected: _selectedBucket == bucket,
                          onTap: () => setState(() => _selectedBucket = bucket),
                        ),
                    ],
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
                dataset: dataset,
                priorityCount: priority.length,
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
                    accent: accent,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard({
    required StuckOrderDataset dataset,
    required List<StuckOrder> priority,
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final priorityStatusCounts = StuckOrderDataset.statusCounts(priority);
    final maxPriorityStatus = priorityStatusCounts.values.fold<int>(
      0,
      (max, value) => value > max ? value : max,
    );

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
                child: Icon(
                  Icons.report_gmailerrorred_rounded,
                  size: 20,
                  color: accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backlog Monitoring',
                      style: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: heading,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Ringkasan data backlog & priority monitoring',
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
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.inventory_2_rounded,
                  label: 'Total Backlog',
                  value: '${dataset.total}',
                  color: accent,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.priority_high_rounded,
                  label: 'Priority',
                  value: '${priority.length}',
                  color: _redColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.schedule_rounded,
                  label: '> 2 Hari',
                  value:
                      '${StuckOrderDataset.countBucket(priority, '> 2 Hari')}',
                  color: _orangeColor,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.local_shipping_rounded,
                  label: 'Delivering',
                  value:
                      '${StuckOrderDataset.countStatus(dataset.orders, 'Delivering')}',
                  color: _greenColor,
                ),
              ),
            ],
          ),
          if (priorityStatusCounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Status Priority Monitoring',
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: heading,
              ),
            ),
            const SizedBox(height: 6),
            for (final entry in priorityStatusCounts.entries.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: _statusColor(entry.key),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  entry.key,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'Plus Jakarta Sans',
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    color: heading,
                                  ),
                                ),
                              ),
                              Text(
                                '${entry.value} • '
                                '${priority.isEmpty ? 0 : (entry.value * 100 / priority.length).toStringAsFixed(1)}%',
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 9.5,
                                  color: muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              minHeight: 5,
                              value: maxPriorityStatus == 0
                                  ? 0
                                  : entry.value / maxPriorityStatus,
                              backgroundColor: accent.withValues(alpha: 0.12),
                              valueColor: AlwaysStoppedAnimation<Color>(
                                _statusColor(entry.key),
                              ),
                            ),
                          ),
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

  Widget _buildScopeChips({
    required int priorityCount,
    required int allCount,
    required bool isDark,
    required Color muted,
    required Color accent,
  }) {
    return _buildChipRow(
      items: [
        _ChipItem(
          label: 'Priority ($priorityCount)',
          selected: _scope == _StuckScope.priority,
          onTap: () => setState(() {
            _scope = _StuckScope.priority;
            _selectedStatus = null;
            _selectedBucket = null;
          }),
        ),
        _ChipItem(
          label: 'Semua Backlog ($allCount)',
          selected: _scope == _StuckScope.all,
          onTap: () => setState(() {
            _scope = _StuckScope.all;
            _selectedStatus = null;
            _selectedBucket = null;
          }),
        ),
      ],
      isDark: isDark,
      muted: muted,
      accent: accent,
    );
  }

  Widget _buildChipRow({
    required List<_ChipItem> items,
    required bool isDark,
    required Color muted,
    required Color accent,
  }) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final item in items) ...[
            ChoiceChip(
              selected: item.selected,
              label: Text(
                item.label,
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: item.selected ? accent : muted,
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
                color: item.selected
                    ? accent.withValues(alpha: 0.5)
                    : (isDark
                          ? AppColors.outlineVariantDark
                          : AppColors.outlineVariantLight),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              onSelected: (_) => item.onTap(),
            ),
            const SizedBox(width: 6),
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
        hintText: 'Cari Shipment ID, station, zone, atau status...',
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

  Widget _buildOrderCard(
    StuckOrder order, {
    required bool isDark,
    required ThemeData theme,
    required Color muted,
    required Color heading,
    required Color accent,
  }) {
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final statusText = order.latestStatus.trim().isEmpty
        ? '-'
        : order.latestStatus.trim();
    final stationLine = [
      order.stationName,
      order.zoneName.isNotEmpty ? order.zoneName : order.zoneId,
    ].where((value) => value.trim().isNotEmpty).join(' · ');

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
                        order.shipmentId.isEmpty ? '-' : order.shipmentId,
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
                    _StuckStatusChip(
                      text: statusText,
                      color: _statusColor(statusText),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                if (stationLine.isNotEmpty)
                  _InfoLine(
                    icon: Icons.dashboard_rounded,
                    text: stationLine,
                    color: heading,
                    muted: muted,
                    maxLines: 1,
                  ),
                if (order.destinationStation.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _InfoLine(
                    icon: Icons.flag_outlined,
                    text: 'Tujuan: ${order.destinationStation.trim()}',
                    color: muted,
                    muted: muted,
                    maxLines: 1,
                  ),
                ],
                if (order.latestUserName.trim().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _InfoLine(
                    icon: Icons.badge_outlined,
                    text: order.latestUserName.trim(),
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
                        label: 'Time Stuck',
                        value: order.timeStuckLabel,
                        muted: muted,
                        heading: heading,
                        valueColor: _timeStuckColor(order, heading, muted),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _MiniInfo(
                        label: 'Inbound Time',
                        value: order.inboundTime.trim().isEmpty
                            ? '-'
                            : order.inboundTime.trim(),
                        muted: muted,
                        heading: heading,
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
                      color: accent,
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

  void _showOrderDetail(StuckOrder order) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;
    final heading = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;
    final accent = isDark ? AppColors.primaryFixedDim : AppColors.primary;
    final statusText = order.latestStatus.trim().isEmpty
        ? '-'
        : order.latestStatus.trim();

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
                                order.shipmentId.isEmpty
                                    ? '-'
                                    : order.shipmentId,
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: heading,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Detail Backlog',
                                style: TextStyle(
                                  fontFamily: 'Plus Jakarta Sans',
                                  fontSize: 11,
                                  color: muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _StuckStatusChip(
                          text: statusText,
                          color: _statusColor(statusText),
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
                            label: 'Time Stuck',
                            value: order.timeStuckLabel,
                            color: _timeStuckColor(order, heading, muted),
                            muted: muted,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _DetailStat(
                            label: 'Latest Operation Time',
                            value: order.latestOperationTime.trim().isEmpty
                                ? '-'
                                : order.latestOperationTime.trim(),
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
                              ClipboardData(text: order.shipmentId),
                            );
                            if (!sheetContext.mounted) return;
                            Navigator.of(sheetContext).pop();
                            if (!mounted) return;
                            ToastBanner.show(
                              context,
                              message: 'Shipment ID disalin.',
                              iconColor: _greenColor,
                            );
                          },
                          icon: const Icon(Icons.copy_rounded, size: 16),
                          label: const Text('Salin Shipment ID'),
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
              ),
            );
          },
        );
      },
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
                'Data Stuck Order belum dimuat',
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
                'Tekan tombol di bawah untuk mengambil data Backlog '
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
                'Mengambil Data Stuck Order',
                style: TextStyle(
                  fontFamily: 'Plus Jakarta Sans',
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: heading,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                'Mengunduh data backlog dari server SPX...',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  color: muted,
                ),
              ),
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
                  color: _redColor.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.cloud_off_rounded,
                  size: 26,
                  color: _redColor,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Gagal memuat data Stuck Order',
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

  Widget _buildEmptyFiltered({
    required Color muted,
    required Color heading,
    required StuckOrderDataset dataset,
    required int priorityCount,
  }) {
    final noDataAtAll = dataset.total == 0;
    final noPriority =
        !noDataAtAll && _scope == _StuckScope.priority && priorityCount == 0;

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
                ? 'Tidak ada data Backlog'
                : noPriority
                ? 'Tidak ada Priority Monitoring'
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
                ? 'Saat ini tidak ada data Backlog pada modul aktif. '
                      'Coba muat ulang beberapa saat lagi.'
                : noPriority
                ? 'Tidak ada order tertahan untuk station aktif selain '
                      'status Delivering. Pilih Semua Backlog untuk '
                      'melihat seluruh data.'
                : 'Coba ubah kata kunci atau filter status/Time Stuck.',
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

  String _formatTime(DateTime date) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }
}

extension on String {
  bool equalsIgnoreCase(String other) =>
      trim().toLowerCase() == other.trim().toLowerCase();
}

class _ChipItem {
  const _ChipItem({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: color),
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
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'Plus Jakarta Sans',
                    fontSize: 9,
                    fontWeight: FontWeight.w600,
                    color: isDark
                        ? AppColors.onSurfaceVariantDark
                        : AppColors.onSurfaceVariantLight,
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

class _StuckStatusChip extends StatelessWidget {
  const _StuckStatusChip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        text.isEmpty ? '-' : text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontFamily: 'Plus Jakarta Sans',
          fontSize: 9,
          fontWeight: FontWeight.w700,
          color: color,
        ),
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
        Icon(icon, size: 14, color: muted),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: color,
              height: 1.3,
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
    this.valueColor,
  });

  final String label;
  final String value;
  final Color muted;
  final Color heading;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.surfaceContainerHighDark
            : AppColors.surfaceContainerHighLight,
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
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: valueColor ?? heading,
              fontFeatures: const [FontFeature.tabularFigures()],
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
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isDark
            ? AppColors.surfaceContainerHighDark
            : AppColors.surfaceContainerHighLight,
        borderRadius: BorderRadius.circular(8),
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
              fontSize: 9,
              color: muted,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'Plus Jakarta Sans',
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: color,
              height: 1.3,
            ),
          ),
        ],
      ),
    );
  }
}
