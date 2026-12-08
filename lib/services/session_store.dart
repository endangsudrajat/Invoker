import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Sesi SPX yang tersimpan di perangkat.
class Session {
  final String cookie;
  final DateTime savedAt;
  final String source; // webview | manual

  const Session({
    required this.cookie,
    required this.savedAt,
    required this.source,
  });

  int get cookieCount =>
      cookie.split(';').where((part) => part.trim().contains('=')).length;

  bool get looksLoggedIn => SessionStore.looksLoggedIn(cookie);

  String? _cookieValue(String key) {
    for (final part in cookie.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      if (part.substring(0, eq).trim() != key) continue;
      final value = part.substring(eq + 1).trim();
      if (value.isNotEmpty) return value;
    }
    return null;
  }

  /// ID unik akun untuk membedakan antar akun tersimpan.
  String get accountId {
    return _cookieValue('spx_uk') ??
        _cookieValue('spx_uid') ??
        accountName ??
        cookie.hashCode.toString();
  }

  /// Nama akun yang sedang login (cookie `fms_display_name`), kalau ada.
  String? get accountName {
    var value = _cookieValue('fms_display_name');
    if (value == null) return null;
    try {
      value = Uri.decodeComponent(value);
    } catch (_) {
      // Biarkan nilai apa adanya kalau bukan percent-encoding.
    }
    return value;
  }

  /// Nama yang ditampilkan: nama akun SPX, fallback ke ID akun.
  String get displayName => accountName ?? accountId;

  String? _decodedCookieValue(String key) {
    final value = _cookieValue(key);
    if (value == null) return null;
    var decoded = value.trim();
    if (decoded.startsWith('"') && decoded.endsWith('"')) {
      decoded = decoded.substring(1, decoded.length - 1);
    }
    try {
      decoded = Uri.decodeComponent(decoded);
    } catch (_) {
      // Biarkan nilai apa adanya kalau bukan percent-encoding.
    }
    return decoded;
  }

  String? _emailIn(String? value) {
    if (value == null || !value.contains('@')) return null;
    final match = RegExp(
      r'[A-Z0-9._%+\-]+@[A-Z0-9.\-]+\.[A-Z]{2,}',
      caseSensitive: false,
    ).firstMatch(value);
    return match?.group(0);
  }

  /// Email akun kalau ada di cookie. Dipakai agar popup menampilkan
  /// identitas akun secara lengkap, bukan nama pendek yang terpotong.
  String? get accountEmail {
    const emailKeys = <String>[
      'email',
      'user_email',
      'account_email',
      'fms_email',
      'spx_email',
      'login_email',
      'fms_display_name',
      'display_name',
      'username',
      'user_name',
      'fms_user_name',
      'spx_user_name',
    ];

    for (final key in emailKeys) {
      final email = _emailIn(_decodedCookieValue(key));
      if (email != null) return email;
    }

    for (final part in cookie.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      var value = part.substring(eq + 1).trim();
      try {
        value = Uri.decodeComponent(value);
      } catch (_) {
        // Nilai tetap dibaca apa adanya untuk pencarian email.
      }
      final email = _emailIn(value);
      if (email != null) return email;
    }

    return null;
  }

  /// Label akun paling lengkap: email bila tersedia, lalu nama akun.
  String get fullAccountLabel => accountEmail ?? displayName;

  /// Nama tampilan yang rapi dari email/username akun.
  ///
  /// Contoh: `harun.masiku@spxexpress.com` -> `Harun Masiku`,
  /// `endang.sudrajat` -> `Endang Sudrajat`.
  String get prettyDisplayName {
    final raw = accountEmail ?? accountName ?? displayName;
    final local = raw.contains('@') ? raw.split('@').first : raw;
    final parts = local
        .split(RegExp(r'[\s._\-+]+'))
        .where((part) => part.isNotEmpty)
        .map(
          (part) =>
              '${part[0].toUpperCase()}'
              '${part.length > 1 ? part.substring(1).toLowerCase() : ''}',
        )
        .join(' ');
    return parts.isEmpty ? displayName : parts;
  }

