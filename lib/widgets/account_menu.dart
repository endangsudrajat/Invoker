import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../providers/finance_provider.dart';
import '../screens/login_screen.dart';
import '../services/cookie_extractor.dart';
import '../services/module_controller.dart';
import '../services/session_store.dart';
import '../services/spx_api_service.dart';
import 'account_popup.dart';
import 'toast_banner.dart';

/// Popup menu akun untuk header bersama di menu selain Penalty.
///
/// Menampilkan [showAccountPopup] yang sama persis dengan popup profil di
/// Penalty (UI, style, dan fungsi), dengan data sesi/modul dari
/// [ModuleController] serta aksi akun yang meniru StatisticsScreen:
/// login/tambah akun, masuk cepat, perbarui password, hapus akun, logout,
/// ganti tema, refresh modul, dan ganti modul inline.
Future<void> showAccountMenu(
  BuildContext context, {
  required FinanceProvider provider,
  required ModuleController controller,
}) async {
  final sessionStore = SessionStore();
  final savedAccounts = await sessionStore.loadAccounts();

  String? packageVersion;
  try {
    packageVersion = (await PackageInfo.fromPlatform()).version;
  } catch (_) {
    // Versi tetap bisa ditampilkan setelah info paket berhasil dibaca.
  }
  if (!context.mounted) return;

  Future<void> reloadModuleAndName() async {
    await controller.load(remote: true);
    final session = controller.session;
    provider.setSpxAccountName(
      session != null && session.looksLoggedIn
          ? session.prettyDisplayName
          : null,
    );
  }

  Future<void> loginSpx() async {
    final addingAccount = savedAccounts.isNotEmpty;
    if (addingAccount) {
      await CookieExtractor.clearAll();
    } else {
      await CookieExtractor.clear();
    }
    if (!context.mounted) return;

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
    final alreadySaved = savedAccounts.any(
      (account) => account.isSameAccount(newSession),
    );

    await sessionStore.save(cookie, source: 'webview');
    await reloadModuleAndName();
    if (!context.mounted) return;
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

  Future<void> quickLoginAccount(Session account) async {
    await sessionStore.switchTo(account);
    await reloadModuleAndName();
    if (!context.mounted) return;
    ToastBanner.show(
      context,
      message: 'Masuk kembali sebagai ${account.prettyDisplayName}',
      icon: Icons.login,
    );
  }

  Future<void> removeSavedAccount(Session account) async {
    final active = controller.session;
    final wasActive = active != null && account.isSameAccount(active);
    await sessionStore.removeAccount(account);
    if (wasActive) {
      await CookieExtractor.clear();
    }
    await reloadModuleAndName();
  }

  Future<void> confirmRemoveSavedAccount(Session account) async {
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

    await removeSavedAccount(account);
    if (!context.mounted) return;
    ToastBanner.show(
      context,
      message: 'Akun tersimpan dihapus.',
      icon: Icons.delete_outline_rounded,
    );
  }

  Future<void> reauthAccount(Session account) async {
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
    if (!context.mounted) return;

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

    await sessionStore.save(cookie, source: 'webview');
    await reloadModuleAndName();
    if (!context.mounted) return;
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

  Future<void> logoutSpx() async {
    await CookieExtractor.clear();
    await sessionStore.clear();
    provider.setSpxAccountName(null);
    controller.clear();
    await controller.load(remote: false);
    if (!context.mounted) return;
    ToastBanner.show(
      context,
      message: 'Sesi SPX aktif telah dikeluarkan.',
      icon: Icons.logout,
    );
  }

  await showAccountPopup(
    context,
    activeSession: controller.session,
    savedAccounts: savedAccounts,
    stations: controller.stations,
    activeModule: controller.activeModule,
    loadingModule: controller.loading,
    moduleLoadFailed: controller.failed,
    packageVersion: packageVersion,
    onRefreshModule: () async {
      await controller.refresh();
      if (controller.failed) {
        throw const FormatException('Gagal memuat modul aktif');
      }
      return (
        module: controller.activeModule,
        stations: controller.stations,
        session: controller.session,
      );
    },
    onSwitchStation: (station) async {
      await controller.switchStation(station);
      final module =
          controller.activeModule ??
          SpxActiveModule(
            name: station.name,
            stationId: station.id,
            stationCode: station.code,
          );
      return (module: module, stations: controller.stations);
    },
    friendlyError: ModuleController.friendlyError,
    onToggleTheme: () => provider.toggleTheme(),
    onLogin: loginSpx,
    onQuickLogin: quickLoginAccount,
    onReauth: reauthAccount,
    onRemoveAccount: confirmRemoveSavedAccount,
    onLogout: logoutSpx,
  );
}
