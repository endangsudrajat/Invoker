import 'dart:convert';
import 'dart:io';

/// Modul/station yang sedang digunakan akun SPX.
class SpxActiveModule {
  const SpxActiveModule({required this.name, this.stationId, this.stationCode});

  final String name;
  final int? stationId;
  final String? stationCode;
}

/// Satu baris Data Detail Order ID pada Bulky Measurement Status.
class BulkyMeasurementRow {
  const BulkyMeasurementRow({
    required this.date,
    required this.toNumber,
    required this.receiver,
    required this.createTime,
    required this.completeTime,
    required this.operator,
    required this.orderId,
    required this.weight,
    required this.length,
    required this.width,
    required this.height,
    required this.volume,
  });

  final String date;
  final String toNumber;
  final String receiver;
  final String createTime;
  final String completeTime;
  final String operator;
  final String orderId;
  final String weight;
  final String length;
  final String width;
  final String height;
  final String volume;

  bool get needsMeasurement => length == '-' || width == '-' || height == '-';
}

/// Hasil ringkasan Bulky Measurement Status.
class BulkyMeasurementResult {
  const BulkyMeasurementResult({
    required this.rows,
    required this.totalParcelBulky,
    required this.totalUploadToFMS,
    required this.totalUnPackagingBulky,
    required this.successRate,
    required this.successRateValue,
  });

  final List<BulkyMeasurementRow> rows;
  final int totalParcelBulky;
  final int totalUploadToFMS;
  final int totalUnPackagingBulky;
  final String successRate;
  final double successRateValue;
}

class _BulkyBaseRow {
  const _BulkyBaseRow({
    required this.date,
    required this.toNumber,
    required this.receiver,
    required this.createTime,
    required this.completeTime,
    required this.operator,
    required this.orderId,
  });

  final String date;
  final String toNumber;
  final String receiver;
  final String createTime;
  final String completeTime;
  final String operator;
  final String orderId;
}

/// Layanan API SPX yang memakai cookie sesi browser/WebView.
class SpxApiService {
  static final Uri _stationListUri = Uri.parse(
    'https://spx.shopee.co.id/api/admin/basicserver/current_user/station_list/?count=50&status_list=0',
  );

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  static const _allowedPackIds = <int>[0, 2, 1000009];

