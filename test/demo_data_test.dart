import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mawad_store/backup.dart' show requiredSchema;
import 'package:mawad_store/data.dart';
import 'package:mawad_store/demo_data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  test('البيانات التجريبية تُزرع مرة واحدة', () async {
    final d = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(
            version: dbVersion, onConfigure: configureDb, onCreate: createDb, onUpgrade: migrateDb, singleInstance: false));
    expect((await d.rawQuery('PRAGMA user_version')).first.values.first, dbVersion);
    for (final level in requiredSchema.values) {
      for (final table in level.entries) {
        final have = {for (final c in await d.rawQuery('PRAGMA table_info(${table.key})')) c['name']};
        expect(have, containsAll(table.value), reason: table.key);
      }
    }
    expect(await demoSeeded(d), false);
    await seedDemo(d);
    expect(await demoSeeded(d), true);
    await seedDemo(d);
    expect((await d.query('materials')).length, 5);
    expect((await d.query('invoices')).length, 4);
    expect((await d.query('installments')).length, 4);
    await d.close();
  });

  test('فشل الزرع لا يترك قاعدة، ولا يُحذف غير demo.db', () async {
    final dir = await Directory.systemTemp.createTemp();
    final other = File('${dir.path}/mawad.db')..writeAsStringSync('x');
    await expectLater(
        openDemo(databaseFactoryFfi, dir: dir.path, seed: (d) async {
          await createMaterial(d, {'name': 'ناقص', 'unit': 'قطعة', 'category': 'أخرى', 'sale_price': 1}, 1, 1000);
          throw StateError('فشل مقصود');
        }),
        throwsStateError);
    expect(File('${dir.path}/demo.db').existsSync(), false);

    var d = await openDemo(databaseFactoryFfi, dir: dir.path);
    await d.insert('units', {'name': 'وحدة المجرب'});
    await d.close();
    d = await openDemo(databaseFactoryFfi, dir: dir.path);
    expect((await d.query('units', where: 'name = ?', whereArgs: ['وحدة المجرب'])).length, 1);
    await d.close();

    expect(other.readAsStringSync(), 'x');
    await dir.delete(recursive: true);
  });
}
