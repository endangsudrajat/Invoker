import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/spx_station.dart';
import '../services/module_controller.dart';
import '../theme/app_colors.dart';
import 'toast_banner.dart';

/// Menampilkan daftar modul/station untuk mengganti station aktif.
///
/// Jika [lastMileOnly] true (dipakai dari halaman POH), hanya modul Last
/// Mile yang boleh dipilih: station First Mile Hub, Admin, dan non-Hub
/// diblokir (hardblock). Pesan hardblock singkat tampil di area info
/// posisi filter "Hanya Hub" lama; area itu kosong bila tidak ada
/// kesalahan pilih modul.
Future<bool> showStationPickerSheet(
  BuildContext context, {
  required ModuleController controller,
  bool lastMileOnly = false,
}) async {
  final switched = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        _StationPickerSheet(controller: controller, lastMileOnly: lastMileOnly),
  );
  return switched ?? false;
}

class _StationPickerSheet extends StatefulWidget {
  const _StationPickerSheet({
    required this.controller,
    required this.lastMileOnly,
  });

  final ModuleController controller;
  final bool lastMileOnly;

  @override
  State<_StationPickerSheet> createState() => _StationPickerSheetState();
}

class _StationPickerSheetState extends State<_StationPickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  /// Pesan hardblock yang sedang tampil di area info. Kosong jika tidak
  /// ada kesalahan pilih modul.
  String? _blockedMessage;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<SpxStation> _filtered(List<SpxStation> stations) {
    final query = _query.trim().toLowerCase();
    return stations
        .where((station) {
          if (query.isEmpty) return true;
          if (station.name.toLowerCase().contains(query)) return true;
          if ((station.code ?? '').toLowerCase().contains(query)) return true;
          return '${station.id}'.contains(query);
        })
        .toList(growable: false);
  }

  String _kindLabel(SpxStationModuleKind kind) {
    switch (kind) {
      case SpxStationModuleKind.lastMile:
        return 'LAST MILE';
      case SpxStationModuleKind.firstMileHub:
        return 'FIRST MILE HUB';
      case SpxStationModuleKind.admin:
        return 'ADMIN';
      case SpxStationModuleKind.other:
        return 'NON-HUB';
    }
  }

  Color _kindColor(SpxStationModuleKind kind, Color accent, Color muted) {
    switch (kind) {
      case SpxStationModuleKind.lastMile:
        return accent;
      case SpxStationModuleKind.firstMileHub:
        return const Color(0xFFEF4444);
      case SpxStationModuleKind.admin:
        return const Color(0xFFF59E0B);
      case SpxStationModuleKind.other:
        return muted;
    }
  }

  /// Pesan hardblock singkat yang tampil di area info (posisi chip
  /// "Hanya Hub" lama) bila user memilih modul selain Last Mile.
  String _blockedMessageFor(SpxStation station) {
    switch (station.moduleKind) {
      case SpxStationModuleKind.firstMileHub:
        return 'Modul First Mile Hub tidak dapat dipilih.';
      case SpxStationModuleKind.admin:
        return 'Modul Admin tidak dapat dipilih.';
      case SpxStationModuleKind.lastMile:
        return '';
      case SpxStationModuleKind.other:
        return 'Hanya modul Last Mile yang dapat dipilih.';
    }
  }

  void _handleTap(SpxStation station) {
    if (widget.lastMileOnly && !station.isLastMile) {
      setState(() => _blockedMessage = _blockedMessageFor(station));
      return;
    }
    unawaited(_select(station));
  }

  Future<void> _select(SpxStation station) async {
    if (widget.controller.switchingStationId != null) return;
    if (station.id == widget.controller.activeModule?.stationId) return;

    try {
      await widget.controller.switchStation(station);
      if (!mounted) return;
      ToastBanner.show(
        context,
        message: 'Modul aktif diganti ke ${station.name}.',
        icon: Icons.swap_horiz_rounded,
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ToastBanner.show(
        context,
        message: ModuleController.friendlyError(error),
        icon: Icons.error_outline_rounded,
        iconColor: const Color(0xFFEF4444),
      );
    }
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
    final borderColor = isDark
        ? const Color(0xFF334155)
        : const Color(0xFFE2E8F0);
    final viewInsets = MediaQuery.of(context).viewInsets.bottom;
    final screenHeight = MediaQuery.of(context).size.height;
    final sheetHeight = math.max(
      260.0,
      math.min(screenHeight * 0.82 - viewInsets, screenHeight * 0.92),
    );

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets),
      child: Container(
        height: sheetHeight,
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.surfaceContainerLowestDark
              : AppColors.surfaceContainerLowestLight,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(color: borderColor),
        ),
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (context, _) {
            final stations = _filtered(widget.controller.stations);
            final activeId = widget.controller.activeModule?.stationId;

            return Column(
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
                  padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Pilih Modul Station',
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: heading,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.lastMileOnly
                                  ? 'Pilih modul Last Mile untuk data POH.'
                                  : 'Ganti modul yang sedang aktif.',
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 10.5,
                                color: muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Tutup',
                        icon: Icon(Icons.close_rounded, size: 19, color: muted),
                        onPressed: () => Navigator.of(context).pop(false),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: accent.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.dashboard_rounded, size: 15, color: accent),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            widget.controller.activeModule?.name ??
                                'Belum ada modul aktif',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: heading,
                            ),
                          ),
                        ),
                        if (widget.lastMileOnly &&
                            widget.controller.activeModule != null)
                          _KindBadge(
                            text: _kindLabel(
                              widget.controller.activeModuleKind,
                            ),
                            color: _kindColor(
                              widget.controller.activeModuleKind,
                              accent,
                              muted,
                            ),
                          )
                        else if (!widget.lastMileOnly &&
                            widget.controller.isHubModule)
                          _KindBadge(text: 'HUB', color: accent),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() {
                      _query = value;
                      _blockedMessage = null;
                    }),
                    cursorColor: accent,
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 11.5,
                      color: heading,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Cari nama modul...',
                      hintStyle: TextStyle(
                        fontFamily: 'Plus Jakarta Sans',
                        fontSize: 11,
                        color: muted,
                      ),
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 15,
                        color: muted,
                      ),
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
                              icon: Icon(
                                Icons.clear_rounded,
                                size: 15,
                                color: muted,
                              ),
                              onPressed: () {
                                _searchController.clear();
                                setState(() {
                                  _query = '';
                                  _blockedMessage = null;
                                });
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
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 6,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.lastMileOnly && _blockedMessage != null) ...[
                        const Icon(
                          Icons.block_rounded,
                          size: 15,
                          color: Color(0xFFEF4444),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            _blockedMessage!,
                            style: const TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                              color: Color(0xFFEF4444),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ] else
                        const Spacer(),
                      Text(
                        '${stations.length} modul',
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 10,
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Expanded(
                  child: widget.controller.loading && stations.isEmpty
                      ? Center(
                          child: SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.4,
                              color: accent,
                            ),
                          ),
                        )
                      : stations.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              widget.controller.stations.isEmpty
                                  ? 'Belum ada modul tersimpan. '
                                        'Tekan refresh modul aktif untuk memuat.'
                                  : 'Modul tidak ditemukan.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 11,
                                color: muted,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                          itemCount: stations.length,
                          itemBuilder: (context, index) {
                            final station = stations[index];
                            final isActive = station.id == activeId;
                            final isSwitching =
                                widget.controller.switchingStationId ==
                                station.id;
                            final isBlocked =
                                widget.lastMileOnly && !station.isLastMile;
                            final Widget? badge = widget.lastMileOnly
                                ? _KindBadge(
                                    text: _kindLabel(station.moduleKind),
                                    color: _kindColor(
                                      station.moduleKind,
                                      accent,
                                      muted,
                                    ),
                                  )
                                : station.isHub
                                ? _KindBadge(text: 'HUB', color: accent)
                                : null;

                            return _StationRow(
                              station: station,
                              isActive: isActive,
                              isSwitching: isSwitching,
                              isBlocked: isBlocked,
                              badge: badge,
                              color: isActive
                                  ? accent
                                  : isBlocked
                                  ? muted
                                  : heading,
                              muted: muted,
                              borderColor: borderColor,
                              onTap: isActive
                                  ? null
                                  : () => _handleTap(station),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _StationRow extends StatelessWidget {
  const _StationRow({
    required this.station,
    required this.isActive,
    required this.isSwitching,
    required this.isBlocked,
    required this.badge,
    required this.color,
    required this.muted,
    required this.borderColor,
    required this.onTap,
  });

  final SpxStation station;
  final bool isActive;
  final bool isSwitching;

  /// True jika station ini diblokir (hardblock) pada mode Last Mile.
  final bool isBlocked;
  final Widget? badge;
  final Color color;
  final Color muted;
  final Color borderColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).brightness == Brightness.dark
        ? AppColors.primaryFixedDim
        : AppColors.primary;

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                Icon(
                  Icons.dashboard_rounded,
                  size: 17,
                  color: isActive ? accent : muted,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        station.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Plus Jakarta Sans',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: color,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Text(
                            '${station.id}'
                            '${station.code != null && station.code!.isNotEmpty ? ' · ${station.code}' : ''}',
                            style: TextStyle(
                              fontFamily: 'Plus Jakarta Sans',
                              fontSize: 9,
                              color: muted,
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 6),
                            badge!,
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (isSwitching)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: accent,
                    ),
                  )
                else if (isActive)
                  Text(
                    'Aktif',
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  )
                else if (isBlocked)
                  Icon(Icons.lock_outline_rounded, size: 16, color: muted)
                else
                  Text(
                    'Gunakan',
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
    );
  }
}

class _KindBadge extends StatelessWidget {
  const _KindBadge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'Plus Jakarta Sans',
          fontSize: 7.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
          color: color,
        ),
      ),
    );
  }
}
