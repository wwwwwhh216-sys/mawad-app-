// اختبارات الإصدار 8: المعرّفات الثابتة وجداول المزامنة
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mawad_store/backup.dart';
import 'package:mawad_store/data.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<Database> raw(String x) => databaseFactoryFfi.openDatabase(x, options: OpenDatabaseOptions(singleInstance: false));

Future<Database> at(String x, int version) => databaseFactoryFfi.openDatabase(x,
    options: OpenDatabaseOptions(
        version: version, onConfigure: configureDb, onCreate: createDb, onUpgrade: migrateDb, singleInstance: false));

Future<Database> full(String x) => at(x, dbVersion);

final v4 = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');

/// بيانات من الإصدار 7 في كل جدول، تُكتب مباشرة لأن دوال التطبيق الحالية تتوقع الإصدار 8
Future<void> seed7(Database d) async {
  await d.insert('materials', {'name': 'واير', 'unit': 'متر', 'category': 'أخرى', 'sale_price': 300, 'cost': 100, 'stock': 8000, 'opening': 10000});
  await d.insert('materials', {'name': 'سلك (محذوفة 2)', 'unit': 'لفة', 'category': 'أخرى', 'sale_price': 50, 'archived': 1});
  await d.insert('customers', {'type': 'sale', 'name': 'علي', 'phone': '077'});
  await d.insert('invoices', {'type': 'sale', 'party': 'علي', 'party_id': 1, 'credit': 1, 'total': 600, 'date': '2026-01-01'});
  await d.insert('invoice_lines', {'invoice_id': 1, 'material_id': 1, 'name': 'واير', 'unit': 'متر', 'qty': 2000, 'price': 300, 'cost': 100, 'total': 600});
  await d.insert('payments', {'type': 'sale', 'party': 'علي', 'party_id': 1, 'amount': 100, 'date': '2026-01-02'});
  await d.insert('installments', {'party': 'علي', 'party_id': 1, 'amount': 500, 'due': '2026-02-01'});
  await d.insert('adjustments', {'material_id': 1, 'old_qty': 10000, 'new_qty': 10000, 'date': '2026-01-01'});
  await d.insert('movements', {'material_id': 1, 'kind': 'sale', 'qty_before': 10000, 'qty_after': 8000, 'invoice_id': 1, 'date': '2026-01-01'});
}

Future<Map<String, List<Map<String, Object?>>>> dump(Database d) async =>
    {for (final t in uuidTables) t: await d.query(t, orderBy: 'id')};

Future<List<Object?>> totals(Database d) async {
  final r = await report(d, '0000-01-01', '9999-12-31');
  return [
    r.sales, r.profit, r.received,
    sum(await d.rawQuery(balancesSql, ['sale', 'sale']), 'bal'),
    (await d.rawQuery(cashNetSql)).single['net'],
  ];
}

Future<Map<String, String>> uuids(Database d) async => {
      for (final t in uuidTables)
        for (final r in await d.query(t, columns: ['id', 'uuid'])) '$t:${r['id']}': r['uuid'] as String
    };

Future<void> expectAllUuids(Database d) async {
  final all = <String>[];
  for (final t in uuidTables) {
    for (final r in await d.query(t, columns: ['uuid'])) {
      expect(r['uuid'], isNotNull, reason: t);
      expect(v4.hasMatch(r['uuid'] as String), true, reason: t);
      all.add(r['uuid'] as String);
    }
  }
  expect(all.toSet().length, all.length);
  final unlinked = await d.rawQuery('''SELECT m.id FROM materials m
    LEFT JOIN categories c ON c.uuid = m.category_uuid LEFT JOIN units u ON u.uuid = m.unit_uuid
    WHERE c.name IS NOT m.category OR u.name IS NOT m.unit''');
  expect(unlinked, isEmpty);
}

