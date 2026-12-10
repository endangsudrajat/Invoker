import 'package:flutter_test/flutter_test.dart';
import 'package:last_mile/models/penalty_driver.dart';

void main() {
  group('PenaltyDriver.fromJson', () {
    test('parses fields from SPX penalty list response', () {
      final driver = PenaltyDriver.fromJson({
        'driver_id': 802094,
        'driver_name': 'KARYO',
        'driver_function_type': ['Pickup', 'Delivery'],
        'contract_group': 'Freelancer',
        'agency_id': 105,
        'agency_name': 'IPL',
        'station': ['[1846] Subang Hub'],
        'current_penalty_points': 180,
      });

      expect(driver.driverId, 802094);
      expect(driver.driverName, 'KARYO');
      expect(driver.currentPenaltyPoints, 180);
      expect(driver.hasPenalty, isTrue);
      expect(driver.agencyName, 'IPL');
      expect(driver.contractGroup, 'Freelancer');
      expect(driver.stationIds, {1846});
    });

    test('zero points is not flagged and duplicate stations dedupe ids', () {
      final driver = PenaltyDriver.fromJson({
        'driver_id': 787302,
        'driver_name': 'KEVIN',
        'station': ['[1846] Subang Hub', '[1846] Subang Hub'],
        'current_penalty_points': 0,
      });

      expect(driver.hasPenalty, isFalse);
      expect(driver.stationIds, {1846});
    });
  });
}
