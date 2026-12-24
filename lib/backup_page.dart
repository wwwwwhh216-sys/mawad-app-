import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'backup.dart';
import 'common.dart';
import 'data.dart';

Future<Database> openRaw(String path) => openDatabase(path, singleInstance: false);

Future<Database> openStore(String path) => openDatabase(path,
    version: dbVersion, onConfigure: configureDb, onCreate: createDb, onUpgrade: migrateDb, singleInstance: false);

String stamp() => now().substring(0, 16).replaceAll(':', '-');

/// يفتح نافذة الحفظ في الهاتف (التنزيلات أو أي مجلد). يرجع false عند الإلغاء.
Future<bool> saveOutside(List<int> bytes, String name) async =>
    await FilePicker.saveFile(dialogTitle: 'اختر مكان حفظ النسخة', fileName: name, bytes: Uint8List.fromList(bytes)) != null;

class BackupPage extends StatefulWidget {
  const BackupPage({super.key});
  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  bool busy = false;
  List<File> copies = [];

  @override
  void initState() {
    super.initState();
    loadCopies();
  }

  Future<void> loadCopies() async {
    final all = await File(dbPath).parent.list().toList();
    final list = all.whereType<File>().where((f) => f.path.startsWith(dbPath) && f.path.endsWith('.bak')).toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    if (mounted) setState(() => copies = list);
  }

  Future<void> run(Future<void> Function() job) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await job();
    } on BackupError catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'تعذر إكمال العملية: $e');
    }
    if (mounted) {
      setState(() => busy = false);
      loadCopies();
    }
  }

  Future<void> export() => run(() async {
        final ok = await saveOutside(await snapshot(db, dbPath, openRaw), 'mawad-${stamp()}.db');
        if (mounted && ok) toast(context, 'تم حفظ النسخة. انقلها أيضاً إلى مكان خارج الهاتف');
      });

  Future<void> exportCopy(File f) => run(() async {
        await saveOutside(await f.readAsBytes(), 'mawad-old-${stamp()}.db');
      });

  Future<void> restore() => run(() async {
        final picked = await FilePicker.pickFile();
        if (picked == null) return;
        final temp = '$dbPath.restore.tmp';
        await File(temp).writeAsBytes(await picked.readAsBytes(), flush: true);
        final info = await prepareRestore(temp, openRaw, openStore);
        if (!mounted) return;
        final yes = await confirm(
            context,
            'سيتم استبدال كل البيانات الحالية بالنسخة:\n'
            '${info.materials} مادة، ${info.invoices} فاتورة، ${info.payments} تسديد، ${info.installments} قسط.\n\n'
            'كل ما سُجل بعد أخذ هذه النسخة سيختفي من التطبيق. هل أنت متأكد؟');
        if (!yes) return;
        try {
          db = await replaceDatabase(db, dbPath, temp, openRaw, openStore);
        } on RestoreFailed catch (e) {
          db = e.db;
          throw BackupError('فشلت الاستعادة، وبقيت بياناتك الحالية كما هي');
        }
        if (mounted) {
          toast(context, 'تمت الاستعادة');
          Navigator.pop(context);
        }
      });

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !busy,
        child: listPage('النسخ الاحتياطي', 'احفظ نسخة خارج التطبيق بانتظام', [
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: busy ? null : export, icon: const Icon(Icons.save_alt), label: const Text('حفظ نسخة احتياطية')),
          const SizedBox(height: 12),
          OutlinedButton.icon(onPressed: busy ? null : restore, icon: const Icon(Icons.restore), label: const Text('استعادة من ملف')),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('الملف غير مشفر ويحتوي أسماء العملاء وديونهم، فلا تشاركه مع غير الموثوقين.'),
          ),
          if (busy) const Center(child: CircularProgressIndicator()),
          if (copies.isNotEmpty) const Text('نسخ تلقائية داخل التطبيق (اضغط لحفظها خارجه)'),
          for (final f in copies)
            row(f.lastModifiedSync().toString().substring(0, 16),
                f.path.contains('before_restore') ? 'قبل استعادة' : 'قبل تحديث', 'حفظ', () => exportCopy(f)),
        ]),
      );
}
