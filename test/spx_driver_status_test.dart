import 'package:flutter_test/flutter_test.dart';
import 'package:last_mile/services/spx_api_service.dart';

Map<String, dynamic> driverListResponse(int status, {int driverId = 366297}) {
  return {
    'retcode': 0,
    'message': 'Success',
    'data': {
      'pageno': 1,
      'count': 24,
      'total': 1,
      'list': [
        {'driver_id': driverId, 'status': status, 'station_id': 1846},
      ],
    },
  };
}

void main() {
  group('SpxApiService.isDriverStatusZero', () {
    test('status 0 for the requested driver is true', () {
      expect(
        SpxApiService.isDriverStatusZero(driverListResponse(0), 366297),
        isTrue,
      );
    });

    test('non-zero status is false', () {
      expect(
        SpxApiService.isDriverStatusZero(driverListResponse(1), 366297),
        isFalse,
      );
      expect(
        SpxApiService.isDriverStatusZero(driverListResponse(2), 366297),
        isFalse,
      );
    });

    test('driver not present in list is false', () {
      expect(
        SpxApiService.isDriverStatusZero(driverListResponse(0), 802094),
        isFalse,
      );
    });

    test('empty list and failed retcode are false', () {
      expect(
        SpxApiService.isDriverStatusZero({
          'retcode': 0,
          'data': {'list': <dynamic>[]},
        }, 366297),
        isFalse,
      );
      expect(
        SpxApiService.isDriverStatusZero({
          'retcode': 1,
          'data': {
            'list': [
              {'driver_id': 366297, 'status': 0},
            ],
          },
        }, 366297),
        isFalse,
      );
    });
  });
}
