import 'package:flutter_test/flutter_test.dart';
import 'package:last_mile/models/penalty_driver.dart';
import 'package:last_mile/screens/statistics_screen.dart';

Map<String, dynamic> item(
  String sign,
  int points,
  String violationCase, {
  String date = '01/01/2026',
}) {
  return {
    'driver_id': 366297,
    'violation_date': date,
    'violation_case': violationCase,
    'violation_description': 'desc',
    'add_or_subtract': sign,
    'penalty_points': points,
    'case_id': 1,
    'create_time': 0,
  };
}

void main() {
  group('PenaltyDetail.contributingItems', () {
    test('stops when running points equal current points (55 example)', () {
      final detail = PenaltyDetail.fromJson({
        'driver_id': 366297,
        'driver_name': 'APIP SAEPULLOH',
        'current_penalty_points': 55,
        'penalty_tier_info': {
          'penalty_tier_message': 'Peringatan Layanan Level 1',
        },
        'penalty_item': [
          item('+', 10, 'Stuck'),
          item('+', 10, 'Stuck'),
          item('+', 10, 'Stuck'),
          item('-', 10, 'Stuck'),
          item('+', 10, 'Stuck'),
          item('+', 20, 'Weak POH'),
          item('+', 5, 'Late clock in'),
          item('-', 25, 'Reset Poin'),
          item('+', 20, 'Stuck'),
        ],
      });

      expect(detail.penaltyTierMessage, 'Peringatan Layanan Level 1');

      final contributing = detail.contributingItems;
      // +10+10+10-10+10+20+5 = 55 -> berhenti di item ke-7.
      expect(contributing.length, 6);
      expect(contributing.map((e) => e.violationCase), [
        'Stuck',
        'Stuck',
        'Stuck',
        'Stuck',
        'Weak POH',
        'Late clock in',
      ]);
      expect(
        contributing.fold<int>(0, (sum, e) => sum + e.penaltyPoints),
        65, // Jumlah item "+" saja; item "-" 10 sudah mengurangi saat berjalan.
      );
    });

    test('simple addition reaches total at second item', () {
      final detail = PenaltyDetail.fromJson({
        'driver_id': 1,
        'current_penalty_points': 20,
        'penalty_item': [
          item('+', 10, 'A'),
          item('+', 10, 'B'),
          item('+', 10, 'C'),
        ],
      });

      expect(detail.contributingItems.map((e) => e.violationCase), ['A', 'B']);
    });

    test('zero current points has no contributing items', () {
      final detail = PenaltyDetail.fromJson({
        'driver_id': 1,
        'current_penalty_points': 0,
        'penalty_item': [item('+', 10, 'A')],
      });

      expect(detail.contributingItems, isEmpty);
    });

    test('search filters by station name case-insensitively', () {
      final drivers = [
        const PenaltyDriver(
          driverId: 1,
          driverName: 'ANDI',
          stations: ['[5798] Ciasem Hub'],
          currentPenaltyPoints: 100,
        ),
        const PenaltyDriver(
          driverId: 2,
          driverName: 'BUDI',
          stations: ['[1846] Subang Hub'],
          currentPenaltyPoints: 50,
        ),
      ];

      expect(
        StatisticsScreen.filterPenaltyDrivers(
          drivers,
          'Ci',
        ).map((d) => d.driverId),
        [1],
      );
      expect(StatisticsScreen.filterPenaltyDrivers(drivers, '  ').length, 2);
      expect(StatisticsScreen.filterPenaltyDrivers(drivers, 'subang'), [
        drivers[1],
      ]);
    });

    test('parses violation item fields', () {
      final parsed = PenaltyViolationItem.fromJson(
        item('+', 10, 'Stuck', date: '20/11/2026'),
      );

      expect(parsed.isAdd, isTrue);
      expect(parsed.penaltyPoints, 10);
      expect(parsed.violationCase, 'Stuck');
      expect(parsed.violationDate, '20/11/2026');
    });
  });
}
