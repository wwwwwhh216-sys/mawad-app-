/// نسخة احتياطية من القاعدة قبل ترقيتها
import 'dart:io';
import 'dart:typed_data';
import 'package:sqflite/sqflite.dart';
import 'data.dart';

/// يفتح القاعدة كما هي دون إصدار، فلا تحدث أي ترقية
typedef RawOpen = Future<Database> Function(String path);

const _magic = 'SQLite format 3\u0000';

Future<int> _version(Database d) async => (await d.rawQuery('PRAGMA user_version')).first.values.first as int;

/// يرجع مسار النسخة، أو null إذا لا توجد قاعدة قديمة. يرمي خطأ إذا فشل النسخ فلا تتم الترقية.
Future<String?> backupBeforeUpgrade(String path, RawOpen openRaw) async {
  if (!await File(path).exists()) return null;
  final source = await openRaw(path);
  final int version;
  try {
    version = await _version(source);
  } finally {
    await source.close();
  }
  if (version <= 0 || version >= dbVersion) return null;

  var target = '$path.v$version.bak';
  // لا نكتب فوق نسخة سابقة أبداً
  if (await File(target).exists()) target = '$path.v$version.${DateTime.now().millisecondsSinceEpoch}.bak';
  await consistentCopy(path, target, openRaw);
  return target;
}

// ---------------- النسخ المتماسك (WAL و SHM) ----------------
/// الملفان اللذان يحملان بيانات. ملف shm فهرس مؤقت يعيد SQLite بناءه فلا يدخل في نسخة العمل.
const _dataSides = ['-wal', '-journal'];

/// ينسخ القاعدة وملفاتها إلى مجلد عمل، دون فتح الأصل
Future<Directory> _stage(String path, String workDir) async {
  final dir = Directory(workDir);
  if (await dir.exists()) await dir.delete(recursive: true); // ملفات قديمة قد تفسد النسخة
  await dir.create();
  await File(path).copy('${dir.path}/copy.db');
  for (final suffix in _dataSides) {
    final side = File('$path$suffix');
    if (await side.exists()) await side.copy('${dir.path}/copy.db$suffix');
  }
  return dir;
}

/// يدمج WAL في نسخة العمل ويفحصها. يرمي خطأ إذا كانت ناقصة أو تالفة.
/// ملاحظة: أندرويد قد يحذف الملف التالف عند فتحه وينشئ فارغاً، لذلك نتأكد من وجود جدول المواد.
Future<void> _verify(Directory dir, RawOpen openRaw, {bool startup = false}) async {
  final work = File('${dir.path}/copy.db');
  final size = await work.length();
  if (size > 0) {
    final head = await work.openRead(0, 16).fold<List<int>>([], (a, b) => a..addAll(b));
    if (String.fromCharCodes(head) != _magic) throw BackupError('ملف البيانات تالف');
  }
  final d = await openRaw(work.path);
  try {
    final merged = await d.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    if (merged.isNotEmpty && merged.first.values.first != 0) throw BackupError('تعذر دمج ملف WAL');
    final check = await d.rawQuery(startup ? 'PRAGMA quick_check' : 'PRAGMA integrity_check');
    if (check.first.values.first != 'ok') throw BackupError('ملف البيانات تالف');
    final app = await d.rawQuery("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'materials'");
    // عند التشغيل يسمح بقاعدة جديدة فارغة فقط
    if (app.isEmpty && !(startup && size <= 8192)) throw BackupError('لا توجد بيانات التطبيق في الملف');
  } finally {
    await d.close();
  }
  final wal = File('${work.path}-wal');
  if (await wal.exists() && await wal.length() > 0) throw BackupError('بقيت بيانات في ملف WAL');
}

