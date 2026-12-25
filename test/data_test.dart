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
    await old.execute('CREATE TABLE materials(x)');
    await old.execute('INSERT INTO materials VALUES(7)');
    await old.execute('PRAGMA user_version = 5');
    await old.close();
    final copy = await backupBeforeUpgrade(path, raw);
    final b = await raw(copy!);
    expect((await b.query('materials')).single['x'], 7);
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
    await migrateDb(d, 5, 7);
    final m = await materialById(d, id);
    expect(m['specs'], 'الماركة: LG\nالموديل: X1');
    expect([m['stock'], m['brand'], m['last_buy']], [4000, 'LG', 100]);
    final moves = await d.query('movements', orderBy: 'id');
    expect(moves.map((x) => x['kind']), ['opening', 'base']);
    expect(moves.last['cost'], 100);
    await d.close();
  });

  test('ترقية 7: معرف العميل واسم المادة التاريخي', () async {
    final d = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(singleInstance: false));
    await d.execute('CREATE TABLE materials(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE, unit TEXT NOT NULL, sale_price INTEGER NOT NULL, archived INTEGER NOT NULL DEFAULT 0)');
    await upgrade2(d);
    await upgrade3(d);
    await upgrade4(d);
    await upgrade5(d);
    await d.insert('materials', {'name': 'واير (محذوفة 1)', 'unit': 'متر', 'sale_price': 300, 'archived': 1});
    await d.insert('invoices', {'type': 'sale', 'party': 'علي', 'credit': 1, 'total': 600, 'date': '2026-01-01'});
    await d.insert('invoice_lines', {'invoice_id': 1, 'material_id': 1, 'qty': 2000, 'price': 300, 'cost': 100, 'total': 600});
    await d.insert('payments', {'type': 'sale', 'party': 'علي', 'amount': 100, 'date': '2026-01-02'});
    await d.insert('parties', {'name': 'علي', 'phone': '077'});
    await migrateDb(d, 5, 7);
    expect((await d.query('customers')).single['phone'], '077');
    expect((await d.query('invoice_lines')).single['name'], 'واير');
    final bal = (await d.rawQuery(balancesSql, ['sale', 'sale'])).single;
    expect([bal['party'], bal['bal']], ['علي', 500]);
    await d.close();
  });

  test('تغيير الأسماء والكلفة لا يغير التاريخ، والتسديد ليس ربحاً', () async {
    final d = await fresh(), id = await add(d);
    await saveInvoice(d, sale: true, party: 'علي', credit: true, lines: [line(id, 2000, 300)]);
    final pid = (await d.query('customers')).single['id'] as int;
    await addPayment(d, pid, 500);
    await editCustomer(d, pid, 'علي حسن', '');
    await updateMaterial(d, id, {'name': 'واير جديد'}, 900);
    expect((await d.query('invoice_lines')).single['name'], 'واير');
    final r = await report(d, '0000-01-01', '9999-12-31');
    expect([r.sales, r.profit, r.received], [600, 400, 500]);
    expect((await d.rawQuery(balancesSql, ['sale', 'sale'])).single['bal'], 100);
    await d.close();
  });

  test('حركات المخزون متسلسلة', () async {
    final d = await fresh(), id = await add(d);
    await saveInvoice(d, sale: false, lines: [line(id, 2500, 100)]);
    final sale = await saveInvoice(d, sale: true, lines: [line(id, 500, 300)]);
    await adjustStock(d, id, 9000);
    await cancelInvoice(d, sale);
    final m = await d.query('movements', orderBy: 'id');
    expect(m.map((x) => x['kind']), ['opening', 'purchase', 'sale', 'adjust', 'cancel_sale']);
    for (var i = 1; i < m.length; i++) {
      expect(m[i]['qty_before'], m[i - 1]['qty_after']);
    }
    expect((await materialById(d, id))['stock'], 9500);
    await d.close();
  });

  test('نسخ ثم استعادة، ورفض الملف التالف', () async {
    final dir = await Directory.systemTemp.createTemp('mawad');
    final path = '${dir.path}/mawad.db', temp = '$path.restore.tmp';
    Future<Database> raw(String x) => databaseFactoryFfi.openDatabase(x, options: OpenDatabaseOptions(singleInstance: false));
    Future<Database> full(String x) => databaseFactoryFfi.openDatabase(x,
        options: OpenDatabaseOptions(version: dbVersion, onConfigure: configureDb, onCreate: createDb, onUpgrade: migrateDb, singleInstance: false));
    var d = await full(path);
    final id = await add(d);
    await saveInvoice(d, sale: true, party: 'علي', credit: true, down: 100, lines: [line(id, 1000, 300)]);
    final bytes = await snapshot(d, path, raw);
    await saveInvoice(d, sale: true, lines: [line(id, 1000, 300)]);

    await File(temp).writeAsBytes([1, 2, 3, 4]);
    await expectLater(prepareRestore(temp, raw, full), throwsA(isA<BackupError>()));
    await File(temp).writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
    await expectLater(prepareRestore(temp, raw, full), throwsA(isA<BackupError>()));
    expect((await d.query('invoices')).length, 2);

    await File(temp).writeAsBytes(bytes);
    final info = await prepareRestore(temp, raw, full);
    expect([info.materials, info.invoices, info.payments], [1, 1, 1]);
    d = await replaceDatabase(d, path, temp, raw, full);
    expect((await d.query('invoices')).length, 1);
    expect((await materialById(d, id))['stock'], 9000);
    expect((await d.query('customers')).single['name'], 'علي');
    expect((await d.query('movements')).length, 2);
    await d.close();
    await dir.delete(recursive: true);
  });

  Future<Database> raw(String x) => databaseFactoryFfi.openDatabase(x, options: OpenDatabaseOptions(singleInstance: false));

  test('النسخة تشمل بيانات WAL والأصل لا يتغير', () async {
    final dir = await Directory.systemTemp.createTemp('mawad');
    final path = '${dir.path}/mawad.db';
    final d = await raw(path);
    await d.rawQuery('PRAGMA journal_mode=WAL');
    await d.rawQuery('PRAGMA wal_autocheckpoint=0');
    await d.execute('CREATE TABLE materials(x)');
    await d.execute('INSERT INTO materials VALUES(7)');
    final main = await File(path).readAsBytes(), wal = await File('$path-wal').readAsBytes();
    expect(wal, isNotEmpty);
    final r = await rescueData(path, raw, 't');
    expect(r.verified, true);
    expect(await File(path).readAsBytes(), main);
    expect(await File('$path-wal').readAsBytes(), wal);
    await File('${dir.path}/out.db').writeAsBytes(r.bytes);
    final b = await raw('${dir.path}/out.db');
    expect((await b.query('materials')).single['x'], 7);
    await b.close();
    await d.close();
    await dir.delete(recursive: true);
  });

  test('ملف تالف: لا يفتح ولا يتغير، والإنقاذ يحفظه خاماً', () async {
    final dir = await Directory.systemTemp.createTemp('mawad');
    final path = '${dir.path}/mawad.db';
    final junk = List<int>.filled(20000, 7);
    await File(path).writeAsBytes(junk);
    await expectLater(openSafely(path, raw, raw), throwsA(isA<BackupError>()));
    final r = await rescueData(path, raw, 't');
    expect(r.verified, false);
    expect(r.bytes.sublist(0, 4), [0x50, 0x4b, 3, 4]);
    expect(await File(path).readAsBytes(), junk);
    await dir.delete(recursive: true);
  });

  test('صافي النقد المسجل', () async {
    final d = await fresh(), id = await add(d);
    await saveInvoice(d, sale: true, lines: [line(id, 1000, 300)]);
    await saveInvoice(d, sale: true, party: 'علي', credit: true, down: 100, lines: [line(id, 2000, 300)]);
    await saveInvoice(d, sale: false, lines: [line(id, 1000, 50)]);
    expect((await d.rawQuery(cashNetSql)).single['net'], 300 + 100 - 50);
    await d.close();
  });
}
