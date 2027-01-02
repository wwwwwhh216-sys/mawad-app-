// النسخ والاستعادة والإنقاذ لقاعدة الإصدار 8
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

const syncTables = ['outbox', 'sync_state'];

/// بيانات تجريبية في الجدولين، فالتطبيق لا يكتب فيهما قبل ربط الجهاز
Future<void> fill(Database d) async {
  await createMaterial(d, {'name': 'واير', 'unit': 'متر', 'category': 'أخرى', 'sale_price': 300}, 100, 1000);
  await d.insert('outbox', {
    'op_id': newUuid(), 'device_seq': 1, 'type': 'sale', 'schema_version': 1, 'payload': '{"name":"علي"}', 'created_at': now(),
  });
  await d.insert('outbox', {
    'op_id': newUuid(), 'device_seq': 2, 'type': 'payment', 'schema_version': 1, 'payload': '{}', 'created_at': now(),
    'state': 'held', 'server_seq': 9, 'user_id': 'u1', 'attempts': 3, 'error': 'x',
  });
  await d.insert('sync_state', {
    'id': 1, 'store_id': 's', 'device_id': 'd', 'device_code': 'A', 'last_server_seq': 9, 'next_device_seq': 3,
    'status': 'suspended', 'lease_expires': '2027-01-01',
  });
}

Future<Map<String, List<Map<String, Object?>>>> dump(Database d) async => {
      for (final t in uuidTables) t: await d.query(t, orderBy: 'id'),
      'outbox': await d.query('outbox', orderBy: 'device_seq'),
      'sync_state': await d.query('sync_state'),
    };

void main() {
  setUpAll(sqfliteFfiInit);
  late Directory dir;
  late String path, temp;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mawad3');
    path = '${dir.path}/mawad.db';
    temp = '$path.restore.tmp';
  });
  tearDown(() => dir.delete(recursive: true));

  test('رفض نسخة 8 ينقصها أي عمود من outbox أو sync_state', () async {
    final d = await full(path);
    await fill(d);
    final before = await dump(d);
    final bytes = await snapshot(d, path, raw);

    await File(temp).writeAsBytes(bytes);
    expect((await prepareRestore(temp, raw, full)).version, 8); // النسخة السليمة مقبولة

    for (final table in syncTables) {
      final columns = [for (final c in await d.rawQuery('PRAGMA table_info($table)')) c['name'] as String];
      for (final missing in columns) {
        await File(temp).writeAsBytes(bytes);
        final bad = await raw(temp);
        await bad.execute('DROP TABLE $table');
        await bad.execute('CREATE TABLE $table(${columns.where((c) => c != missing).join(', ')})');
        await bad.close();
        await expectLater(prepareRestore(temp, raw, full), throwsA(isA<BackupError>()), reason: '$table.$missing');
      }
    }
    expect(await dump(d), before);
    await d.close();
  });

  test('النسخ ثم الاستعادة يحفظ المعرّفات و outbox و sync_state', () async {
    var d = await full(path);
    await fill(d);
    final before = await dump(d);
    await File(temp).writeAsBytes(await snapshot(d, path, raw));
    await d.delete('outbox');
    await d.delete('sync_state');

    await prepareRestore(temp, raw, full);
    d = await replaceDatabase(d, path, temp, raw, full);
    expect(await dump(d), before);
    await d.close();
  });

  test('الإنقاذ يحفظ المعرّفات و outbox و sync_state', () async {
    final d = await full(path);
    await fill(d);
    final before = await dump(d);
    final rescue = await rescueData(path, raw, 't');
    expect(rescue.verified, true);
    await File('${dir.path}/out.db').writeAsBytes(rescue.bytes);
    final copy = await raw('${dir.path}/out.db');
    expect(await dump(copy), before);
    await copy.close();
    await d.close();
  });

  test('النسخة قبل الترقية تبقى إصدار 7 وقابلة للاستعادة', () async {
    var d = await at(path, 7);
    await d.insert('customers', {'type': 'sale', 'name': 'علي'});
    await d.close();
    final copy = await backupBeforeUpgrade(path, raw);
    final old = await raw(copy!);
    expect((await old.rawQuery('PRAGMA user_version')).single.values.single, 7);
    await old.close();

    d = await full(path);
    await File(copy).copy(temp);
    expect((await prepareRestore(temp, raw, full)).version, 7);
    d = await replaceDatabase(d, path, temp, raw, full);
    expect((await d.query('customers')).single['name'], 'علي');
    expect((await d.query('customers')).single['uuid'], isNotNull);
    await d.close();
  });
}
