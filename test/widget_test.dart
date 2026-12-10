import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:last_mile/providers/finance_provider.dart';
import 'package:last_mile/main.dart';

import 'package:google_fonts/google_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  testWidgets('App loads and displays header', (WidgetTester tester) async {
    final provider = FinanceProvider();
    await tester.runAsync(() async {
      await provider.initialize();
    });

    await tester.pumpWidget(LastMileApp(provider: provider));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Halo!'), findsOneWidget);
  });
}
