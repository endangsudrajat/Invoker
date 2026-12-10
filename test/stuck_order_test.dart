import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:last_mile/models/stuck_order.dart';
import 'package:last_mile/services/stuck_order_api_service.dart';

Uint8List _buildWorkbook() {
  final excel = Excel.createExcel();
  final sheet = excel['Sheet1'];

  sheet.appendRow([
    TextCellValue('Shipment ID'),
    TextCellValue('Station Name'),
    TextCellValue('Zone Name'),
    TextCellValue('Latest Status'),
    TextCellValue('Destination Station'),
    TextCellValue('Latest Operation Time'),
    TextCellValue('Inbound Time'),
    TextCellValue('Buyer Name'),
    TextCellValue('Buyer Contact'),
    TextCellValue('Product Name'),
    TextCellValue('COD Ammount'),
    TextCellValue('Buyer Address'),
    TextCellValue('Note'),
    TextCellValue('Manual FU'),
    TextCellValue('Status FU'),
    TextCellValue('Latest User Name'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX1'),
    TextCellValue('Subang Hub'),
    TextCellValue('Subang'),
    TextCellValue('LMHub_Received'),
    TextCellValue('1846'),
    TextCellValue('2026-12-10 06:00:00'),
    TextCellValue('2026-12-10 05:00:00'),
    TextCellValue('RAHASIA NAMA'),
    TextCellValue('0812000000'),
    TextCellValue('Barang Rahasia'),
    TextCellValue('121104'),
    TextCellValue('Alamat Rahasia'),
    TextCellValue('Catatan Rahasia'),
    TextCellValue('Follow Up'),
    TextCellValue('Acceptable'),
    TextCellValue('ANDI'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX2'),
    TextCellValue('Subang Hub'),
    TextCellValue('Subang'),
    TextCellValue('Delivering'),
    TextCellValue('1846'),
    TextCellValue('2026-12-08 12:00:00'),
    TextCellValue('2026-12-08 10:00:00'),
    TextCellValue('RAHASIA 2'),
    TextCellValue('0812000001'),
    TextCellValue('Barang 2'),
    TextCellValue('50000'),
    TextCellValue('Alamat 2'),
    TextCellValue(''),
    TextCellValue(''),
    TextCellValue('-'),
    TextCellValue('BUDI'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX3'),
    TextCellValue('Cikarang Hub'),
    TextCellValue('Cikarang'),
    TextCellValue('LMHub_Received'),
    TextCellValue('9999'),
    TextCellValue('2026-12-07 12:00:00'),
    TextCellValue('2026-12-07 10:00:00'),
    TextCellValue('RAHASIA 3'),
    TextCellValue('0812000002'),
    TextCellValue('Barang 3'),
    TextCellValue('75000'),
    TextCellValue('Alamat 3'),
    TextCellValue(''),
    TextCellValue(''),
    TextCellValue('-'),
    TextCellValue('CITRA'),
  ]);
  sheet.appendRow([
    TextCellValue('SPX4'),
    TextCellValue('Subang Hub'),
    TextCellValue('Subang'),
    TextCellValue('SOC_LHTransported'),
    TextCellValue('Subang Hub'),
    TextCellValue('2026-12-09 11:00:00'),
    TextCellValue('2026-12-09 10:00:00'),
    TextCellValue('RAHASIA 4'),
    TextCellValue('0812000003'),
    TextCellValue('Barang 4'),
    TextCellValue('90000'),
    TextCellValue('Alamat 4'),
    TextCellValue(''),
    TextCellValue(''),
    TextCellValue('-'),
    TextCellValue('DEDI'),
  ]);

  final bytes = excel.save();
  return Uint8List.fromList(bytes!);
}

void main() {
  final service = StuckOrderApiService();
  final reference = DateTime(2026, 12, 10, 12);

  test('parse workbook excludes buyer, COD, address, FU and note', () {
    final dataset = service.parseWorkbook(
      _buildWorkbook(),
      referenceTime: reference,
    );

    expect(dataset.orders, hasLength(4));

    final first = dataset.orders.first;
    expect(first.shipmentId, 'SPX1');
    expect(first.latestStatus, 'LMHub_Received');
    expect(first.destinationStation, '1846');
    for (final header in first.values.keys) {
      expect(StuckOrder.isExcludedHeader(header), isFalse, reason: header);
    }
    final joinedValues = first.values.values.join(' ');
    expect(joinedValues, isNot(contains('RAHASIA')));
    expect(joinedValues, isNot(contains('Barang Rahasia')));
    expect(joinedValues, isNot(contains('Alamat Rahasia')));
    expect(joinedValues, isNot(contains('Catatan Rahasia')));
    expect(joinedValues, isNot(contains('121104')));
  });

  test('priority rows match destination and exclude Delivering', () {
    final dataset = service.parseWorkbook(
      _buildWorkbook(),
      referenceTime: reference,
    );

    final priority = dataset.priorityOrdersFor(
      stationId: 1846,
      stationName: 'Subang Hub',
    );

    // SPX2 Delivering dibuang, SPX3 destinya station lain.
    // LMHub_Received diurutkan paling atas seperti dashboard.
    expect(priority.map((order) => order.shipmentId), ['SPX1', 'SPX4']);
  });

  test('time stuck label and bucket follow Backlog dashboard rules', () {
    final dataset = service.parseWorkbook(
      _buildWorkbook(),
      referenceTime: reference,
    );

    final byId = {for (final order in dataset.orders) order.shipmentId: order};
    expect(byId['SPX1']!.timeStuckLabel, '6 jam');
    expect(byId['SPX1']!.timeStuckBucket, '6 jam');
    expect(byId['SPX2']!.timeStuckLabel, '2 hari');
    expect(byId['SPX4']!.timeStuckBucket, '1 hari');
    expect(byId['SPX3']!.timeStuckBucket, '> 2 Hari');

    expect(
      StuckOrder.parseOperationTime('10/12/2026 06:00:00'),
      DateTime(2026, 12, 10, 6),
    );
  });

  test('status counts sorted by count desc', () {
    final dataset = service.parseWorkbook(
      _buildWorkbook(),
      referenceTime: reference,
    );

    final counts = StuckOrderDataset.statusCounts(dataset.orders);
    expect(counts.keys.first, 'LMHub_Received');
    expect(counts['LMHub_Received'], 2);
    expect(StuckOrderDataset.countStatus(dataset.orders, 'Delivering'), 1);
  });
}
