import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

/// Avatar yang otomatis mengambil foto profil berdasarkan email.
///
/// Menggunakan Gravatar (https://gravatar.com), layanan standar foto profil
/// berbasis email. Jika email belum terhubung ke Gravatar, avatar akan
/// memakai [fallbackImage] atau [fallbackChild].
class EmailAvatar extends StatelessWidget {
  const EmailAvatar({
    super.key,
    required this.email,
    required this.radius,
    this.fallbackImage,
    this.fallbackChild,
    this.backgroundColor = Colors.transparent,
  });

  final String? email;
  final double radius;
  final ImageProvider? fallbackImage;
  final Widget? fallbackChild;
  final Color backgroundColor;

  Widget _fallback() {
    return CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor,
      backgroundImage: fallbackImage,
      child: fallbackImage == null ? fallbackChild : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final normalized = email?.trim().toLowerCase();
    if (normalized == null || normalized.isEmpty) return _fallback();

    // Gravatar memakai MD5 dari email (huruf kecil, tanpa spasi).
    final digest = md5.convert(utf8.encode(normalized)).toString();
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final pixels = (radius * 2 * pixelRatio).round().clamp(48, 512);
    // d=404 membuat Gravatar mengembalikan 404 bila belum ada foto, sehingga
    // kita bisa menampilkan avatar cadangan dengan rapi.
    final url =
        'https://www.gravatar.com/avatar/$digest?s=$pixels&d=404&r=g';

    return ClipOval(
      child: SizedBox(
        width: radius * 2,
        height: radius * 2,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallback(),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : _fallback(),
        ),
      ),
    );
  }
}
