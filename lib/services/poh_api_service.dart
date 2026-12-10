import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../models/poh_order.dart';

/// Layanan data untuk menu POH (Delivery On-Hold).
///
/// Alurnya mengikuti halaman "Delivery On-Hold Details" pada dashboard AM_V2:
/// 1. Unduh file XLSX dari `export_delivery_onhold_v2`.
/// 2. Susun ulang kolom relatif terhadap `SPX TN`.
/// 3. Ambil status validasi tiap order lewat `recipient_info`.
/// 4. Urutkan Validation Failed di atas, lalu Passed, lalu No Record.
class PohApiService {
  static final Uri _exportUri = Uri.parse(
    'https://spx.shopee.co.id/mgmt/api/pc/metric/lm/export_delivery_onhold_v2',
  );

  static final Uri _recipientInfoUri = Uri.parse(
    'https://spx.shopee.co.id/api/fleet_order/order/detail/recipient_info',
  );

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const _maxValidationConcurrency = 6;

  static const _reasonHeaders = <String>[
    'on-hold reason',
    'on hold reason',
    'onhold reason',
    'reason',
  ];

  static const _driverHeaders = <String>['driver name', 'drivername', 'driver'];

  /// Mengunduh dan mem-parsing data Delivery On-Hold.
  Future<PohDataset> fetchDataset({required String cookie}) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) {
      throw const FormatException('Cookie SPX tidak tersedia');
    }

    final bytes = await _download(_exportUri, trimmedCookie);
    return parseWorkbook(bytes);
  }

  /// Mengambil status validasi untuk sekumpulan SPX TN.
  ///
  /// [onProgress] dipanggil setiap batch selesai agar UI bisa menampilkan
  /// progres "Memvalidasi x/y order".
  Future<Map<String, PohValidation>> fetchValidations({
    required String cookie,
    required List<String> shipmentIds,
    void Function(int completed, int total)? onProgress,
  }) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) return const {};

    final uniqueIds = LinkedHashSet<String>.from(
      shipmentIds.map((id) => id.trim()).where((id) => id.isNotEmpty),
    ).toList();
    if (uniqueIds.isEmpty) return const {};

    final results = <String, PohValidation>{};
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    var completed = 0;

    try {
      for (
        var start = 0;
        start < uniqueIds.length;
        start += _maxValidationConcurrency
      ) {
        final end = min(start + _maxValidationConcurrency, uniqueIds.length);
        final chunk = uniqueIds.sublist(start, end);
        final chunkResults = await Future.wait(
          chunk.map((id) => _fetchValidationSafe(client, trimmedCookie, id)),
        );

        for (var i = 0; i < chunk.length; i++) {
          results[chunk[i]] = chunkResults[i];
        }
        completed += chunk.length;
        onProgress?.call(completed, uniqueIds.length);
      }
    } finally {
      client.close(force: true);
    }

    return results;
  }

  Future<PohValidation> _fetchValidationSafe(
    HttpClient client,
    String cookie,
    String shipmentId,
  ) async {
    try {
      return await _fetchValidation(client, cookie, shipmentId);
    } catch (_) {
      return const PohValidation();
    }
  }

  Future<PohValidation> _fetchValidation(
    HttpClient client,
    String cookie,
    String shipmentId,
  ) async {
    final uri = _recipientInfoUri.replace(
      queryParameters: {'shipment_id': shipmentId, 'station_type': '12'},
    );

    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 12));
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/json, text/plain, */*',
    );
    request.headers.set(HttpHeaders.cookieHeader, cookie);
    request.headers.set(HttpHeaders.refererHeader, 'https://spx.shopee.co.id/');
    request.headers.set(HttpHeaders.userAgentHeader, _userAgent);

    final response = await request.close().timeout(const Duration(seconds: 15));
    final body = await utf8
        .decodeStream(response)
        .timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      return const PohValidation();
    }

    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return const PohValidation();

    final retcode = decoded['retcode'];
    if (retcode != 0 && retcode != '0') return const PohValidation();

    final data = decoded['data'];
    if (data is! Map<String, dynamic>) return const PohValidation();

    return _parseRecipientInfo(data);
  }

  PohValidation _parseRecipientInfo(Map<String, dynamic> data) {
    int? remaining;
    final attempts = data['on_hold_attempts_data'];
    if (attempts is Map<String, dynamic>) {
      remaining = _asInt(attempts['remaining_delivery_attempts']);
    }

    String status = '-';
    String time = '-';

    final recipient = data['recipient'];
    if (recipient is Map<String, dynamic>) {
      final onHoldList = recipient['On_Hold'];
      if (onHoldList is List) {
        final today = _wibNow();
        final todayKey = _dateKey(today);

        for (final item in onHoldList) {
          if (item is! Map<String, dynamic>) continue;
          final info = item['validation_info'];
          if (info is! Map<String, dynamic>) continue;

          final rawTime = _asInt(info['validation_time']);
          if (rawTime == null) continue;

          final validationWib = DateTime.fromMillisecondsSinceEpoch(
            rawTime * 1000,
            isUtc: true,
          ).add(const Duration(hours: 7));

          if (_dateKey(validationWib) != todayKey) continue;

          final rawStatus = _asInt(info['validation_status']);
          if (rawStatus == 2) {
            status = 'Validation Passed';
          } else if (rawStatus == 3) {
            status = 'Validation Failed';
          } else {
            status = '-';
          }
          time = _formatWib(validationWib);
          break;
        }
      }
    }

    return PohValidation(
      status: status,
      time: time,
      remainingAttempts: remaining,
    );
  }

  Future<Uint8List> _download(Uri uri, String cookie) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);

    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 20));
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet, '
        'application/json, */*',
      );
      request.headers.set(HttpHeaders.cookieHeader, cookie);
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://spx.shopee.co.id/',
      );
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set('x-requested-with', 'XMLHttpRequest');

      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      final bytes = await response
          .fold<List<int>>(
            <int>[],
            (previous, chunk) => previous..addAll(chunk),
          )
          .timeout(const Duration(seconds: 30));
      final data = Uint8List.fromList(bytes);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'Server SPX mengembalikan HTTP ${response.statusCode}',
          uri: uri,
        );
      }

      final contentType = response.headers.contentType?.mimeType ?? '';
      if (contentType.contains('json') || _looksLikeJson(data)) {
        throw FormatException(_jsonErrorMessage(data));
      }
      if (data.isEmpty) {
        throw const FormatException('File Delivery On-Hold kosong');
      }

      return data;
    } finally {
      client.close(force: true);
    }
  }

  bool _looksLikeJson(Uint8List data) {
    for (final byte in data) {
      if (byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09) {
        continue;
      }
      return byte == 0x7B; // '{'
    }
    return false;
  }

  String _jsonErrorMessage(Uint8List data) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is Map<String, dynamic>) {
        final message = decoded['message'] ?? decoded['msg'];
        if (message != null && message.toString().trim().isNotEmpty) {
          return 'Gagal mengambil data on-hold: $message';
        }
      }
    } catch (_) {
      // Abaikan dan pakai pesan umum.
    }
    return 'Gagal mengambil data on-hold dari server SPX';
  }

  /// Mem-parsing isi file XLSX menjadi [PohDataset].
  ///
  /// Dibuka untuk pengujian; produksi memakai [fetchDataset].
  PohDataset parseWorkbook(Uint8List bytes) {
    final excel = Excel.decodeBytes(bytes);
    if (excel.tables.isEmpty) {
      throw const FormatException('File Delivery On-Hold tidak memiliki sheet');
    }

    final sheet = excel.tables.values.first;

    final matrix = sheet.rows
        .map((row) => row.map(_cellToString).toList(growable: false))
        .toList(growable: false);
    if (matrix.isEmpty) {
      throw const FormatException('Data Delivery On-Hold kosong');
    }

    final headerIndex = _findHeaderIndex(matrix);
    final rawHeaders = matrix[headerIndex];
    final headers = _normalizeHeaders(rawHeaders);
    if (headers.isEmpty) {
      throw const FormatException('Header Delivery On-Hold tidak ditemukan');
    }

    final spxTnIdx = _findColumn(headers, const [
      'spx tn',
      'spx_tn',
      'spx tracking number',
      'tracking number',
      'tracking id',
    ]);
    final reasonIdx = _findColumn(headers, _reasonHeaders);
    final driverIdx = _findColumn(headers, _driverHeaders);

    final orderIndexes = _buildColumnOrder(
      headers.length,
      spxTnIdx,
      reasonIdx,
      driverIdx,
    );
    final orders = <PohOrder>[];
    for (var rowIndex = headerIndex + 1; rowIndex < matrix.length; rowIndex++) {
      final row = matrix[rowIndex];
      if (row.every((cell) => cell.trim().isEmpty)) continue;

      String valueAt(int index) {
        if (index < 0 || index >= row.length) return '';
        return row[index].trim();
      }

      final values = <String, String>{};
      for (final index in orderIndexes) {
        final header = headers[index];
        values[header] = valueAt(index);
      }

      final spxTn = valueAt(spxTnIdx >= 0 ? spxTnIdx : 0);
      final reason = reasonIdx >= 0 ? valueAt(reasonIdx) : '';
      final driverName = driverIdx >= 0 ? valueAt(driverIdx) : '';

      orders.add(
        PohOrder(
          spxTn: spxTn,
          reason: reason,
          driverName: driverName,
          values: Map.unmodifiable(values),
        ),
      );
    }

    orders.sort((a, b) {
      final byReasonRank = _reasonRank(a.reason) - _reasonRank(b.reason);
      if (byReasonRank != 0) return byReasonRank;
      return a.reason.toLowerCase().compareTo(b.reason.toLowerCase());
    });

    return PohDataset(orders: orders, updatedAt: DateTime.now());
  }

  int _findHeaderIndex(List<List<String>> matrix) {
    for (var i = 0; i < matrix.length; i++) {
      final normalized = matrix[i]
          .map((cell) => cell.trim().toLowerCase())
          .toList(growable: false);
      if (normalized.contains('spx tn')) return i;
    }

    for (var i = 0; i < matrix.length; i++) {
      final nonEmpty = matrix[i].where((cell) => cell.trim().isNotEmpty).length;
      if (nonEmpty >= 2) return i;
    }

    return 0;
  }

  List<String> _normalizeHeaders(List<String> rawHeaders) {
    final headers = <String>[];
    final used = <String, int>{};

    for (var i = 0; i < rawHeaders.length; i++) {
      var header = rawHeaders[i].trim();
      if (header.isEmpty) header = 'Col ${i + 1}';

      final count = used.update(
        header,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
      if (count > 1) header = '$header ($count)';
      headers.add(header);
    }

    var lastFilled = headers.length - 1;
    while (lastFilled >= 0 && rawHeaders[lastFilled].trim().isEmpty) {
      lastFilled--;
    }
    if (lastFilled < headers.length - 1) {
      headers.removeRange(lastFilled + 1, headers.length);
    }

    return headers;
  }

  int _findColumn(List<String> headers, List<String> candidates) {
    for (var i = 0; i < headers.length; i++) {
      final normalized = headers[i].trim().toLowerCase().replaceAll(
        RegExp(r'\s+'),
        ' ',
      );
      if (candidates.contains(normalized)) return i;
    }
    return -1;
  }

  /// Memindahkan kolom alasan dan driver tepat setelah `SPX TN`, sama seperti
  /// `rearrangeOnHoldColumns` pada dashboard.
  List<int> _buildColumnOrder(
    int columnCount,
    int spxTnIdx,
    int reasonIdx,
    int driverIdx,
  ) {
    final all = List<int>.generate(columnCount, (index) => index);
    if (spxTnIdx < 0) return all;

    final targets = <int>[
      if (reasonIdx >= 0) reasonIdx,
      if (driverIdx >= 0) driverIdx,
    ];
    if (targets.isEmpty) return all;

    final order = <int>[];
    for (var i = 0; i <= spxTnIdx; i++) {
      if (!targets.contains(i)) order.add(i);
    }
    if (reasonIdx >= 0) order.add(reasonIdx);
    if (driverIdx >= 0) order.add(driverIdx);
    for (var i = spxTnIdx + 1; i < columnCount; i++) {
      if (!targets.contains(i)) order.add(i);
    }

    return order;
  }

  int _reasonRank(String reason) {
    final clean = reason.trim().toLowerCase();
    if (clean == 'recipient reject') return 1;
    if (clean.isEmpty || clean == '-') return 3;
    return 2;
  }

  String _cellToString(Data? cell) {
    final value = cell?.value;
    if (value == null) return '';

    if (value is TextCellValue) {
      return value.value.toString().trim();
    }
    if (value is IntCellValue) {
      return value.value.toString();
    }
    if (value is DoubleCellValue) {
      final number = value.value;
      if (number == number.roundToDouble()) {
        return number.toInt().toString();
      }
      return number.toString();
    }
    if (value is DateCellValue) {
      return _formatDate(DateTime(value.year, value.month, value.day));
    }
    if (value is DateTimeCellValue) {
      return _formatDateTime(value.asDateTimeLocal());
    }
    if (value is TimeCellValue) {
      return value.toString();
    }
    if (value is BoolCellValue) {
      return value.value ? 'TRUE' : 'FALSE';
    }

    return value.toString().trim();
  }

  DateTime _wibNow() {
    return DateTime.now().toUtc().add(const Duration(hours: 7));
  }

  String _dateKey(DateTime date) {
    return '${date.year}-${_two(date.month)}-${_two(date.day)}';
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${_two(date.month)}-${_two(date.day)}';
  }

  String _formatDateTime(DateTime date) {
    return '${_formatDate(date)} '
        '${_two(date.hour)}:${_two(date.minute)}:${_two(date.second)}';
  }

  String _formatWib(DateTime date) => _formatDateTime(date);

  String _two(int value) => value.toString().padLeft(2, '0');

  int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString().trim() ?? '');
  }
}
