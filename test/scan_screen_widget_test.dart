import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:khair_voice_stocktake/data/stocktake_db.dart';
import 'package:khair_voice_stocktake/models/stocktake_item.dart';
import 'package:khair_voice_stocktake/screens/scan_screen.dart';
import 'package:khair_voice_stocktake/services/secret_store.dart';
import 'package:khair_voice_stocktake/state/stocktake_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> _flushAsync(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  testWidgets(
      'Bug 1 & Bug 2: Re-scanning same barcode keeps form edits; scanning new barcode moves incomplete item to review',
      (tester) async {
    SharedPreferences.setMockInitialValues({});

    final db = StocktakeDb(
      databaseFactory: databaseFactoryFfiNoIsolate,
      customDbPath: inMemoryDatabasePath,
    );
    final controller = StocktakeController(
      db: db,
      secretStore: InMemorySecretStore(),
      enableConnectivityMonitor: false,
    );

    final zone = await tester.runAsync(() async {
      await controller.init(loadPreferences: false);
      await controller.updateSettings(soundEnabled: false, persist: false);
      return controller.createZone('رف المشروبات');
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: ScanScreen(
            controller: controller,
            zone: zone!,
            enableCameraByDefault: false,
          ),
        ),
      ),
    );
    await _flushAsync(tester);

    // 1. Scan barcode 621004501 via HID input
    await tester.enterText(
      find.byKey(const Key('hid_barcode_input')),
      '621004501',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('hid_submit_button')));
    await _flushAsync(tester);

    expect(find.text('باركود: 621004501'), findsOneWidget);

    // 2. Type product name WITHOUT entering a price (incomplete item)
    await tester.ensureVisible(find.byKey(const Key('item_name_field')));
    await tester.enterText(
      find.byKey(const Key('item_name_field')),
      'شاي العروسة',
    );
    await tester.pump();

    // 3. Bug 1 check: Re-submit the SAME barcode 621004501 -> form MUST NOT be cleared!
    await tester.enterText(
      find.byKey(const Key('hid_barcode_input')),
      '621004501',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('hid_submit_button')));
    await _flushAsync(tester);

    final nameField = tester.widget<TextField>(
      find.byKey(const Key('item_name_field')),
    );
    expect(nameField.controller?.text, 'شاي العروسة');

    // 4. Bug 2 check: Scan a DIFFERENT barcode 621004502 -> incomplete item moves to review queue!
    await tester.enterText(
      find.byKey(const Key('hid_barcode_input')),
      '621004502',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('hid_submit_button')));
    await _flushAsync(tester);

    expect(find.text('باركود: 621004502'), findsOneWidget);

    final persisted = await tester.runAsync(
      () => controller.findByBarcode('621004501'),
    );
    expect(persisted, isNotNull);
    expect(persisted, hasLength(1));
    expect(persisted!.first.name, 'شاي العروسة');
    expect(persisted.first.status, StocktakeItemStatus.parsed);

    // Unmount widget and flush any pending timers cleanly before closing DB
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(() async {
      controller.dispose();
      await db.close();
    });
  });
}