  /// True jika [other] merujuk ke akun yang sama.
  bool isSameAccount(Session other) {
    if (accountId == other.accountId) return true;
    final nameA = accountName;
    final nameB = other.accountName;
    return nameA != null && nameB != null && nameA == nameB;
  }

  Map<String, dynamic> toJson() => {
    'cookie': cookie,
    'savedAt': savedAt.millisecondsSinceEpoch,
    'source': source,
  };

  factory Session.fromJson(Map<String, dynamic> json) {
    final millis = (json['savedAt'] as num?)?.toInt() ?? 0;
    return Session(
      cookie: (json['cookie'] as String?) ?? '',
      savedAt: millis == 0
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(millis),
      source: (json['source'] as String?) ?? 'webview',
    );
  }
}

class SessionStore {
  static const _kCookie = 'spx_cookie';
  static const _kSavedAt = 'spx_cookie_saved_at';
  static const _kSource = 'spx_cookie_source';
  static const _kAccounts = 'spx_saved_accounts';

  /// Cookie yang menandakan sesi login Shopee/SPX masih hidup.
  static const sessionKeys = <String>[
    'spx_uk',
    'spx_uid',
    'fms_user_skey',
    'spx_tss_user_info',
    'SPC_EC',
    'SPC_ST',
    'SPC_U',
    'sessionid',
  ];

  static bool looksLoggedIn(String cookie) {
    if (cookie.trim().isEmpty) return false;
    final names = <String>{};
    for (final part in cookie.split(';')) {
      final eq = part.indexOf('=');
      if (eq > 0) names.add(part.substring(0, eq).trim());
    }
    return sessionKeys.any(names.contains);
  }

  Future<Session?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final cookie = prefs.getString(_kCookie) ?? '';
    if (cookie.trim().isEmpty) return null;
    final millis = prefs.getInt(_kSavedAt) ?? 0;
    return Session(
      cookie: cookie,
      savedAt: millis == 0
          ? DateTime.now()
          : DateTime.fromMillisecondsSinceEpoch(millis),
      source: prefs.getString(_kSource) ?? 'webview',
    );
  }

  Future<List<Session>> loadAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kAccounts);
    final list = <Session>[];

    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        for (final item in decoded) {
          if (item is Map<String, dynamic>) {
            final s = Session.fromJson(item);
            if (s.cookie.trim().isNotEmpty) list.add(s);
          }
        }
      } catch (_) {
        // Abaikan jika format tersimpan rusak.
      }
    }

    final active = await load();
    if (active != null && !list.any((a) => _sameAccount(a, active))) {
      list.insert(0, active);
      await _writeAccounts(prefs, list);
    }

    return list;
  }

  Future<Session> save(String cookie, {String source = 'webview'}) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final session = Session(cookie: cookie, savedAt: now, source: source);
    await prefs.setString(_kCookie, cookie);
    await prefs.setInt(_kSavedAt, now.millisecondsSinceEpoch);
    await prefs.setString(_kSource, source);

    final accounts = await loadAccounts();
    accounts.removeWhere((a) => _sameAccount(a, session));
    accounts.insert(0, session);
    await _writeAccounts(prefs, accounts);

    return session;
  }

  Future<Session> switchTo(Session account) async {
    return save(account.cookie, source: account.source);
  }

  Future<void> removeAccount(Session account) async {
    final prefs = await SharedPreferences.getInstance();
    final accounts = await loadAccounts();
    accounts.removeWhere((a) => _sameAccount(a, account));
    await _writeAccounts(prefs, accounts);

    final active = await load();
    if (active != null && _sameAccount(active, account)) {
      await clear();
    }
  }

  bool _sameAccount(Session a, Session b) => a.isSameAccount(b);

  Future<void> _writeAccounts(
    SharedPreferences prefs,
    List<Session> accounts,
  ) async {
    final payload = jsonEncode(accounts.map((e) => e.toJson()).toList());
    await prefs.setString(_kAccounts, payload);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCookie);
    await prefs.remove(_kSavedAt);
    await prefs.remove(_kSource);
  }
}
