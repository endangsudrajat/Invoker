import 'package:flutter_test/flutter_test.dart';
import 'package:last_mile/models/spx_station.dart';

void main() {
  group('SpxStation.moduleKind', () {
    test('hub biasa termasuk Last Mile', () {
      const station = SpxStation(id: 1846, name: 'Subang Hub', code: 'SBG-HUB');
      expect(station.moduleKind, SpxStationModuleKind.lastMile);
      expect(station.isLastMile, isTrue);
      expect(station.isFirstMileHub, isFalse);
    });

    test('admin adalah modul tersendiri, bukan Last Mile', () {
      const station = SpxStation(id: 1, name: 'Admin');
      expect(station.moduleKind, SpxStationModuleKind.admin);
      expect(station.isAdminModule, isTrue);
      expect(station.isLastMile, isFalse);
      expect(station.isHub, isTrue);
    });

    test('first mile hub bukan Last Mile', () {
      const station = SpxStation(
        id: 9337,
        name: 'Subang First Mile Hub',
        code: 'SBG-FMHUB',
      );
      expect(station.moduleKind, SpxStationModuleKind.firstMileHub);
      expect(station.isLastMile, isFalse);
      expect(station.isFirstMileHub, isTrue);
    });

    test('code FMH tanpa nama first mile tetap First Mile Hub', () {
      const station = SpxStation(id: 9337, name: 'Subang', code: 'SBG-FMHUB');
      expect(station.moduleKind, SpxStationModuleKind.firstMileHub);
    });

    test('selain hub termasuk other', () {
      const station = SpxStation(
        id: 42,
        name: 'Subang Sorting Center',
        code: 'SBG-SC',
      );
      expect(station.moduleKind, SpxStationModuleKind.other);
      expect(station.isHub, isFalse);
    });
  });
}
