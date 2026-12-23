// التشغيل: flutter pub get ثم flutter test test/data_test.dart
// على Linux يلزم تثبيت libsqlite3-dev
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mawad_store/backup.dart';
import 'package:mawad_store/data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> fresh() => databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
    options: OpenDatabaseOptions(
        version: dbVersion, onConfigure: configureDb, onCreate: createDb, onUpgrade: migrateDb, singleInstance: false));

Future<int> add(Database d, {int cost = 100, int qty = 10000}) =>
    createMaterial(d, {'name': 'واير', 'unit': 'متر', 'category': 'أخرى', 'sale_price': 300}, cost, qty);

Line line(int id, int qty, int price) => Line(id, 'واير', 'متر', qty, price, 0);

void main() {
  setUpAll(sqfliteFfiInit);

  test('كمية كسرية', () => expect(parseQty('٢.٥'), 2500));

  test('بيع ثم منع البيع الزائد', () async {
    final d = await fresh(), id = await add(d);
    await saveInvoice(d, sale: true, lines: [line(id, 2500, 300)]);
    expect((await materialById(d, id))['stock'], 7500);
    await expectLater(saveInvoice(d, sale: true, lines: [line(id, 8000, 300)]), throwsA(isA<StockError>()));
    expect((await materialById(d, id))['stock'], 7500);
    expect((await d.query('invoices')).length, 1);
    await d.close();
  });

  test('متوسط الكلفة وإلغاء الشراء', () async {
    final d = await fresh(), id = await add(d);
    final buy = await saveInvoice(d, sale: false, lines: [line(id, 10000, 200)]);
    var m = await materialById(d, id);
    expect([m['stock'], m['cost'], m['last_buy']], [20000, 150, 200]);
    await cancelInvoice(d, buy);
    await cancelInvoice(d, buy); // التكرار لا يعمل شيئاً
    m = await materialById(d, id);
    expect([m['stock'], m['cost'], m['last_buy']], [10000, 100, 100]);
    await d.close();
  });

  test('إلغاء شراء بعد بيع يرجع الكلفة السابقة', () async {
    final d = await fresh(), id = await add(d);
    final buy = await saveInvoice(d, sale: false, lines: [line(id, 10000, 200)]);
    await saveInvoice(d, sale: true, lines: [line(id, 5000, 300)]);
    await cancelInvoice(d, buy);
    final m = await materialById(d, id);
    expect([m['stock'], m['cost']], [5000, 100]);
    await d.close();
  });

  test('إلغاء شراء بعد بيع وشراء لاحق', () async {
    final d = await fresh(), id = await add(d);
    final first = await saveInvoice(d, sale: false, lines: [line(id, 10000, 200)]);
    await saveInvoice(d, sale: true, lines: [line(id, 5000, 300)]);
    final second = await saveInvoice(d, sale: false, lines: [line(id, 15000, 300)]);
    final e = (await planCancel(d, first)).single;
    expect([e.newStock, e.newCost, e.sales, e.costDiff], [20000, 250, 1, 250]);
    await cancelInvoice(d, first);
    expect((await materialById(d, id))['cost'], 250);
    await cancelInvoice(d, second);
    final m = await materialById(d, id);
    expect([m['stock'], m['cost'], m['last_buy']], [5000, 100, 100]);
    await d.close();
  });

  test('نسخة احتياطية قبل الترقية', () async {
    final dir = await Directory.systemTemp.createTemp('mawad');
    final path = '${dir.path}/mawad.db';
    Future<Database> raw(String x) => databaseFactoryFfi.openDatabase(x, options: OpenDatabaseOptions(singleInstance: false));
    final old = await raw(path);
    await old.execute('CREATE TABLE t(x)');
    await old.execute('INSERT INTO t VALUES(7)');
    await old.execute('PRAGMA user_version = 5');
    await old.close();
    final copy = await backupBeforeUpgrade(path, raw);
    final b = await raw(copy!);
    expect((await b.query('t')).single['x'], 7);
    await b.close();
    await dir.delete(recursive: true);
  });

  test('بيع بالدين مع دفعة ثم إلغاء', () async {
    final d = await fresh(), id = await add(d);
    final inv = await saveInvoice(d, sale: true, party: 'علي', credit: true, down: 200, lines: [line(id, 2000, 300)]);
    expect(sum(await d.rawQuery(balancesSql, ['sale', 'sale']), 'bal'), 400);
    await cancelInvoice(d, inv);
    expect(sum(await d.rawQuery(balancesSql, ['sale', 'sale']), 'bal'), 0);
    expect((await materialById(d, id))['stock'], 10000);
    await d.close();
  });

  test('ترقية قاعدة قديمة من الإصدار 5', () async {
    final d = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(singleInstance: false));
    await d.execute('CREATE TABLE materials(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE, unit TEXT NOT NULL, sale_price INTEGER NOT NULL, archived INTEGER NOT NULL DEFAULT 0)');
    await upgrade2(d);
    await upgrade3(d);
    await upgrade4(d);
    await upgrade5(d);
    final id = await d.insert('materials',
        {'name': 'شاشة', 'unit': 'قطعة', 'sale_price': 300, 'cost': 100, 'stock': 4000, 'opening': 4000, 'brand': 'LG', 'model': 'X1'});
    await migrateDb(d, 5, 6);
    final m = await materialById(d, id);
    expect(m['specs'], 'الماركة: LG\nالموديل: X1');
    expect([m['stock'], m['brand'], m['last_buy']], [4000, 'LG', 100]);
    final moves = await d.query('movements', orderBy: 'id');
    expect(moves.map((x) => x['kind']), ['opening', 'base']);
    expect(moves.last['cost'], 100);
    await d.close();
  });
}
