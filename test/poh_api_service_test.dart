import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:last_mile/models/poh_order.dart';
import 'package:last_mile/services/poh_api_service.dart';

Uint8List _buildWorkbook() {
  final excel = Excel.createExcel();
  final sheet = excel['Sheet1'];

  // Sengaja tidak berurutan agar pengujian memastikan kolom disusun ulang
  // relatif terhadap SPX TN (seperti dashboard AM_V2).
  sheet.appendRow([
    TextCellValue('SPX TN'),
    TextCellValue('Zone'),
    TextCellValue('On-Hold Reason'),
    TextCellValue('Driver Name'),
    TextCellValue('Order Status'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX-3'),
    TextCellValue('Z1'),
    TextCellValue('Customer Request'),
    TextCellValue('Budi'),
    TextCellValue('Hold'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX-1'),
    TextCellValue('Z2'),
    TextCellValue('Recipient Reject'),
    TextCellValue('Andi'),
    TextCellValue('Hold'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX-2'),
    TextCellValue('Z3'),
    TextCellValue('-'),
    TextCellValue('Citra'),
    TextCellValue('Hold'),
  ]);

  final bytes = excel.save();
  return Uint8List.fromList(bytes!);
}

void main() {
  final service = PohApiService();

  test('parses workbook, reorders columns, and sorts by reason', () {
    final dataset = service.parseWorkbook(_buildWorkbook());

    expect(dataset.orders.length, 3);
    expect(
      dataset.orders.map((order) => order.spxTn),
      ['SPX-1', 'SPX-3', 'SPX-2'],
    );
    expect(
      dataset.orders.first.values.keys.toList(),
      ['SPX TN', 'On-Hold Reason', 'Driver Name', 'Zone', 'Order Status'],
    );
    expect(dataset.orders.first.reason, 'Recipient Reject');
    expect(dataset.orders.first.driverName, 'Andi');
  });

  test('validation sorting puts failed first and builds reminder', () {
    final dataset = service.parseWorkbook(_buildWorkbook());
    final merged = dataset.withValidations({
      'SPX-1': const PohValidation(
        status: 'Validation Passed',
        time: '2026-12-10 08:00:00',
        remainingAttempts: 1,
      ),
      'SPX-2': const PohValidation(
        status: 'Validation Failed',
        time: '2026-12-10 08:05:00',
        remainingAttempts: 0,
      ),
    });

    expect(merged.orders.first.spxTn, 'SPX-2');
    expect(merged.failed, 1);
    expect(merged.passed, 1);
    expect(merged.noRecord, 1);
    expect(merged.buildReminderText(), contains('Validation Failed : 1 Order'));
    expect(merged.buildReminderText(), contains('▸ SPX-2'));
  });
}