/// نسخة في ملف واحد تشمل ما في WAL. الأصل لا يتغير.
Future<void> consistentCopy(String path, String target, RawOpen openRaw) async {
  final dir = await _stage(path, '$target.work');
  try {
    await _verify(dir, openRaw);
    await File('${dir.path}/copy.db').rename(target);
  } finally {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

/// يفحص نسخة من القاعدة قبل أن يفتح التطبيق الأصل بصلاحية الكتابة
Future<void> checkHealth(String path, RawOpen openRaw) async {
  final dir = await _stage(path, '$path.check.work');
  try {
    await _verify(dir, openRaw, startup: true);
  } finally {
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}

/// فتح التطبيق: فحص، ثم نسخة قبل الترقية، ثم الفتح
Future<Database> openSafely(String path, RawOpen openRaw, RawOpen openFull) async {
  if (await File(path).exists()) {
    await checkHealth(path, openRaw);
    await backupBeforeUpgrade(path, openRaw);
  } else {
    for (final suffix in _dataSides) {
      final side = File('$path$suffix');
      // إنشاء قاعدة جديدة هنا قد يمحو ما بقي
      if (await side.exists() && await side.length() > 0) throw BackupError('ملف البيانات الرئيسي مفقود');
    }
  }
  return openFull(path);
}

// ---------------- الإنقاذ ----------------
class Rescue {
  Rescue(this.name, this.bytes, this.verified);
  final String name;
  final Uint8List bytes;
  /// true: ملف قاعدة واحد سليم. false: أرشيف بالملفات الخام
  final bool verified;
}

/// لا يفتح الأصل أبداً. إن تعذر صنع نسخة سليمة يجمع كل الملفات كما هي.
Future<Rescue> rescueData(String path, RawOpen openRaw, String stamp) async {
  if (await File(path).exists()) {
    final target = '$path.rescue.tmp';
    try {
      await consistentCopy(path, target, openRaw);
      final bytes = await File(target).readAsBytes();
      await File(target).delete();
      return Rescue('mawad-rescue-$stamp.db', bytes, true);
    } catch (_) {
      // ننتقل للملفات الخام
    }
  }
  final files = <String, Uint8List>{};
  await for (final f in File(path).parent.list()) {
    if (f is! File) continue;
    final related = ['', '-wal', '-shm', '-journal'].any((x) => f.path == '$path$x') ||
        (f.path.startsWith(path) && f.path.endsWith('.bak'));
    if (related) files[f.uri.pathSegments.last] = await f.readAsBytes();
  }
  if (files.isEmpty) throw BackupError('لا توجد ملفات بيانات');
  return Rescue('mawad-rescue-$stamp.zip', storeZip(files), false);
}

/// أرشيف ZIP بدون ضغط
Uint8List storeZip(Map<String, Uint8List> files) {
  final table = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = c.isOdd ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
    return c;
  });
  int crc32(Uint8List data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = table[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return c ^ 0xFFFFFFFF;
  }

  Uint8List record(List<(int, int)> fields) {
    final out = BytesBuilder();
    for (final (value, size) in fields) {
      for (var i = 0; i < size; i++) {
        out.addByte((value >> (8 * i)) & 0xFF);
      }
    }
    return out.takeBytes();
  }

  final body = BytesBuilder(), index = BytesBuilder();
  for (final f in files.entries) {
    final name = f.key.codeUnits, crc = crc32(f.value), size = f.value.length, offset = body.length;
    final common = [(20, 2), (0, 2), (0, 2), (0, 2), (0x21, 2), (crc, 4), (size, 4), (size, 4), (name.length, 2), (0, 2)];
    body..add(record([(0x04034b50, 4), ...common]))..add(name)..add(f.value);
    index
      ..add(record([(0x02014b50, 4), (20, 2), ...common, (0, 2), (0, 2), (0, 2), (0, 4), (offset, 4)]))
      ..add(name);
  }
  final end = record([(0x06054b50, 4), (0, 2), (0, 2), (files.length, 2), (files.length, 2), (index.length, 4), (body.length, 4), (0, 2)]);
  return (BytesBuilder()..add(body.takeBytes())..add(index.toBytes())..add(end)).takeBytes();
}

// ---------------- النسخ اليدوي والاستعادة ----------------
class BackupError implements Exception {
  BackupError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// بايتات القاعدة المفتوحة بشكل متماسك: تنسخ الملفات أثناء منع الكتابة ثم تدمج في نسخة العمل
Future<Uint8List> snapshot(Database db, String path, RawOpen openRaw) async {
  final target = '$path.export.tmp';
  final dir = await db.transaction((t) => _stage(path, '$target.work'), exclusive: true);
  try {
    await _verify(dir, openRaw);
    return await File('${dir.path}/copy.db').readAsBytes();
  } finally {
    await dir.delete(recursive: true);
  }
}

/// الأعمدة التي يجب أن توجد، حسب إصدار القاعدة
const requiredSchema = <int, Map<String, List<String>>>{
  1: {'materials': ['id', 'name', 'unit', 'sale_price', 'archived']},
  2: {
    'materials': ['cost', 'stock', 'opening'],
    'invoices': ['id', 'type', 'party', 'credit', 'total', 'date'],
    'invoice_lines': ['invoice_id', 'material_id', 'qty', 'price', 'cost', 'total'],
  },
  4: {'payments': ['id', 'type', 'party', 'amount', 'date']},
  5: {
    'parties': ['name', 'phone'],
    'installments': ['id', 'party', 'amount', 'due', 'payment_id'],
    'adjustments': ['material_id', 'old_qty', 'new_qty', 'date'],
  },
  6: {
    'movements': ['material_id', 'kind', 'qty_before', 'qty_after', 'date'],
    'categories': ['name'],
    'units': ['name'],
  },
  7: {
    'customers': ['id', 'type', 'name', 'phone'],
    'invoices': ['party_id'],
    'payments': ['party_id'],
    'installments': ['party_id'],
    'invoice_lines': ['name', 'unit'],
  },
  8: {
    'materials': ['uuid', 'category_uuid', 'unit_uuid'],
    'customers': ['uuid'],
    'categories': ['uuid'],
    'units': ['uuid'],
    'invoices': ['uuid'],
    'invoice_lines': ['uuid'],
    'payments': ['uuid'],
    'installments': ['uuid'],
    'adjustments': ['uuid'],
    'movements': ['uuid'],
    'outbox': [
      'op_id', 'device_seq', 'type', 'schema_version', 'payload', 'created_at', 'state',
      'server_seq', 'user_id', 'attempts', 'error',
    ],
    'sync_state': [
      'id', 'store_id', 'device_id', 'device_code', 'last_server_seq', 'next_device_seq', 'status', 'lease_expires',
    ],
  },
};

class BackupInfo {
  BackupInfo(this.version, this.materials, this.invoices, this.payments, this.installments);
  final int version, materials, invoices, payments, installments;
}

/// يفحص ملفاً مؤقتاً ويرقيه للإصدار الحالي. لا يلمس البيانات الحالية.
/// [openFull] يفتح الملف مع الترقية.
Future<BackupInfo> prepareRestore(String temp, RawOpen openRaw, RawOpen openFull) async {
  await _removeSideFiles(temp);
  final file = File(temp);
  final head = await file.openRead(0, 16).fold<List<int>>([], (a, b) => a..addAll(b));
  if (String.fromCharCodes(head) != _magic) throw BackupError('الملف ليس نسخة احتياطية');
  try {
    var d = await openRaw(temp);
    final int version;
    try {
      final check = await d.rawQuery('PRAGMA integrity_check');
      if (check.first.values.first != 'ok') throw BackupError('الملف تالف');
      version = await _version(d);
      if (version > dbVersion) throw BackupError('النسخة من إصدار أحدث، حدّث التطبيق أولاً');
      if (version < 1) throw BackupError('الملف لا يخص هذا التطبيق');
      final extra = await d.rawQuery("SELECT name FROM sqlite_master WHERE type IN ('trigger', 'view')");
      if (extra.isNotEmpty) throw BackupError('الملف لا يخص هذا التطبيق');
      for (final level in requiredSchema.entries.where((e) => e.key <= version)) {
        for (final table in level.value.entries) {
          final have = {for (final c in await d.rawQuery('PRAGMA table_info(${table.key})')) c['name']};
          if (!table.value.every(have.contains)) throw BackupError('الملف ناقص أو لا يخص هذا التطبيق');
        }
      }
    } finally {
      await d.close();
    }
    d = await openFull(temp);
    try {
      if ((await d.rawQuery('PRAGMA foreign_key_check')).isNotEmpty) throw BackupError('بيانات الملف غير مترابطة');
      Future<int> count(String t) async => (await d.rawQuery('SELECT COUNT(*) FROM $t')).first.values.first as int;
      final info = BackupInfo(version, await count('materials'), await count('invoices'), await count('payments'), await count('installments'));
      await d.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      return info;
    } finally {
      await d.close();
    }
  } on BackupError {
    rethrow;
  } catch (_) {
    throw BackupError('تعذر قراءة الملف أو ترقيته');
  }
}

/// يستبدل القاعدة بالملف المفحوص ويرجع القاعدة المفتوحة. يبقي نسخة من الحالية، ويرجعها عند الفشل.
Future<Database> replaceDatabase(Database current, String path, String temp, RawOpen openRaw, RawOpen openFull) async {
  await current.close();
  final safety = '$path.before_restore.${DateTime.now().millisecondsSinceEpoch}.bak';
  try {
    await consistentCopy(path, safety, openRaw); // تشمل ما في WAL
    await _removeSideFiles(path);
    await File(temp).rename(path); // استبدال بخطوة واحدة
    return await openFull(path);
  } catch (e) {
    if (await File(safety).exists()) {
      await _removeSideFiles(path);
      await File(safety).copy(path);
    }
    throw RestoreFailed(await openFull(path));
  }
}

Future<void> _removeSideFiles(String path) async {
  for (final suffix in ['-wal', '-shm', '-journal']) {
    final side = File('$path$suffix');
    if (await side.exists()) await side.delete();
  }
}

/// فشلت الاستعادة والبيانات السابقة رجعت كما هي
class RestoreFailed implements Exception {
  RestoreFailed(this.db);
  final Database db;
}