  /// Mengambil modul aktif dari `current_station_name`.
  ///
  /// Mengembalikan `null` bila API berhasil tetapi tidak ada modul aktif.
  Future<SpxActiveModule?> fetchCurrentModule(String cookie) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) return null;

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);

    try {
      final request = await client
          .getUrl(_stationListUri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/json, text/plain, */*',
      );
      request.headers.set(HttpHeaders.cookieHeader, trimmedCookie);
      request.headers.set(
        HttpHeaders.refererHeader,
        'https://spx.shopee.co.id/',
      );
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);

      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      final body = await utf8
          .decodeStream(response)
          .timeout(const Duration(seconds: 20));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'SPX API mengembalikan HTTP ${response.statusCode}',
          uri: _stationListUri,
        );
      }

      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Format respons SPX API tidak valid');
      }

      final retcode = decoded['retcode'];
      if (retcode != 0 && retcode != '0') {
        throw FormatException(
          'SPX API gagal: ${decoded['message'] ?? retcode}',
        );
      }

      final data = decoded['data'];
      if (data is! Map<String, dynamic>) return null;

      final currentId = data['current_station_id'];
      Map<String, dynamic>? currentStation;
      final stationList = data['station_list'];
      if (currentId != null && stationList is List) {
        for (final station in stationList) {
          if (station is Map<String, dynamic> &&
              station['id']?.toString() == currentId.toString()) {
            currentStation = station;
            break;
          }
        }
      }

      final currentName = (data['current_station_name'] as String?)?.trim();
      final stationName = (currentStation?['station_name'] as String?)?.trim();
      final name = currentName?.isNotEmpty == true ? currentName! : stationName;
      if (name == null || name.isEmpty) return null;

      final stationCode = (currentStation?['station_code'] as String?)?.trim();
      final stationId = currentId is num
          ? currentId.toInt()
          : int.tryParse(currentId?.toString() ?? '');

      return SpxActiveModule(
        name: name,
        stationId: stationId,
        stationCode: stationCode?.isNotEmpty == true ? stationCode : null,
      );
    } finally {
      client.close(force: true);
    }
  }

  /// Mengambil data Bulky Measurement Status untuk satu tanggal.
  ///
  /// Logic mengikuti `getBulkyData` pada extension Invoker:
  /// outbound TO dalam 6 bulan terakhir yang complete pada tanggal terpilih,
  /// filter pack_id, ambil detail order per TO, lalu ambil measurement
  /// manual per Order ID.
  Future<BulkyMeasurementResult> fetchBulkyMeasurement({
    required String cookie,
    required DateTime refDate,
  }) async {
    final trimmedCookie = cookie.trim();
    if (trimmedCookie.isEmpty) {
      throw const FormatException('Cookie SPX tidak tersedia');
    }

    final selected = DateTime(refDate.year, refDate.month, refDate.day);
    final displayDate = _formatIsoDate(selected);
    final ctimeStart = _toUnix(
      DateTime(selected.year, selected.month - 6, selected.day),
    );
    final endOfDay = DateTime(
      selected.year,
      selected.month,
      selected.day,
      23,
      59,
      59,
    );
    final ctimeEnd = _toUnix(endOfDay);
    final completeStart = _toUnix(selected);
    final completeEnd = ctimeEnd;

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);

    try {
      final outboundUri = Uri.parse(
        'https://spx.shopee.co.id/api/in-station/general_to/outbound/search'
        '?pageno=1&count=10000&ctime=$ctimeStart,$ctimeEnd'
        '&complete_time=$completeStart,$completeEnd',
      );
      final json = await _getJson(
        client,
        outboundUri,
        trimmedCookie,
        retries: 4,
      );
      final data = json['data'];
      if (!_isSuccess(json) || data is! Map<String, dynamic>) {
        throw FormatException(
          'API error: ${json['message'] ?? 'Failed to fetch TO outbound search'}',
        );
      }
      final rawList = data['list'];
      if (rawList is! List) {
        throw const FormatException(
          'API error: Failed to fetch TO outbound search',
        );
      }

      final filtered = rawList
          .whereType<Map<String, dynamic>>()
          .where((item) => _allowedPackIds.contains(_toInt(item['pack_id'])))
          .toList();

      final detailResults =
          await _runBatched<Map<String, dynamic>, List<dynamic>>(filtered, 15, (
            item,
          ) async {
            try {
              final toNumber = _str(item['to_number']);
              final uri = Uri.parse(
                'https://spx.shopee.co.id/api/in-station/general_to/detail/search'
                '?to_number=${Uri.encodeQueryComponent(toNumber)}'
                '&pageno=1&count=10000',
              );
              final js = await _getJson(client, uri, trimmedCookie, retries: 3);
              final detailData = js['data'];
              if (detailData is Map<String, dynamic> &&
                  detailData['list'] is List) {
                return detailData['list'] as List;
              }
              return const <dynamic>[];
            } catch (_) {
              return const <dynamic>[];
            }
          });

      final baseRows = <_BulkyBaseRow>[];
      for (var i = 0; i < filtered.length; i++) {
        final item = filtered[i];
        final base = _BulkyBaseRow(
          date: displayDate,
          toNumber: _str(item['to_number']),
          receiver: _str(item['receiver']),
          createTime: _formatEpoch(item['ctime']),
          completeTime: _formatEpoch(item['complete_time']),
          operator: _str(item['operator']).trim(),
          orderId: '',
        );

        final details = detailResults[i];
        if (details.isEmpty) {
          baseRows.add(base);
        } else {
          for (final obj in details) {
            if (obj is Map<String, dynamic>) {
              baseRows.add(
                _BulkyBaseRow(
                  date: base.date,
                  toNumber: base.toNumber,
                  receiver: base.receiver,
                  createTime: base.createTime,
                  completeTime: base.completeTime,
                  operator: base.operator,
                  orderId: _orderIdOf(obj),
                ),
              );
            }
          }
        }
      }

      final measurementResults = await _runBatched<_BulkyBaseRow, List<String>>(
        baseRows,
        20,
        (row) async {
          if (row.orderId.isEmpty) return _emptyMeasurement;
          try {
            final uri = Uri.parse(
              'https://spx.shopee.co.id/api/fleet_order/order/detail/get_measurement_list'
              '?shipment_ids=${Uri.encodeComponent(row.orderId)}',
            );
            final js = await _getJson(client, uri, trimmedCookie, retries: 3);
            return _parseMeasurement(js);
          } catch (_) {
            return _emptyMeasurement;
          }
        },
      );

      final unsortedRows = <BulkyMeasurementRow>[];
      for (var i = 0; i < baseRows.length; i++) {
        final base = baseRows[i];
        final measurement = measurementResults[i];
        unsortedRows.add(
          BulkyMeasurementRow(
            date: base.date,
            toNumber: base.toNumber,
            receiver: base.receiver,
            createTime: base.createTime,
            completeTime: base.completeTime,
            operator: base.operator,
            orderId: base.orderId,
            weight: measurement[0],
            length: measurement[1],
            width: measurement[2],
            height: measurement[3],
            volume: measurement[4],
          ),
        );
      }

      final rows = _sortNeedsMeasurementFirst(unsortedRows);

      final totalParcelBulky = rows.length;
      final totalUploadToFMS = rows
          .where(
            (row) => row.length != '-' && row.width != '-' && row.height != '-',
          )
          .length;
      final totalUnPackagingBulky = rows
          .where((row) => !row.orderId.contains('SPXID'))
          .length;
      final successRateValue = totalParcelBulky > 0
          ? totalUploadToFMS / totalParcelBulky
          : 0.0;
      final successRate = totalParcelBulky > 0
          ? '${(successRateValue * 100).round()}%'
          : '0%';

      return BulkyMeasurementResult(
        rows: rows,
        totalParcelBulky: totalParcelBulky,
        totalUploadToFMS: totalUploadToFMS,
        totalUnPackagingBulky: totalUnPackagingBulky,
        successRate: successRate,
        successRateValue: successRateValue,
      );
    } finally {
      client.close(force: true);
    }
  }

  static const List<String> _emptyMeasurement = ['-', '-', '-', '-', '-'];

  Future<Map<String, dynamic>> _getJson(
    HttpClient client,
    Uri uri,
    String cookie, {
    required int retries,
  }) async {
    Object? lastError;

    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 15));
        request.headers.set(
          HttpHeaders.acceptHeader,
          'application/json, text/plain, */*',
        );
        request.headers.set(HttpHeaders.cookieHeader, cookie);
        request.headers.set(
          HttpHeaders.refererHeader,
          'https://spx.shopee.co.id/',
        );
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);

        final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
        final body = await utf8
            .decodeStream(response)
            .timeout(const Duration(seconds: 20));

        if (response.statusCode >= 500 && attempt < retries) {
          await Future<void>.delayed(
            Duration(milliseconds: 500 * (attempt + 1)),
          );
          continue;
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw HttpException(
            'SPX API mengembalikan HTTP ${response.statusCode}',
            uri: uri,
          );
        }

        final decoded = jsonDecode(body);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
        throw const FormatException('Format respons SPX API tidak valid');
      } catch (error) {
        lastError = error;
        if (attempt >= retries) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }

    throw lastError ?? const FormatException('SPX API gagal');
  }

  Future<List<R>> _runBatched<I, R>(
    List<I> items,
    int concurrency,
    Future<R> Function(I item) fn,
  ) async {
    final results = List<R?>.filled(items.length, null);
    for (var start = 0; start < items.length; start += concurrency) {
      final end = (start + concurrency).clamp(0, items.length);
      final chunk = items.sublist(start, end);
      await Future.wait(
        chunk.asMap().entries.map((entry) async {
          results[start + entry.key] = await fn(entry.value);
        }),
      );
    }
    return results.cast<R>().toList();
  }

  List<String> _parseMeasurement(Map<String, dynamic> js) {
    if (!_isSuccess(js)) return _emptyMeasurement;

    final data = js['data'];
    if (data is! Map<String, dynamic>) return _emptyMeasurement;
    final list = data['list'];
    if (list is! List || list.isEmpty) return _emptyMeasurement;

    final first = list.first;
    if (first is! Map<String, dynamic>) return _emptyMeasurement;
    final infos = first['measure_infos'];
    if (infos is! List || infos.isEmpty) return _emptyMeasurement;

    Map<String, dynamic>? manual;
    for (final info in infos) {
      if (info is Map<String, dynamic> &&
          _str(info['scene_name']).toLowerCase() == 'manual') {
        manual = info;
        break;
      }
    }
    if (manual == null) return _emptyMeasurement;

    final length = _numString(manual['length']);
    final width = _numString(manual['width']);
    final height = _numString(manual['height']);
    final invalidDims = length == '-' || width == '-' || height == '-';
    final weight = invalidDims ? '-' : _numString(manual['weight']);
    final volume = invalidDims ? '-' : _numString(manual['volume']);

    return [weight, length, width, height, volume];
  }

  List<BulkyMeasurementRow> _sortNeedsMeasurementFirst(
    List<BulkyMeasurementRow> rows,
  ) {
    final indexed = rows.asMap().entries.toList()
      ..sort((a, b) {
        final aGroup = a.value.needsMeasurement ? 0 : 1;
        final bGroup = b.value.needsMeasurement ? 0 : 1;
        final byGroup = aGroup.compareTo(bGroup);
        return byGroup != 0 ? byGroup : a.key.compareTo(b.key);
      });
    return indexed.map((e) => e.value).toList();
  }

  bool _isSuccess(Map<String, dynamic> json) {
    final retcode = json['retcode'];
    final code = json['code'];
    return retcode == 0 || retcode == '0' || code == 0 || code == '0';
  }

  String _orderIdOf(Map<String, dynamic> obj) {
    for (final key in const [
      'fleet_order_id',
      'shipment_id',
      'order_id',
      'tracking_number',
      'order_sn',
      'to_item_id',
    ]) {
      final value = _str(obj[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  int _toUnix(DateTime date) => date.millisecondsSinceEpoch ~/ 1000;

  String _formatIsoDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }

  String _formatEpoch(dynamic value) {
    final seconds = value is num
        ? value.toInt()
        : int.tryParse(value?.toString() ?? '');
    if (seconds == null || seconds <= 0) return '-';
    final wib = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).add(const Duration(hours: 7));
    String two(int part) => part.toString().padLeft(2, '0');
    return '${wib.year}-${two(wib.month)}-${two(wib.day)} '
        '${two(wib.hour)}:${two(wib.minute)}:${two(wib.second)}';
  }

  String _numString(dynamic value) {
    if (value == null) return '-';
    if (value is num) {
      if (value == 0) return '-';
      if (value == value.roundToDouble()) return value.toInt().toString();
      return value.toString();
    }
    final text = value.toString().trim();
    if (text.isEmpty || text == '0' || text == '0.0') return '-';
    return text;
  }

  int? _toInt(dynamic value) {
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '');
  }

  String _str(dynamic value) => value?.toString().trim() ?? '';
}
