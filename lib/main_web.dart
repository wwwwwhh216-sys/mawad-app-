/// نقطة تشغيل نسخة الويب التجريبية فقط. تطبيق Android يبقى على lib/main.dart
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart' show databaseFactoryFfiWeb;
import 'app.dart' show App;
import 'common.dart';
import 'demo_data.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (!kIsWeb) throw UnsupportedError('هذه النسخة للويب فقط');
    dbPath = demoDbName;
    db = await openDemo(databaseFactoryFfiWeb);
    // فحص فعلي لمحرك SQLite: كتابة وقراءة وسلامة، على قاعدة الويب التجريبية فقط
    await db.execute('CREATE TABLE IF NOT EXISTS demo_probe(id INTEGER PRIMARY KEY AUTOINCREMENT)');
    await db.insert('demo_probe', <String, Object?>{'id': null});
    final n = (await db.rawQuery('SELECT (SELECT COUNT(*) FROM materials) m, '
            '(SELECT COUNT(*) FROM invoices) i, (SELECT COUNT(*) FROM installments) s, '
            '(SELECT COUNT(*) FROM demo_probe) loads, sqlite_version() v'))
        .first;
    final check = (await db.rawQuery('PRAGMA integrity_check')).first.values.first;
    for (final table in ['materials', 'invoices', 'installments']) {
      final rows = await db.query(table, orderBy: 'id');
      print('DEMO_ROWS $table ${rows.length} $rows');
    }
    print('DEMO_DB_OK ${n['m']} ${n['i']} ${n['s']} loads=${n['loads']} integrity=$check sqlite=${n['v']}');
    runApp(const Banner(
        message: 'تجريبي',
        textDirection: TextDirection.rtl,
        layoutDirection: TextDirection.rtl,
        location: BannerLocation.topStart,
        child: App()));
  } catch (e) {
    print('DEMO_DB_FAIL $e');
    runApp(MaterialApp(home: Scaffold(body: Center(child: Text('تعذر تشغيل النسخة التجريبية\n$e')))));
  }
}
