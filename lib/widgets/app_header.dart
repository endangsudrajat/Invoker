import 'package:flutter/material.dart';

import '../providers/finance_provider.dart';
import '../services/module_controller.dart';
import '../theme/app_colors.dart';
import '../utils/date_formatter.dart';
import 'account_menu.dart';
import 'email_avatar.dart';

/// Header aplikasi bersama: sapaan, nama akun, toggle tema, dan menu user.
///
/// Dipakai di semua menu agar tampilan Penalty, POH, Stuck Order, Pickup RR,
/// dan STD konsisten.
class AppHeader extends StatelessWidget implements PreferredSizeWidget {
  const AppHeader({
    super.key,
    required this.provider,
    required this.controller,
  });

  final FinanceProvider provider;
  final ModuleController controller;

  @override
  Size get preferredSize => const Size.fromHeight(64);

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

  Widget _buildAvatar(BuildContext context, {required double radius}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final session = controller.session;
    final loggedIn = session != null && session.looksLoggedIn;

    if (loggedIn) {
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([provider, controller]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final isDark = provider.isDarkMode;
        final muted = isDark
            ? AppColors.onSurfaceVariantDark
            : AppColors.onSurfaceVariantLight;
        final session = controller.session;
        final name = session != null && session.looksLoggedIn
            ? session.prettyDisplayName
            : null;

        return AppBar(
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
                name != null && name.isNotEmpty ? 'Halo, $name!' : 'Halo!',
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
              icon: _buildAvatar(context, radius: 16),
              tooltip: 'Profil Pengguna',
              onPressed: () => showAccountMenu(
                context,
                provider: provider,
                controller: controller,
              ),
            ),
            const SizedBox(width: 8),
          ],
        );
      },
    );
  }
}
