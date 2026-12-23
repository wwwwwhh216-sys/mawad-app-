/// نسخة احتياطية من القاعدة قبل ترقيتها
import 'dart:io';
import 'package:sqflite/sqflite.dart';
import 'data.dart';

/// يفتح القاعدة كما هي دون إصدار، فلا تحدث أي ترقية
typedef RawOpen = Future<Database> Function(String path);

Future<int> _version(Database d) async => (await d.rawQuery('PRAGMA user_version')).first.values.first as int;

/// يرجع مسار النسخة، أو null إذا لا توجد قاعدة قديمة. يرمي خطأ إذا فشل النسخ فلا تتم الترقية.
Future<String?> backupBeforeUpgrade(String path, RawOpen openRaw) async {
  if (!await File(path).exists()) return null;
  final source = await openRaw(path);
  final int version;
  try {
    version = await _version(source);
    // يدمج ملف WAL إن وجد حتى تكون النسخة كاملة
    if (version > 0 && version < dbVersion) await source.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  } finally {
    await source.close();
  }
  if (version <= 0 || version >= dbVersion) return null;

  var target = '$path.v$version.bak';
  // لا نكتب فوق نسخة سابقة أبداً
  if (await File(target).exists()) target = '$path.v$version.${DateTime.now().millisecondsSinceEpoch}.bak';
  final temp = '$target.tmp';
  await File(path).copy(temp);
  final copy = await openRaw(temp);
  try {
    final check = (await copy.rawQuery('PRAGMA integrity_check')).first.values.first;
    if (check != 'ok' || await _version(copy) != version) throw StateError('النسخة الاحتياطية غير سليمة');
  } finally {
    await copy.close();
  }
  await File(temp).rename(target);
  return target;
}