void main() {
  setUpAll(sqfliteFfiInit);
  late Directory dir;
  late String path;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mawad8');
    path = '${dir.path}/mawad.db';
  });
  tearDown(() => dir.delete(recursive: true));

  test('ترقية 7 إلى 8: البيانات والمجاميع كما هي، والمعرّفات ثابتة', () async {
    var d = await at(path, 7);
    await seed7(d);
    final before = await dump(d), money = await totals(d);
    await d.close();

    d = await full(path);
    final after = await dump(d);
    for (final t in uuidTables) {
      expect(after[t]!.length, before[t]!.length, reason: t);
      for (var i = 0; i < before[t]!.length; i++) {
        for (final e in before[t]![i].entries) {
          expect(after[t]![i][e.key], e.value, reason: '$t.${e.key}');
        }
      }
    }
    expect(await totals(d), money);
    await expectAllUuids(d);
    expect(await d.query('outbox'), isEmpty);
    expect(await d.query('sync_state'), isEmpty);
    final ids = await uuids(d);
    await d.close();

    d = await full(path);
    expect(await uuids(d), ids);
    await d.close();
  });

  test('ترقية من 5 إلى 8 مباشرة', () async {
    var d = await raw(path);
    await d.execute('CREATE TABLE materials(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE, unit TEXT NOT NULL, sale_price INTEGER NOT NULL, archived INTEGER NOT NULL DEFAULT 0)');
    await upgrade2(d);
    await upgrade3(d);
    await upgrade4(d);
    await upgrade5(d);
    await d.insert('materials', {'name': 'شاشة', 'unit': 'قطعة', 'sale_price': 300, 'cost': 100, 'stock': 4000, 'opening': 4000});
    await d.execute('PRAGMA user_version = 5');
    await d.close();
    d = await full(path);
    expect((await materialById(d, 1))['stock'], 4000);
    await expectAllUuids(d);
    await d.close();
  });

  test('فشل الترقية يرجع القاعدة كاملة للإصدار 7', () async {
    var d = await at(path, 7);
    await seed7(d);
    await d.execute('CREATE TABLE sync_state(x)'); // يُفشل آخر خطوة في الترقية
    final before = await dump(d);
    await d.close();
    await expectLater(full(path), throwsA(anything));

    d = await raw(path);
    expect((await d.rawQuery('PRAGMA user_version')).single.values.single, 7);
    expect(await dump(d), before); // لا عمود uuid ولا تغيير
    expect(await d.rawQuery("SELECT name FROM sqlite_master WHERE name = 'outbox' OR name LIKE '%_uuid'"), isEmpty);
    await d.execute('DROP TABLE sync_state');
    await d.close();
    d = await full(path);
    await expectAllUuids(d);
    await d.close();
  });

  test('السجلات الجديدة لها معرّفات، والتعديل لا يغير القديمة', () async {
    final d = await full(path);
    await expectAllUuids(d);
    final id = await createMaterial(d, {'name': 'واير', 'unit': 'متر', 'category': 'أخرى', 'sale_price': 300}, 100, 10000);
    final ids = await uuids(d);
    await updateMaterial(d, id, {'category': 'سخانات', 'unit': 'لفة'}, 120);
    await renameEntry(d, 'categories', 'category', 'سخانات', 'سخانات ماء');
    await adjustStock(d, id, 9000);
    final inv = await saveInvoice(d, sale: true, party: 'علي', credit: true, down: 100, lines: [Line(id, 'واير', 'لفة', 2000, 300, 0)]);
    await addDebt(d, 'حسن', '', 1000, '');
    await d.insert('installments', {'uuid': newUuid(), 'party': 'علي', 'party_id': 1, 'amount': 500, 'due': '2026-02-01'});
    await addPayment(d, 1, 200); // يقسم القسط إلى سطرين
    expect((await d.query('installments')).length, 2);
    await cancelInvoice(d, inv);
    await expectAllUuids(d);
    final now = await uuids(d);
    for (final e in ids.entries) {
      expect(now[e.key], e.value, reason: e.key);
    }
    await d.close();
  });

  test('استعادة نسخة 8 تحفظ المعرّفات، ونسخة 7 تحصل عليها', () async {
    final temp = '$path.restore.tmp';
    var d = await full(path);
    await createMaterial(d, {'name': 'واير', 'unit': 'متر', 'category': 'أخرى', 'sale_price': 300}, 100, 1000);
    final ids = await uuids(d);
    await File(temp).writeAsBytes(await snapshot(d, path, raw));
    expect((await prepareRestore(temp, raw, full)).version, 8);
    d = await replaceDatabase(d, path, temp, raw, full);
    expect(await uuids(d), ids);

    final old = await at('${dir.path}/old.db', 7);
    await seed7(old);
    await old.close();
    await File('${dir.path}/old.db').copy(temp);
    expect((await prepareRestore(temp, raw, full)).version, 7);
    d = await replaceDatabase(d, path, temp, raw, full);
    await expectAllUuids(d);
    await d.close();
  });

  test('الإضافات المباشرة في الواجهات تولّد معرّفاً (فحص للكود)', () {
    final inserts = [
      for (final f in ['lib/debts.dart', 'lib/inventory.dart'])
        ...File(f).readAsLinesSync().where((l) => l.contains('.insert('))
    ];
    expect(inserts.length, 3);
    for (final l in inserts) {
      expect(l, contains('newUuid()'));
    }
  });
}
