import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'app.dart';
import 'backup.dart';
import 'backup_page.dart';
import 'common.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    dbPath = p.join(await getDatabasesPath(), 'mawad.db');
    db = await openSafely(dbPath, openRaw, openStore);
    runApp(const App());
  } catch (e) {
    runApp(StartError('$e'));
  }
}

/// إذا فشل الفتح، يبقى بالإمكان إخراج البيانات دون فتح الملف الأصلي
class StartError extends StatefulWidget {
  const StartError(this.error, {super.key});
  final String error;
  @override
  State<StartError> createState() => _StartErrorState();
}

class _StartErrorState extends State<StartError> {
  String status = '';
  bool busy = false;

  Future<void> save() async {
    setState(() {
      busy = true;
      status = '';
    });
    var message = '';
    try {
      final r = await rescueData(dbPath, openRaw, stamp());
      if (await saveOutside(r.bytes, r.name)) {
        message = r.verified
            ? 'تم حفظ نسخة سليمة: ${r.name}'
            : 'تعذر صنع نسخة سليمة، فحُفظت الملفات الخام: ${r.name}. احتفظ بها كما هي لمختص.';
      }
    } catch (e) {
      message = 'تعذر الحفظ: $e';
    }
    if (mounted) {
      setState(() {
        busy = false;
        status = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('تعذر فتح البيانات. لا تحذف التطبيق ولا تمسح بياناته.\n\n${widget.error}'),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: busy ? null : save, child: const Text('حفظ ملف البيانات')),
                  const SizedBox(height: 12),
                  Text(status),
                ]),
              ),
            ),
          ),
        ),
      );
}
