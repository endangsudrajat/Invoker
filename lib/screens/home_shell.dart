import 'package:flutter/material.dart';

import '../providers/finance_provider.dart';
import '../services/module_controller.dart';
import '../theme/app_colors.dart';
import '../widgets/app_header.dart';
import 'poh_screen.dart';
import 'stuck_order_screen.dart';
import 'statistics_screen.dart';

/// Kerangka utama aplikasi dengan navigasi bawah 5 halaman.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.provider});

  final FinanceProvider provider;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;
  late final ModuleController _moduleController;

  @override
  void initState() {
    super.initState();
    _moduleController = ModuleController();
    _moduleController.load();
  }

  @override
  void dispose() {
    _moduleController.dispose();
    super.dispose();
  }

  static const _destinations = <_HomeDestination>[
    _HomeDestination(
      label: 'Penalty',
      icon: Icons.gavel_outlined,
      selectedIcon: Icons.gavel_rounded,
      subtitle: 'Penalty Point Courier',
    ),
    _HomeDestination(
      label: 'Stuck Order',
      icon: Icons.report_gmailerrorred_outlined,
      selectedIcon: Icons.report_gmailerrorred_rounded,
      subtitle: 'Daftar order yang tertahan',
    ),
    _HomeDestination(
      label: 'POH',
      icon: Icons.inventory_2_outlined,
      selectedIcon: Icons.inventory_2_rounded,
      subtitle: 'Pusat Operasional Hub',
    ),
    _HomeDestination(
      label: 'Pickup RR',
      icon: Icons.local_shipping_outlined,
      selectedIcon: Icons.local_shipping_rounded,
      subtitle: 'Pickup Return Request',
    ),
    _HomeDestination(
      label: 'STD',
      icon: Icons.receipt_long_outlined,
      selectedIcon: Icons.receipt_long_rounded,
      subtitle: 'Standard Delivery',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final navBackground = isDark
        ? AppColors.surfaceDark
        : AppColors.surfaceContainerLowestLight;
    final navBorder = isDark
        ? const Color(0xFF1E293B)
        : const Color(0xFFE2E8F0);
    final navSelected = isDark ? AppColors.primaryFixedDim : AppColors.primary;

    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: [
          StatisticsScreen(
            provider: widget.provider,
            controller: _moduleController,
          ),
          StuckOrderScreen(
            provider: widget.provider,
            controller: _moduleController,
          ),
          PohScreen(provider: widget.provider, controller: _moduleController),
          for (final destination in _destinations.skip(3))
            _ModulePlaceholderScreen(
              title: destination.label,
              subtitle: destination.subtitle,
              icon: destination.selectedIcon,
              provider: widget.provider,
              controller: _moduleController,
            ),
        ],
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: navBackground,
          border: Border(top: BorderSide(color: navBorder)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.06),
              blurRadius: 12,
              offset: const Offset(0, -3),
            ),
          ],
        ),
        child: NavigationBarTheme(
          data: NavigationBarThemeData(
            height: 70,
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            indicatorColor: Colors.transparent,
            labelTextStyle: WidgetStateProperty.resolveWith((states) {
              final selected = states.contains(WidgetState.selected);
              return TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected
                    ? navSelected
                    : (isDark
                          ? AppColors.onSurfaceVariantDark
                          : AppColors.onSurfaceVariantLight),
              );
            }),
            iconTheme: WidgetStateProperty.resolveWith((states) {
              final selected = states.contains(WidgetState.selected);
              return IconThemeData(
                size: 23,
                color: selected
                    ? navSelected
                    : (isDark
                          ? AppColors.onSurfaceVariantDark
                          : AppColors.onSurfaceVariantLight),
              );
            }),
          ),
          child: NavigationBar(
            selectedIndex: _selectedIndex,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: (index) {
              setState(() => _selectedIndex = index);
            },
            destinations: [
              for (final destination in _destinations)
                NavigationDestination(
                  icon: Icon(destination.icon),
                  selectedIcon: Icon(destination.selectedIcon),
                  label: destination.label,
                  tooltip: destination.subtitle,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HomeDestination {
  const _HomeDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.subtitle,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final String subtitle;
}

/// Halaman sementara untuk modul yang belum memiliki konten.
class _ModulePlaceholderScreen extends StatelessWidget {
  const _ModulePlaceholderScreen({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.provider,
    required this.controller,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final FinanceProvider provider;
  final ModuleController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final muted = isDark
        ? AppColors.onSurfaceVariantDark
        : AppColors.onSurfaceVariantLight;

    return Scaffold(
      appBar: AppHeader(provider: provider, controller: controller),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 88,
                height: 88,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDark
                      ? AppColors.surfaceContainerHighDark
                      : AppColors.surfaceContainerHighLight,
                ),
                child: Icon(
                  icon,
                  size: 42,
                  color: isDark ? AppColors.primaryFixedDim : AppColors.primary,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
              const SizedBox(height: 10),
              Text(
                'Halaman ini siap diisi pada pengembangan berikutnya.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 11,
                  color: muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
