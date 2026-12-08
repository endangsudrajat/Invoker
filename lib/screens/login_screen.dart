import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../services/cookie_extractor.dart';

/// Halaman login / ganti akun SPX di dalam WebView aplikasi.
///
/// Alurnya meniru OAuth:
/// buka halaman login FMS → pilih "login by gmail" → pilih akun Google →
/// cookie sesi SPX terbentuk → layar ini menutup sendiri.
///
/// UA Chrome Android tanpa penanda "wv", dipakai agar halaman login Google
/// tidak menolak WebView.
const _chromeUserAgent =
    'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

class LoginScreen extends StatefulWidget {
  const LoginScreen({
    super.key,
    this.autoReturn = true,
    this.addAccount = false,
    this.title,
    this.notice,
  });

  /// Halaman login FMS Shopee, lengkap dengan redirect balik ke SPX.
  static const accountSwitchUrl =
      'https://fms.business.accounts.shopee.co.id/authenticate/login/?client_id=25&next=https%3A%2F%2Fspx.shopee.co.id%2Fapi%2Fadmin%2Fbasicserver%2Fops_tob_login%3Frefer%3Dhttps%3A%2F%2Fspx.shopee.co.id%2F%23%2ForderDetail%2FSPXID064924021029%2Forder_info%3ForiginUrl%3D%25252ForderManagementForFmHub%26module%3Dfm_hubReceiveManagment%26stationType%3DFM_HUB&google_login_redirect=https%3A%2F%2Fspx.shopee.co.id%2Fapi%2Fadmin%2Fbasicserver%2Flogin%2F%3Fredirect%3Dhttps%3A%2F%2Fspx.shopee.co.id%2F%23%2ForderDetail%2FSPXID064924021029%2Forder_info%3ForiginUrl%3D%25252ForderManagementForFmHub%26module%3Dfm_hubReceiveManagment%26stationType%3DFM_HUB';

  final bool autoReturn;

  /// True saat user sedang menambahkan akun baru.
  final bool addAccount;

  /// Judul custom, misalnya "Perbarui Login".
  final String? title;

  /// Pesan bantuan yang ditampilkan di atas WebView.
  final String? notice;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  InAppWebViewController? _web;
  Timer? _poll;
  double _progress = 0;
  bool _checking = false;
  bool _success = false;
  bool _autoReturned = false;
  bool _ready = false;

  /// Token akun saat layar dibuka, supaya auto-return hanya terjadi
  /// kalau user benar-benar login / pindah akun.
  String _initialToken = '';
  bool _initialLoggedIn = false;
  bool _sawGooglePage = false;
  bool _sawSpxAfterGoogle = false;

  /// WebView hanya tersedia di Android, iOS, macOS, dan Windows.
  bool get _isSupported {
    if (kIsWeb) return false;
    return Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.isWindows;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _init());
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _checkSession());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    if (!_isSupported) return;
    final cookie = await CookieExtractor.read();
    if (!mounted) return;
    setState(() {
      _initialToken = CookieExtractor.sessionToken(cookie);
      _initialLoggedIn = CookieExtractor.hasSession(cookie);
      _ready = true;
    });
    await _checkSession();
  }

  Future<void> _checkSession() async {
    if (!_isSupported || !_ready || _checking || _success) return;
    _checking = true;

    final cookie = await CookieExtractor.read();
    if (!mounted) {
      _checking = false;
      return;
    }

    final token = CookieExtractor.sessionToken(cookie);
    final loggedIn = CookieExtractor.hasSession(cookie);
    final accountChanged = token.isNotEmpty && token != _initialToken;
    final loginCompleted =
        accountChanged || !_initialLoggedIn || _sawSpxAfterGoogle;

    setState(() => _checking = false);

    if (loggedIn && loginCompleted && widget.autoReturn && !_autoReturned) {
      _autoReturned = true;
      _success = true;
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final latestCookie = await CookieExtractor.read();
      if (!mounted) return;
      Navigator.of(context)
          .pop(latestCookie.isNotEmpty ? latestCookie : cookie);
    }
  }

  void _trackNavigation(String? url) {
    final value = url ?? '';
    if (value.contains('accounts.google.com')) {
      _sawGooglePage = true;
    }
    if (_sawGooglePage &&
        value.contains('spx.shopee.co.id') &&
        !value.contains('fms.business.accounts.shopee.co.id')) {
      _sawSpxAfterGoogle = true;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final web = _web;
        if (web != null && await web.canGoBack()) {
          await web.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        appBar: AppBar(
          backgroundColor: const Color(0xFF1E293B),
          foregroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            tooltip: 'Batal',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
          title: Text(
            widget.title ??
                (widget.addAccount ? 'Tambah Akun SPX' : 'Login SPX'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
          ),
          actions: [
            if (_isSupported)
              IconButton(
                tooltip: 'Cek sesi',
                onPressed: _checking ? null : _checkSession,
                icon: _checking
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFF10B981),
                        ),
                      )
                    : const Icon(Icons.refresh),
              ),
          ],
        ),
        body: _isSupported ? _buildWebView() : _buildUnsupported(),
      ),
    );
  }

  Widget _buildUnsupported() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.desktop_access_disabled,
              color: Color(0xFF94A3B8),
              size: 48,
            ),
            SizedBox(height: 14),
            Text(
              'Login SPX hanya tersedia di Android, iOS, macOS, dan Windows.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFFE2E8F0), fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotice() {
    final text =
        widget.notice ??
        'Masuk dengan akun SPX lain. Akun yang sudah tersimpan tidak akan terhapus.';
    return Container(
      width: double.infinity,
      color: const Color(0xFF1E293B),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            widget.addAccount
                ? Icons.person_add_alt_1_rounded
                : Icons.info_outline_rounded,
            color: const Color(0xFF10B981),
            size: 16,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFFCBD5E1),
                fontSize: 11.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebView() {
    return Column(
      children: [
        if (widget.addAccount || widget.notice != null) _buildNotice(),
        if (_progress > 0 && _progress < 1)
          LinearProgressIndicator(
            value: _progress,
            minHeight: 2,
            color: const Color(0xFF10B981),
            backgroundColor: const Color(0xFF334155),
          ),
        Expanded(
          child: InAppWebView(
            initialUrlRequest: URLRequest(
              url: WebUri(LoginScreen.accountSwitchUrl),
            ),
            initialSettings: InAppWebViewSettings(
              javaScriptEnabled: true,
              domStorageEnabled: true,
              thirdPartyCookiesEnabled: true,
              sharedCookiesEnabled: true,
              useHybridComposition: true,
              supportMultipleWindows: false,
              mediaPlaybackRequiresUserGesture: true,
              transparentBackground: false,
              userAgent: _chromeUserAgent,
            ),
            onWebViewCreated: (controller) => _web = controller,
            onLoadStart: (controller, url) {
              _trackNavigation(url?.toString());
              if (!mounted) return;
              setState(() => _progress = 0);
            },
            onLoadStop: (controller, url) async {
              _trackNavigation(url?.toString());
              if (!mounted) return;
              setState(() => _progress = 1);
              await _checkSession();
            },
            onProgressChanged: (controller, progress) {
              if (!mounted) return;
              setState(() => _progress = progress / 100);
            },
          ),
        ),
      ],
    );
  }
}
