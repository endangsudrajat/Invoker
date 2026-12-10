import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../models/stuck_order.dart';

/// Layanan data untuk menu Stuck Order.
///
/// Alurnya mengikuti halaman Backlog pada dashboard AM_V2:
/// 1. Unduh file XLSX dari `export_backlog_total_v2` (endpoint yang sama
///    dengan `getBacklogData` di api.js/code.gs AM_V2).
/// 2. Parsing header dan baris, lalu hitung Time Stuck dari
///    `Latest Operation Time`.
///
/// Kolom buyer/COD/alamat beserta API enrichment-nya (`getSensitiveDataBatch`)
/// dan API log (`getUnsuccessfulLogs`) tidak dipakai di sini, sesuai
/// kebutuhan menu Stuck Order.
class StuckOrderApiService {
  static final Uri _exportUri = Uri.parse(
    'https://spx.shopee.co.id/mgmt/api/pc/metric/lm/export_backlog_total_v2',
  );

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// Mengunduh dan mem-parsing data Backlog.
  ///
  /// [referenceTime] dipakai sebagai acuan perhitungan Time Stuck; default
  /// adalah waktu saat data diambil.
  Future<StuckOrderDataset> fetchDataset({
    required String cookie,
    DateTime? referenceTime,
  }) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) {
      throw const FormatException('Cookie SPX tidak tersedia');
    }

    final bytes = await _download(_exportUri, trimmedCookie);
    final reference = referenceTime ?? DateTime.now();

    if (_looksLikeJson(bytes)) {
      final fromJson = _parseJsonList(bytes, reference);
      if (fromJson != null) return fromJson;
      throw FormatException(_jsonErrorMessage(bytes));
    }

    return parseWorkbook(bytes, referenceTime: reference);
  }

  /// Mem-parsing isi file XLSX menjadi [StuckOrderDataset].
  ///
  /// Dibuka untuk pengujian; produksi memakai [fetchDataset].
  StuckOrderDataset parseWorkbook(Uint8List bytes, {DateTime? referenceTime}) {
    final reference = referenceTime ?? DateTime.now();
    final excel = Excel.decodeBytes(bytes);
    if (excel.tables.isEmpty) {
      throw const FormatException('File Backlog tidak memiliki sheet');
    }

    final sheet = excel.tables.values.first;
    final matrix = sheet.rows
        .map((row) => row.map(_cellToString).toList(growable: false))
        .toList(growable: false);
    if (matrix.isEmpty) {
      throw const FormatException('Data Backlog kosong');
    }

    final headerIndex = _findHeaderIndex(matrix);
    final headers = _normalizeHeaders(matrix[headerIndex]);
    if (headers.isEmpty) {
      throw const FormatException('Header Backlog tidak ditemukan');
    }

    final dataRows = <List<String>>[];
    for (var i = headerIndex + 1; i < matrix.length; i++) {
      final row = matrix[i];
      if (row.every((cell) => cell.trim().isEmpty)) continue;
      dataRows.add(row);
    }

    return _buildDataset(headers, dataRows, reference);
  }

  StuckOrderDataset? _parseJsonList(Uint8List bytes, DateTime reference) {
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(bytes));
    } catch (_) {
      return null;
    }

    List<dynamic>? list;
    if (decoded is List) {
      list = decoded;
    } else if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (data is Map<String, dynamic> && data['list'] is List) {
        list = data['list'] as List<dynamic>;
      } else if (data is List) {
        list = data;
      }
    }
    if (list == null || list.isEmpty) return null;

    final headers = <String>[];
    final seen = <String>{};
    for (final item in list) {
      if (item is! Map) continue;
      for (final key in item.keys) {
        final header = key.toString();
        if (seen.add(header)) headers.add(header);
      }
    }
    if (headers.isEmpty) return null;

    final rows = <List<String>>[];
    for (final item in list) {
      if (item is! Map) continue;
      rows.add([
        for (final header in headers) _jsonValueToString(item[header]),
      ]);
    }

    return _buildDataset(_normalizeHeaders(headers), rows, reference);
  }

  StuckOrderDataset _buildDataset(
    List<String> headers,
    List<List<String>> rows,
    DateTime reference,
  ) {
    final shipmentIdx = _findShipmentColumn(headers);
    final statusIdx = _findColumn(headers, const [
      'latest status',
      'status',
    ], contains: 'status');
    final destIdx = _findColumn(headers, const [
      'destination station',
      'destination',
    ], contains: 'destination');
    final latestOpIdx = _findColumn(headers, const [
      'latest operation time',
      'latest op time',
    ], contains: 'latest operation');

    final orders = <StuckOrder>[];
    for (final row in rows) {
      String valueAt(int index) {
        if (index < 0 || index >= row.length) return '';
        return row[index].trim();
      }

      final values = <String, String>{};
      for (var i = 0; i < headers.length; i++) {
        final header = headers[i];
        if (StuckOrder.isExcludedHeader(header)) continue;
        values[header] = valueAt(i);
      }

      final latestOperationTime = valueAt(latestOpIdx);
      orders.add(
        StuckOrder(
          shipmentId: valueAt(shipmentIdx >= 0 ? shipmentIdx : 0),
          latestStatus: valueAt(statusIdx),
          destinationStation: valueAt(destIdx),
          latestOperationTime: latestOperationTime,
          timeStuckHours: StuckOrder.hoursStuckSince(
            latestOperationTime,
            reference,
          ),
          values: Map.unmodifiable(values),
        ),
      );
    }

    return StuckOrderDataset(orders: orders, updatedAt: reference);
  }

  int _findHeaderIndex(List<List<String>> matrix) {
    bool isShipmentHeader(String cell) {
      final normalized = _normalize(cell);
      return normalized == 'shipment id' ||
          normalized.contains('shipment') ||
          normalized.contains('waybill') ||
          normalized.contains('order sn') ||
          normalized.contains('tracking');
    }

    for (var i = 0; i < matrix.length; i++) {
      if (matrix[i].any(isShipmentHeader)) return i;
    }

    for (var i = 0; i < matrix.length; i++) {
      final nonEmpty = matrix[i].where((cell) => cell.trim().isNotEmpty).length;
      if (nonEmpty >= 2) return i;
    }

    return 0;
  }

  int _findShipmentColumn(List<String> headers) {
    final exact = _findColumn(headers, const [
      'shipment id',
      'waybill',
      'order sn',
      'tracking number',
      'tracking id',
      'spx tn',
    ]);
    if (exact >= 0) return exact;

    for (var i = 0; i < headers.length; i++) {
      final normalized = _normalize(headers[i]);
      if (normalized.contains('shipment') ||
          normalized.contains('waybill') ||
          normalized.contains('order sn') ||
          normalized.contains('tracking')) {
        return i;
      }
    }
    return -1;
  }

  int _findColumn(
    List<String> headers,
    List<String> candidates, {
    String? contains,
  }) {
    for (var i = 0; i < headers.length; i++) {
      if (candidates.contains(_normalize(headers[i]))) return i;
    }
    if (contains != null) {
      for (var i = 0; i < headers.length; i++) {
        if (_normalize(headers[i]).contains(contains)) return i;
      }
    }
    return -1;
  }

  String _normalize(String header) =>
      header.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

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
      if (data.isEmpty) {
        throw const FormatException('File Backlog kosong');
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
      return byte == 0x7B || byte == 0x5B; // '{' atau '['
    }
    return false;
  }

  String _jsonErrorMessage(Uint8List data) {
    try {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is Map<String, dynamic>) {
        final message = decoded['message'] ?? decoded['msg'];
        if (message != null && message.toString().trim().isNotEmpty) {
          return 'Gagal mengambil data backlog: $message';
        }
      }
    } catch (_) {
      // Abaikan dan pakai pesan umum.
    }
    return 'Gagal mengambil data backlog dari server SPX';
  }

  String _jsonValueToString(Object? value) {
    if (value == null) return '';
    if (value is num && value == value.roundToDouble()) {
      return value.toInt().toString();
    }
    return value.toString().trim();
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

  String _formatDate(DateTime date) {
    return '${date.year}-${_two(date.month)}-${_two(date.day)}';
  }

  String _formatDateTime(DateTime date) {
    return '${_formatDate(date)} '
        '${_two(date.hour)}:${_two(date.minute)}:${_two(date.second)}';
  }

  String _two(int value) => value.toString().padLeft(2, '0');
}
