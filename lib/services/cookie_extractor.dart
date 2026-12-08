import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'session_store.dart';

/// Mengambil cookie dari WebView milik aplikasi.
///
/// `CookieManager.getCookies` membaca cookie lewat API native WebView,
/// sehingga cookie `HttpOnly` (yang dipakai SPX untuk sesi) ikut terbaca.
class CookieExtractor {
  static const _urls = <String>[
    'https://shopee.co.id/',
    'https://seller.shopee.co.id/',
    'https://spx.shopee.co.id/',
    'https://spx.shopee.co.id/api/',
    'https://fms.business.accounts.shopee.co.id/',
    'https://login.ssc.shopeemobile.com/',
  ];

  static Future<String> read() async {
    final map = <String, String>{};

    for (final url in _urls) {
      try {
        final cookies = await CookieManager.instance().getCookies(
          url: WebUri(url),
        );
        for (final cookie in cookies) {
          if (cookie.name.isEmpty) continue;
          map[cookie.name] = cookie.value?.toString() ?? '';
        }
      } catch (_) {
        // Abaikan URL yang gagal; lanjut ke URL berikutnya.
      }
    }

    return map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  /// Mengambil semua cookie Shopee/SPX dari browser/WebView.
  ///
  /// Ini setara dengan `chrome.cookies.getAll({ domain })` pada extension
  /// desktop: semua cookie untuk domain Shopee/SPX digabung, dengan cookie
  /// domain SPX diprioritaskan bila namanya sama.
  static Future<String> readAllShopeeCookies() async {
    try {
      final cookies = await CookieManager.instance().getAllCookies();
      final map = <String, String>{};

      void addCookies({required bool spxOnly}) {
        for (final cookie in cookies) {
          if (cookie.name.isEmpty) continue;
          final domain = (cookie.domain ?? '').toLowerCase();
          if (!domain.contains('shopee.co.id')) continue;
          final isSpx = domain.contains('spx.shopee.co.id');
          if (isSpx != spxOnly) continue;
          map[cookie.name] = cookie.value?.toString() ?? '';
        }
      }

      addCookies(spxOnly: false);
      addCookies(spxOnly: true);

      if (map.isNotEmpty) {
        final result = map.entries.map((e) => '${e.key}=${e.value}').join('; ');
        if (hasSession(result)) return result;
      }
    } catch (_) {
      // Fallback ke pembacaan per URL di bawah.
    }

    return read();
  }

  static bool hasSession(String cookie) => SessionStore.looksLoggedIn(cookie);

  /// Menulis cookie sesi ke penyimpanan cookie WebView/browser.
  ///
  /// Dipakai saat browser/WebView belum mempunyai session cookie, misalnya
  /// setelah login cepat dari akun tersimpan. Domain `.shopee.co.id` dipakai
  /// agar cookie terbaca juga untuk layanan SPX/FMS.
  static Future<void> syncCookie(String cookie) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) return;

    final url = WebUri('https://spx.shopee.co.id/');
    for (final part in trimmedCookie.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;

      final name = part.substring(0, eq).trim();
      final value = part.substring(eq + 1).trim();
      if (name.isEmpty || value.isEmpty) continue;

      try {
        await CookieManager.instance().setCookie(
          url: url,
          name: name,
          value: value,
          domain: '.shopee.co.id',
          path: '/',
        );
      } catch (_) {
        // Abaikan cookie yang ditolak WebView; cookie lain tetap disinkronkan.
      }
    }
  }

  static Future<void> clear() async {
    // Hanya hapus cookie Shopee/SPX agar daftar akun Google di WebView tetap tersimpan.
    for (final url in _urls) {
      try {
        await CookieManager.instance().deleteCookies(url: WebUri(url));
      } catch (_) {
        // Abaikan jika WebView belum siap.
      }
      try {
        await CookieManager.instance().deleteCookies(
          url: WebUri(url),
          domain: '.shopee.co.id',
        );
      } catch (_) {
        // Abaikan jika WebView belum siap.
      }
    }
  }

  /// Hapus SEMUA cookie WebView (termasuk Google) dan local storage.
  ///
  /// Dipakai sebelum menambah akun atau login ulang supaya WebView tidak
  /// otomatis memakai sesi Google/SPX yang sudah ada. Dengan begitu user
  /// benar-benar diminta memasukkan email dan password lagi.
  static Future<void> clearAll() async {
    try {
      await CookieManager.instance().deleteAllCookies();
    } catch (_) {
      // Abaikan jika WebView belum siap.
    }
    try {
      await WebStorageManager.instance().deleteAllData();
    } catch (_) {
      // Web storage tidak tersedia di semua platform.
    }
  }

  /// Fingerprint sesi SPX untuk mendeteksi login/pergantian sesi.
  ///
  /// Sengaja memakai gabungan beberapa cookie sesi, bukan hanya `spx_uk`:
  /// login ulang akun yang sama dapat mempertahankan `spx_uk`, tetapi
  /// cookie sesi lain seperti `fms_user_skey` biasanya berubah.
  static String sessionToken(String cookie) {
    const keys = <String>[
      'spx_uk',
      'spx_uid',
      'fms_user_skey',
      'spx_tss_user_info',
      'sessionid',
      'SPC_U',
      'SPC_EC',
      'SPC_ST',
    ];
    final values = <String, String>{};

    for (final part in cookie.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      final name = part.substring(0, eq).trim();
      if (!keys.contains(name)) continue;
      final value = part.substring(eq + 1).trim();
      if (value.isNotEmpty) values[name] = value;
    }

    return keys
        .where(values.containsKey)
        .map((key) => '$key=${values[key]}')
        .join('|');
  }
}
