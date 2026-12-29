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
    runApp(const Banner(
        message: 'تجريبي',
        textDirection: TextDirection.rtl,
        layoutDirection: TextDirection.rtl,
        location: BannerLocation.topStart,
        child: App()));
  } catch (e) {
    runApp(MaterialApp(home: Scaffold(body: Center(child: Text('تعذر تشغيل النسخة التجريبية\n$e')))));
  }
}
