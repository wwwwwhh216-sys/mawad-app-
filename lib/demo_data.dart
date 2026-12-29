/// بيانات وهمية بالكامل لنسخة الويب التجريبية
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'data.dart';

/// اسم ثابت: هو الملف الوحيد الذي يمكن أن تحذفه هذه الشيفرة
const demoDbName = 'demo.db';

/// علامة تُكتب في القاعدة بعد اكتمال الزرع
Future<bool> demoSeeded(Database d) async => (await d.rawQuery('PRAGMA application_id')).first.values.first == 1;

/// يرجع قاعدة تجريبية مكتملة أو يرمي خطأ. القاعدة الناقصة تُحذف ولا تصل للتطبيق.
Future<Database> openDemo(DatabaseFactory factory, {String dir = '', Future<void> Function(Database) seed = seedDemo}) async {
  final path = p.join(dir, demoDbName);
  Future<Database> openIt() => factory.openDatabase(path,
      options: OpenDatabaseOptions(version: dbVersion, onConfigure: configureDb, onCreate: createDb, onUpgrade: migrateDb));
  Future<void> discard(Database d) async {
    await d.close();
    await factory.deleteDatabase(path);
  }

  var d = await openIt();
  if (await demoSeeded(d)) return d;
  await discard(d); // بقايا زرع سابق لم يكتمل
  d = await openIt();
  try {
    await seed(d);
    if (!await demoSeeded(d)) throw StateError('لم يكتمل زرع البيانات');
  } catch (_) {
    await discard(d);
    rethrow;
  }
  return d;
}

Future<void> seedDemo(Database d) async {
  if (await demoSeeded(d)) return;

  Future<Line> item(String name, String unit, String category, int price, int cost, int stock) async {
    final id = await createMaterial(
        d, {'name': name, 'unit': unit, 'category': category, 'sale_price': price}, cost, stock * 1000);
    return Line(id, name, unit, 1000, price, cost);
  }

  final tv = await item('شاشة تجريبية 43', 'قطعة', 'شاشات وتلفزيونات', 250000, 200000, 8);
  final heater = await item('سخان تجريبي 80 لتر', 'قطعة', 'سخانات', 150000, 120000, 5);
  final fan = await item('مروحة تجريبية', 'قطعة', 'مراوح ومبردات', 45000, 35000, 12);
  final mixer = await item('خلاط تجريبي', 'قطعة', 'خلاطات', 30000, 22000, 3);
  await item('واير تجريبي', 'متر', 'وايرات وكهربائيات', 1000, 700, 200);

  await saveInvoice(d, sale: false, party: 'مجهز تجريبي', credit: true,
      lines: [Line(fan.id, fan.name, fan.unit, 5000, 35000, 0)]);
  await saveInvoice(d, sale: true, lines: [fan, mixer]);
  await saveInvoice(d, sale: true, party: 'زبون تجريبي 1', phone: '07700000000', credit: true, down: 50000, lines: [tv]);
  await saveInvoice(d, sale: true, party: 'زبون تجريبي 2', credit: true, lines: [heater]);

  final id = (await customerId(d, 'sale', 'زبون تجريبي 1'))!;
  final t = DateTime.now();
  for (var i = 0; i < 4; i++) {
    final due = DateTime(t.year, t.month + i + 1, 1).toIso8601String().substring(0, 10);
    await d.insert('installments', {'party': 'زبون تجريبي 1', 'party_id': id, 'amount': 50000, 'due': due});
  }
  if ((await d.query('materials')).length != 5 ||
      (await d.query('invoices')).length != 4 ||
      (await d.query('installments')).length != 4) {
    throw StateError('البيانات التجريبية ناقصة');
  }
  await d.execute('PRAGMA application_id = 1');
}
