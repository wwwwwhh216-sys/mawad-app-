/// منطق قاعدة البيانات والحسابات (بدون واجهات) حتى يمكن اختباره
import 'dart:math';
import 'package:sqflite/sqflite.dart';

const dbVersion = 8;
const maxMoney = 1000000000, maxQty = 1000000000; // الكمية بأجزاء الألف
const defaultUnits = ['قطعة', 'متر', 'لفة', 'كيس', 'طن', 'متر مكعب'];
const defaultCats = ['شاشات وتلفزيونات', 'سخانات', 'مراوح ومبردات', 'خلاطات', 'أجهزة منزلية', 'وايرات وكهربائيات', 'أخرى'];

// ---------------- الأرقام ----------------
String group(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
String money(int v) => '${group(v)} د.ع';
String qtyText(int q) {
  final a = q.abs();
  final f = (a % 1000).toString().padLeft(3, '0').replaceAll(RegExp(r'0+$'), '');
  final s = f.isEmpty ? group(a ~/ 1000) : '${group(a ~/ 1000)}.$f';
  return q < 0 ? '-$s' : s;
}

int lineTotal(int qty, int price) => (qty * price + 500) ~/ 1000;

String latin(String s) {
  for (final set in ['٠١٢٣٤٥٦٧٨٩', '۰۱۲۳۴۵۶۷۸۹']) {
    for (var i = 0; i < 10; i++) {
      s = s.replaceAll(set[i], '$i');
    }
  }
  return s.trim();
}

/// توحيد الحروف العربية للبحث
String norm(String s) => latin(s)
    .toLowerCase()
    .replaceAll(RegExp('[أإآ]'), 'ا')
    .replaceAll('ة', 'ه')
    .replaceAll('ى', 'ي');

int? parseAmount(String s) {
  final v = int.tryParse(latin(s).replaceAll(RegExp(r'[,،٬\s]'), ''));
  return v == null || v < 0 || v > maxMoney ? null : v;
}

/// كمية بثلاث مراتب عشرية كحد أقصى، ترجع بأجزاء الألف
int? parseQty(String s) {
  final m = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$').firstMatch(latin(s).replaceAll('٫', '.'));
  if (m == null) return null;
  final v = int.parse(m[1]!) * 1000 + int.parse((m[2] ?? '').padRight(3, '0'));
  return v > maxQty ? null : v;
}

final _random = Random.secure();

/// معرّف ثابت عشوائي (UUID v4) لكل سجل، يُولَّد مرة واحدة ولا يتغير
String newUuid() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0F) | 0x40;
  b[8] = (b[8] & 0x3F) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

String now() => DateTime.now().toIso8601String();
String today() => now().substring(0, 10);
int sum(List<Map<String, Object?>> rows, String key) => rows.fold<int>(0, (s, r) => s + ((r[key] ?? 0) as int));

// ---------------- بناء وترقية القاعدة ----------------
Future<void> configureDb(Database d) => d.execute('PRAGMA foreign_keys = ON');

Future<void> createDb(Database d, int version) async {
  await d.execute('''
    CREATE TABLE materials(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL UNIQUE,
      unit TEXT NOT NULL,
      sale_price INTEGER NOT NULL CHECK(sale_price >= 0),
      archived INTEGER NOT NULL DEFAULT 0)''');
  await migrateDb(d, 1, version);
}

Future<void> migrateDb(Database d, int old, int version) async {
  if (old < 2) await upgrade2(d);
  if (old < 3) await upgrade3(d);
  if (old < 4) await upgrade4(d);
  if (old < 5) await upgrade5(d);
  if (old < 6) await upgrade6(d);
  if (old < 7 && version >= 7) await upgrade7(d);
  if (old < 8 && version >= 8) await upgrade8(d);
}

Future<void> upgrade2(Database d) async {
  await d.execute('''ALTER TABLE materials ADD COLUMN cost INTEGER NOT NULL DEFAULT 0''');
  await d.execute('''ALTER TABLE materials ADD COLUMN stock INTEGER NOT NULL DEFAULT 0 CHECK(stock >= 0)''');
  await d.execute('''ALTER TABLE materials ADD COLUMN opening INTEGER NOT NULL DEFAULT 0''');
  await d.execute('''
    CREATE TABLE invoices(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      type TEXT NOT NULL CHECK(type IN ('sale','purchase')),
      party TEXT NOT NULL,
      credit INTEGER NOT NULL,
      total INTEGER NOT NULL,
      date TEXT NOT NULL)''');
  await d.execute('''
    CREATE TABLE invoice_lines(
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      invoice_id INTEGER NOT NULL REFERENCES invoices(id),
      material_id INTEGER NOT NULL REFERENCES materials(id),
      qty INTEGER NOT NULL CHECK(qty > 0),
      price INTEGER NOT NULL,
      cost INTEGER NOT NULL,
      total INTEGER NOT NULL)''');
}

Future<void> upgrade3(Database d) async {
  for (final c in [
    "materials ADD COLUMN category TEXT NOT NULL DEFAULT 'أخرى'",
    "materials ADD COLUMN brand TEXT NOT NULL DEFAULT ''",
    "materials ADD COLUMN model TEXT NOT NULL DEFAULT ''",
    "materials ADD COLUMN barcode TEXT NOT NULL DEFAULT ''",
    "materials ADD COLUMN warranty INTEGER NOT NULL DEFAULT 0",
    "materials ADD COLUMN image BLOB",
    "invoice_lines ADD COLUMN serial TEXT NOT NULL DEFAULT ''",
    "invoice_lines ADD COLUMN warranty INTEGER NOT NULL DEFAULT 0",
  ]) {
    await d.execute('ALTER TABLE $c');
  }
}

Future<void> upgrade4(Database d) => d.execute('''
  CREATE TABLE payments(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    type TEXT NOT NULL CHECK(type IN ('sale','purchase')),
    party TEXT NOT NULL,
    amount INTEGER NOT NULL CHECK(amount > 0),
    date TEXT NOT NULL)''');

Future<void> upgrade5(Database d) async {
  for (final q in [
    "ALTER TABLE materials ADD COLUMN specs TEXT NOT NULL DEFAULT ''",
    "ALTER TABLE invoices ADD COLUMN note TEXT NOT NULL DEFAULT ''",
    "CREATE TABLE parties(name TEXT PRIMARY KEY, phone TEXT NOT NULL DEFAULT '')",
    "CREATE TABLE installments(id INTEGER PRIMARY KEY AUTOINCREMENT, party TEXT NOT NULL, amount INTEGER NOT NULL CHECK(amount > 0), due TEXT NOT NULL, payment_id INTEGER)",
    "CREATE TABLE adjustments(id INTEGER PRIMARY KEY AUTOINCREMENT, material_id INTEGER NOT NULL, old_qty INTEGER NOT NULL, new_qty INTEGER NOT NULL, date TEXT NOT NULL)",
  ]) {
    await d.execute(q);
  }
}

/// الإصدار 6: إضافة فقط، لا يحذف أي عمود أو سجل
const v6Sql = [
  "ALTER TABLE materials ADD COLUMN min_stock INTEGER NOT NULL DEFAULT 5000",
  "ALTER TABLE materials ADD COLUMN last_buy INTEGER NOT NULL DEFAULT 0",
  "ALTER TABLE invoices ADD COLUMN cancelled INTEGER NOT NULL DEFAULT 0",
  "ALTER TABLE payments ADD COLUMN cancelled INTEGER NOT NULL DEFAULT 0",
  "ALTER TABLE payments ADD COLUMN invoice_id INTEGER",
  "CREATE TABLE categories(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)",
  "CREATE TABLE units(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL UNIQUE)",
  "CREATE TABLE movements(id INTEGER PRIMARY KEY AUTOINCREMENT, material_id INTEGER NOT NULL, kind TEXT NOT NULL, qty_before INTEGER NOT NULL, qty_after INTEGER NOT NULL, invoice_id INTEGER, cost INTEGER, date TEXT NOT NULL)",
  "CREATE INDEX movements_material ON movements(material_id, id)",
];

const lastBuySql = '''UPDATE materials SET last_buy = COALESCE((
  SELECT l.price FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  WHERE i.type = 'purchase' AND l.material_id = materials.id ORDER BY l.id DESC LIMIT 1), cost)''';

const historySql = '''SELECT l.material_id AS mid, i.type AS kind, l.qty AS qty, i.id AS invoice_id, i.date AS date, 0 AS old_qty, 0 AS new_qty
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  UNION ALL SELECT material_id, 'adjust', 0, NULL, date, old_qty, new_qty FROM adjustments
  ORDER BY date''';

Future<void> upgrade6(Database d) async {
  for (final q in v6Sql) {
    await d.execute(q);
  }
  await d.execute(lastBuySql);
  for (final (table, column, defaults) in [('categories', 'category', defaultCats), ('units', 'unit', defaultUnits)]) {
    for (final n in defaults) {
      await d.insert(table, {'name': n}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await d.execute('INSERT OR IGNORE INTO $table(name) SELECT DISTINCT $column FROM materials');
  }
  final materials = await d.query('materials', columns: ['id', 'specs', 'brand', 'model', 'opening', 'stock', 'cost']);
  final history = await d.rawQuery(historySql);
  for (final m in materials) {
    // الماركة والموديل تنتقل للملاحظات، والأعمدة القديمة تبقى كما هي
    final brand = m['brand'] as String, model = m['model'] as String;
    final notes = [
      m['specs'] as String,
      if (brand.isNotEmpty) 'الماركة: $brand',
      if (model.isNotEmpty) 'الموديل: $model',
    ].where((x) => x.isNotEmpty).join('\n');
    await d.update('materials', {'specs': notes}, where: 'id = ?', whereArgs: [m['id']]);

    // إعادة بناء سجل الحركات من البيانات القديمة
    final id = m['id'] as int;
    var qty = m['opening'] as int;
    if (qty != 0) await _move(d, id, 'opening', 0, qty, date: '', legacy: true);
    for (final h in history.where((h) => h['mid'] == id)) {
      final kind = h['kind'] as String, date = h['date'] as String;
      final before = kind == 'adjust' ? h['old_qty'] as int : qty;
      if (before != qty) await _move(d, id, 'reconcile', qty, before, date: date, legacy: true);
      qty = kind == 'adjust' ? h['new_qty'] as int : before + (kind == 'sale' ? -1 : 1) * (h['qty'] as int);
      await _move(d, id, kind, before, qty, invoiceId: h['invoice_id'] as int?, date: date, legacy: true);
    }
    if (qty != m['stock']) await _move(d, id, 'reconcile', qty, m['stock'] as int, legacy: true);
    // نقطة أساس مؤكدة للكمية والمتوسط، ومنها يعاد الحساب عند الإلغاء
    await _move(d, id, 'base', m['stock'] as int, m['stock'] as int, cost: m['cost'] as int, legacy: true);
  }
}

/// الإصدار 7: معرّف ثابت لكل عميل/مجهز، واسم المادة كما كان وقت الفاتورة. إضافة فقط.
const v7Sql = [
  "CREATE TABLE customers(id INTEGER PRIMARY KEY AUTOINCREMENT, type TEXT NOT NULL, name TEXT NOT NULL, phone TEXT NOT NULL DEFAULT '', UNIQUE(type, name))",
  "ALTER TABLE invoices ADD COLUMN party_id INTEGER",
  "ALTER TABLE payments ADD COLUMN party_id INTEGER",
  "ALTER TABLE installments ADD COLUMN party_id INTEGER",
  "ALTER TABLE invoice_lines ADD COLUMN name TEXT NOT NULL DEFAULT ''",
  "ALTER TABLE invoice_lines ADD COLUMN unit TEXT NOT NULL DEFAULT ''",
  "CREATE INDEX invoices_party ON invoices(party_id)",
  "CREATE INDEX payments_party ON payments(party_id)",
  "CREATE INDEX lines_invoice ON invoice_lines(invoice_id)",
];

const v7Backfill = [
  '''INSERT OR IGNORE INTO customers(type, name)
     SELECT type, party FROM invoices WHERE party != ''
     UNION SELECT type, party FROM payments WHERE party != ''
     UNION SELECT 'sale', party FROM installments WHERE party != '' ''',
  "UPDATE customers SET phone = IFNULL((SELECT phone FROM parties p WHERE p.name = customers.name), '')",
  'UPDATE invoices SET party_id = (SELECT id FROM customers c WHERE c.type = invoices.type AND c.name = invoices.party)',
  'UPDATE payments SET party_id = (SELECT id FROM customers c WHERE c.type = payments.type AND c.name = payments.party)',
  "UPDATE installments SET party_id = (SELECT id FROM customers c WHERE c.type = 'sale' AND c.name = installments.party)",
  '''UPDATE invoice_lines SET
     name = IFNULL((SELECT CASE WHEN m.archived = 1 AND instr(m.name, ' (محذوفة ') > 0
              THEN substr(m.name, 1, instr(m.name, ' (محذوفة ') - 1) ELSE m.name END
            FROM materials m WHERE m.id = invoice_lines.material_id), ''),
     unit = IFNULL((SELECT unit FROM materials m WHERE m.id = invoice_lines.material_id), '')''',
];

Future<void> upgrade7(Database d) async {
  // نسخة تجريبية أولى من الإصدار 6 لم يكن فيها عمود الكلفة بسجل الحركات
  final columns = await d.rawQuery('PRAGMA table_info(movements)');
  if (!columns.any((c) => c['name'] == 'cost')) {
    await d.execute('ALTER TABLE movements ADD COLUMN cost INTEGER');
    for (final m in await d.query('materials', columns: ['id', 'stock', 'cost'])) {
      await _move(d, m['id'] as int, 'base', m['stock'] as int, m['stock'] as int, cost: m['cost'] as int, legacy: true);
    }
  }
  for (final q in [...v7Sql, ...v7Backfill]) {
    await d.execute(q);
  }
}

/// الإصدار 8: معرّفات ثابتة وجداول المزامنة (فارغة حتى ربط الجهاز). إضافة فقط.
/// تعمل داخل معاملة الترقية، فأي خطأ يرجع القاعدة كاملة للإصدار السابق.
const uuidTables = [
  'materials', 'customers', 'categories', 'units', 'invoices',
  'invoice_lines', 'payments', 'installments', 'adjustments', 'movements',
];

const materialLinksSql = '''UPDATE materials SET
  category_uuid = (SELECT uuid FROM categories c WHERE c.name = materials.category),
  unit_uuid = (SELECT uuid FROM units u WHERE u.name = materials.unit)''';

const v8Tables = [
  '''CREATE TABLE outbox(
    op_id TEXT NOT NULL PRIMARY KEY,
    device_seq INTEGER NOT NULL UNIQUE,
    type TEXT NOT NULL,
    schema_version INTEGER NOT NULL,
    payload TEXT NOT NULL,
    created_at TEXT NOT NULL,
    state TEXT NOT NULL DEFAULT 'pending' CHECK(state IN ('pending','sent','accepted','settled','held')),
    server_seq INTEGER,
    user_id TEXT,
    attempts INTEGER NOT NULL DEFAULT 0,
    error TEXT)''',
  '''CREATE TABLE sync_state(
    id INTEGER PRIMARY KEY CHECK(id = 1),
    store_id TEXT,
    device_id TEXT,
    device_code TEXT,
    last_server_seq INTEGER NOT NULL DEFAULT 0,
    next_device_seq INTEGER NOT NULL DEFAULT 1,
    status TEXT NOT NULL DEFAULT 'active' CHECK(status IN ('active','suspended')),
    lease_expires TEXT)''',
];

Future<void> upgrade8(Database d) async {
  for (final table in uuidTables) {
    await d.execute('ALTER TABLE $table ADD COLUMN uuid TEXT');
    final batch = d.batch();
    for (final r in await d.query(table, columns: ['id'])) {
      batch.update(table, {'uuid': newUuid()}, where: 'id = ?', whereArgs: [r['id']]);
    }
    await batch.commit(noResult: true);
    await d.execute('CREATE UNIQUE INDEX ${table}_uuid ON $table(uuid)');
  }
  await d.execute('ALTER TABLE materials ADD COLUMN category_uuid TEXT');
  await d.execute('ALTER TABLE materials ADD COLUMN unit_uuid TEXT');
  await d.execute(materialLinksSql);
  for (final q in v8Tables) {
    await d.execute(q);
  }
}

Future<void> _linkMaterial(DatabaseExecutor t, int id) => t.rawUpdate('$materialLinksSql WHERE id = ?', [id]);

// ---------------- العملاء والديون ----------------
/// يرجع معرّف العميل وينشئه عند الحاجة
Future<int?> customerId(DatabaseExecutor t, String type, String name, [String phone = '']) async {
  if (name.isEmpty) return null;
  final found = await t.query('customers', where: 'type = ? AND name = ?', whereArgs: [type, name]);
  final id = found.isEmpty ? await t.insert('customers', {'uuid': newUuid(), 'type': type, 'name': name}) : found.first['id'] as int;
  if (phone.trim().isNotEmpty) {
    await t.update('customers', {'phone': latin(phone)}, where: 'id = ?', whereArgs: [id]);
  }
  return id;
}

/// الاسم الجديد يظهر بالديون والأقساط، والفواتير القديمة تحتفظ بالاسم وقتها
Future<void> editCustomer(Database db, int id, String name, String phone) =>
    db.update('customers', {'name': name, 'phone': latin(phone)}, where: 'id = ?', whereArgs: [id]);

Future<void> addDebt(Database db, String name, String phone, int amount, String note) => db.transaction((t) async {
      final id = await customerId(t, 'sale', name, phone);
      await t.insert('invoices',
          {'uuid': newUuid(), 'type': 'sale', 'party': name, 'party_id': id, 'credit': 1, 'total': amount, 'note': note, 'date': now()});
    });

/// يلغى التسديد دون حذفه من القاعدة، وترجع أقساطه غير مدفوعة
Future<void> removePayment(Database db, int id) => db.transaction((t) async {
      await t.update('installments', {'payment_id': null}, where: 'payment_id = ?', whereArgs: [id]);
      await t.update('payments', {'cancelled': 1}, where: 'id = ?', whereArgs: [id]);
    });

Future<bool> deleteEntry(Database db, String table, String column, String name) => db.transaction((t) async {
      final used = await t.query('materials', columns: ['id'], where: '$column = ?', whereArgs: [name], limit: 1);
      final all = await t.query(table);
      if (used.isNotEmpty || all.length <= 1) return false;
      await t.delete(table, where: 'name = ?', whereArgs: [name]);
      return true;
    });

Future<void> _move(DatabaseExecutor t, int material, String kind, int before, int after, {int? invoiceId, int? cost, String? date, bool legacy = false}) =>
    t.insert('movements', {
      if (!legacy) 'uuid': newUuid(), // ترقيتا 6 و7 تسبقان وجود العمود
      'material_id': material, 'kind': kind, 'qty_before': before, 'qty_after': after,
      'invoice_id': invoiceId, 'cost': cost, 'date': date ?? now(),
    });

// ---------------- المواد ----------------
Future<Map<String, Object?>> materialById(DatabaseExecutor t, int id) async =>
    (await t.query('materials', where: 'id = ?', whereArgs: [id])).single;

Future<int> createMaterial(Database db, Map<String, Object?> data, int cost, int qty) =>
    db.transaction((t) async {
      final id = await t.insert('materials', {...data, 'uuid': newUuid(), 'cost': cost, 'last_buy': cost, 'stock': qty, 'opening': qty});
      await _linkMaterial(t, id);
      await _move(t, id, 'opening', 0, qty, cost: cost);
      return id;
    });

/// تعديل المادة. تغيير المتوسط يدوياً يُسجل حتى يبقى بعد أي إلغاء لاحق
Future<void> updateMaterial(Database db, int id, Map<String, Object?> data, int cost) => db.transaction((t) async {
      final old = await materialById(t, id);
      await t.update('materials', {...data, 'cost': cost}, where: 'id = ?', whereArgs: [id]);
      await _linkMaterial(t, id);
      final stock = old['stock'] as int;
      if (old['cost'] != cost) await _move(t, id, 'cost_edit', stock, stock, cost: cost);
    });

Future<void> adjustStock(Database db, int id, int qty) => db.transaction((t) async {
      final old = (await materialById(t, id))['stock'] as int;
      if (old == qty) return;
      await t.insert('adjustments', {'uuid': newUuid(), 'material_id': id, 'old_qty': old, 'new_qty': qty, 'date': now()});
      await t.update('materials', {'stock': qty}, where: 'id = ?', whereArgs: [id]);
      await _move(t, id, 'adjust', old, qty);
    });

/// table = categories أو units ، column = العمود المقابل في المواد
Future<void> renameEntry(Database db, String table, String column, String old, String name) =>
    db.transaction((t) async {
      await t.update(table, {'name': name}, where: 'name = ?', whereArgs: [old]);
      await t.update('materials', {column: name}, where: '$column = ?', whereArgs: [old]);
    });

// ---------------- الفواتير ----------------
class Line {
  Line(this.id, this.name, this.unit, this.qty, this.price, this.cost, {this.serial = '', this.warranty = 0});
  final int id, qty, price, cost, warranty;
  final String name, unit, serial;
  int get total => lineTotal(qty, price);
}

class StockError implements Exception {
  StockError(this.material);
  final String material;
}

Future<int> saveInvoice(Database db,
    {required bool sale, required List<Line> lines, String party = '', String phone = '', String note = '', bool credit = false, int down = 0}) {
  final total = lines.fold<int>(0, (s, l) => s + l.total);
  if (lines.isEmpty) throw ArgumentError('empty');
  if (credit && party.isEmpty) throw ArgumentError('party');
  if (down < 0 || (down > 0 && (!credit || down >= total))) throw ArgumentError('down');
  final type = sale ? 'sale' : 'purchase';
  return db.transaction((t) async {
    final pid = await customerId(t, type, party, phone);
    final inv = await t.insert('invoices', {
      'uuid': newUuid(), 'type': type, 'party': party, 'party_id': pid, 'note': note, 'credit': credit ? 1 : 0, 'total': total, 'date': now(),
    });
    for (final l in lines) {
      final m = await materialById(t, l.id);
      final stock = m['stock'] as int, oldCost = m['cost'] as int;
      if (sale && l.qty > stock) throw StockError(l.name); // يلغي العملية كلها
      final newStock = sale ? stock - l.qty : stock + l.qty;
      // متوسط الكلفة المرجح يتغير بالشراء فقط
      final cost = sale ? oldCost : _average(stock, oldCost, l.qty, l.price);
      await t.insert('invoice_lines', {
        'uuid': newUuid(), 'invoice_id': inv, 'material_id': l.id, 'name': m['name'], 'unit': m['unit'], 'qty': l.qty, 'price': l.price, 'cost': cost, 'total': l.total,
        'serial': l.serial, 'warranty': sale ? l.warranty : 0,
      });
      await t.update('materials', {'stock': newStock, 'cost': cost, if (!sale) 'last_buy': l.price},
          where: 'id = ?', whereArgs: [l.id]);
      await _move(t, l.id, type, stock, newStock, invoiceId: inv);
    }
    // الدفعة المقدمة تخص هذه الفاتورة ولا تطفي أقساط دين سابق
    if (down > 0) {
      await t.insert('payments', {'uuid': newUuid(), 'type': type, 'party': party, 'party_id': pid, 'amount': down, 'date': now(), 'invoice_id': inv});
    }
    return inv;
  });
}

/// المتوسط بعد دخول [qty] بسعر [price] على رصيد [stock] بكلفة [cost]
int _average(int stock, int cost, int qty, int price) {
  if (stock <= 0) return price;
  final n = stock + qty;
  return (stock * cost + qty * price + n ~/ 2) ~/ n;
}

/// إخراج بضاعة بسعرها من المتوسط (للفواتير الأقدم من التحديث فقط)
int _remove(int stock, int cost, int qty, int price) {
  final n = stock - qty, value = stock * cost - qty * price;
  return n > 0 && value > 0 ? (value + n ~/ 2) ~/ n : cost;
}

class CancelEffect {
  CancelEffect(this.materialId, this.name, this.stock, this.newStock, this.cost, this.newCost, this.lastBuy,
      {this.sales = 0, this.costDiff = 0, this.estimated = false, this.consumed = false, this.adjusted = false});
  final int materialId, stock, newStock, cost, newCost, lastBuy;
  final String name;
  /// عدد بنود البيع اللاحقة التي كلفتها المسجلة تختلف عن الصحيحة، ومجموع الفرق
  final int sales, costDiff;
  final bool estimated, consumed, adjusted;
}

/// يحسب أثر الإلغاء على كل مادة دون تغيير أي شيء.
/// المتوسط يعاد حسابه من نقطة الأساس كأن الفاتورة الملغاة لم تحدث.
Future<List<CancelEffect>> planCancel(DatabaseExecutor t, int id) async {
  final inv = (await t.query('invoices', where: 'id = ?', whereArgs: [id])).single;
  if (inv['cancelled'] == 1) return [];
  final sale = inv['type'] == 'sale';
  final dropped = {
    id,
    for (final x in await t.query('invoices', columns: ['id'], where: 'cancelled = 1')) x['id'] as int,
  };
  final own = await t.query('invoice_lines', where: 'invoice_id = ?', whereArgs: [id], orderBy: 'id');
  final result = <CancelEffect>[];
  for (final mid in {for (final l in own) l['material_id'] as int}) {
    final m = await materialById(t, mid);
    final name = m['name'] as String, stock = m['stock'] as int, cost = m['cost'] as int;
    final mine = own.where((l) => l['material_id'] == mid).toList();
    final qty = mine.fold<int>(0, (s, l) => s + (l['qty'] as int));
    final newStock = sale ? stock + qty : stock - qty;
    if (newStock < 0) throw StockError(name);

    final moves = await t.query('movements', where: 'material_id = ?', whereArgs: [mid], orderBy: 'id');
    final baseAt = moves.indexWhere((h) => h['kind'] == 'base' || (h['kind'] == 'opening' && h['cost'] != null));
    final base = moves[baseAt];
    final after = moves.sublist(baseAt + 1);
    final target = after.indexWhere((h) => h['invoice_id'] == id);
    final lines = await t.query('invoice_lines', where: 'material_id = ?', whereArgs: [mid], orderBy: 'id');

    var newCost = cost, estimated = false, consumed = false, adjusted = false;
    var sales = 0, costDiff = 0;
    if (target < 0) {
      // فاتورة أقدم من التحديث: لا يوجد سجل كاف لإعادة الحساب
      var s = stock;
      for (final l in mine.reversed) {
        final q = l['qty'] as int;
        newCost = sale ? _average(s, newCost, q, l['cost'] as int) : _remove(s, newCost, q, l['price'] as int);
        s += sale ? q : -q;
      }
      estimated = !sale;
    } else {
      // الفواتير التي دخلت بعد نقطة الأساس
      final recent = {
        for (final h in after)
          if (h['kind'] == 'sale' || h['kind'] == 'purchase') h['invoice_id'] as int
      };
      final queue = <int, List<Map<String, Object?>>>{};
      final back = <int, List<Map<String, Object?>>>{};
      for (final l in lines) {
        (queue[l['invoice_id'] as int] ??= []).add(l);
        (back[l['invoice_id'] as int] ??= []).insert(0, l);
      }
      var s = base['qty_after'] as int, c = base['cost'] as int;
      for (var i = 0; i < after.length; i++) {
        final h = after[i];
        final kind = h['kind'] as String, other = h['invoice_id'] as int?;
        final d = (h['qty_after'] as int) - (h['qty_before'] as int);
        if (kind == 'purchase' || kind == 'sale') {
          final l = queue[other!]!.removeAt(0);
          if (dropped.contains(other)) continue;
          if (kind == 'purchase') {
            c = _average(s, c, d, l['price'] as int);
          } else if (i > target && !sale) {
            final diff = lineTotal(l['qty'] as int, l['cost'] as int) - lineTotal(l['qty'] as int, c);
            if (diff != 0) {
              sales++;
              costDiff += diff;
            }
          }
        } else if (kind == 'cancel_sale' || kind == 'cancel_purchase') {
          if (recent.contains(other)) continue; // أصلها لم يُحسب أساساً
          final l = back[other!]!.removeAt(0);
          c = kind == 'cancel_sale'
              ? _average(s, c, d, l['cost'] as int)
              : _remove(s, c, -d, l['price'] as int);
        } else if (kind == 'cost_edit') {
          c = h['cost'] as int;
        } else if (kind == 'adjust' && i > target) {
          adjusted = true;
        }
        s += d;
        if (s < 0) consumed = true;
      }
      newCost = c;
    }

    var lastBuy = m['last_buy'] as int;
    if (!sale) {
      final others = await t.rawQuery(
          '''SELECT l.price FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
             WHERE l.material_id = ? AND i.type = 'purchase' AND i.cancelled = 0 AND i.id != ?
             ORDER BY l.id DESC LIMIT 1''',
          [mid, id]);
      lastBuy = others.isNotEmpty ? others.first['price'] as int : (target < 0 ? newCost : base['cost'] as int);
    }
    result.add(CancelEffect(mid, name, stock, newStock, cost, newCost, lastBuy,
        sales: sales, costDiff: costDiff, estimated: estimated, consumed: consumed, adjusted: adjusted));
  }
  return result;
}

/// إلغاء فاتورة: تبقى بالسجل وتنعكس حركة المخزون. كلف المبيعات السابقة لا تتغير.
Future<void> cancelInvoice(Database db, int id) => db.transaction((t) async {
      final inv = (await t.query('invoices', where: 'id = ?', whereArgs: [id])).single;
      if (inv['cancelled'] == 1) return;
      final sale = inv['type'] == 'sale';
      final effects = await planCancel(t, id);
      final lines = await t.query('invoice_lines', where: 'invoice_id = ?', whereArgs: [id], orderBy: 'id DESC');
      for (final e in effects) {
        var stock = e.stock;
        for (final l in lines.where((l) => l['material_id'] == e.materialId)) {
          final next = stock + (sale ? 1 : -1) * (l['qty'] as int);
          await _move(t, e.materialId, sale ? 'cancel_sale' : 'cancel_purchase', stock, next, invoiceId: id);
          stock = next;
        }
        await t.update('materials', {'stock': e.newStock, 'cost': e.newCost, 'last_buy': e.lastBuy},
            where: 'id = ?', whereArgs: [e.materialId]);
      }
      await t.update('invoices', {'cancelled': 1}, where: 'id = ?', whereArgs: [id]);
      await t.update('payments', {'cancelled': 1}, where: 'invoice_id = ?', whereArgs: [id]);
      if (sale && inv['credit'] == 1) await _trimInstallments(t, inv['party_id'] as int);
    });

/// حتى لا تبقى أقساط أكبر من الدين بعد الإلغاء (الأبعد موعداً أولاً)
Future<void> _trimInstallments(DatabaseExecutor t, int party) async {
  final balance = sum(await t.rawQuery(ledgerSql, [party, party]), 'amount');
  final due = await t.query('installments', where: 'party_id = ? AND payment_id IS NULL', whereArgs: [party], orderBy: 'due DESC, id DESC');
  var excess = sum(due, 'amount') - (balance < 0 ? 0 : balance);
  for (final x in due) {
    if (excess <= 0) break;
    final a = x['amount'] as int;
    if (a <= excess) {
      await t.delete('installments', where: 'id = ?', whereArgs: [x['id']]);
    } else {
      await t.update('installments', {'amount': a - excess}, where: 'id = ?', whereArgs: [x['id']]);
    }
    excess -= a;
  }
}

/// يسجل التسديد ويطفي أقساط الزبون بنفس المبلغ (الأقدم أولاً)
Future<void> addPayment(Database db, int party, int amount, [int? first]) =>
    db.transaction((t) async {
      final c = (await t.query('customers', where: 'id = ?', whereArgs: [party])).single;
      final type = c['type'] as String, name = c['name'] as String;
      final id = await t.insert('payments', {'uuid': newUuid(), 'type': type, 'party': name, 'party_id': party, 'amount': amount, 'date': now()});
      if (type != 'sale') return;
      var left = amount;
      final due = await t.query('installments',
          where: 'party_id = ? AND payment_id IS NULL', whereArgs: [party], orderBy: 'id != ${first ?? -1}, due, id');
      for (final x in due) {
        if (left <= 0) break;
        final a = x['amount'] as int;
        if (a <= left) {
          await t.update('installments', {'payment_id': id}, where: 'id = ?', whereArgs: [x['id']]);
          left -= a;
        } else {
          await t.update('installments', {'amount': a - left}, where: 'id = ?', whereArgs: [x['id']]);
          await t.insert('installments', {'uuid': newUuid(), 'party': name, 'party_id': party, 'amount': left, 'due': x['due'], 'payment_id': id});
          left = 0;
        }
      }
    });

// ---------------- الاستعلامات ----------------
const balancesSql = '''SELECT c.id AS party_id, c.name AS party, SUM(x.amount) AS bal FROM (
  SELECT party_id, total AS amount FROM invoices WHERE credit = 1 AND cancelled = 0 AND type = ?
  UNION ALL SELECT party_id, -amount FROM payments WHERE cancelled = 0 AND type = ?
) x JOIN customers c ON c.id = x.party_id GROUP BY c.id ORDER BY bal DESC''';

const ledgerSql = '''SELECT date, total AS amount, COALESCE((
    SELECT group_concat(l.name, '، ') FROM invoice_lines l WHERE l.invoice_id = i.id), 'دين')
    || CASE WHEN note = '' THEN '' ELSE ' - ' || note END AS info
  FROM invoices i WHERE credit = 1 AND cancelled = 0 AND party_id = ?
  UNION ALL SELECT date, -amount, CASE WHEN invoice_id IS NULL THEN 'تسديد' ELSE 'دفعة مقدمة' END
  FROM payments WHERE cancelled = 0 AND party_id = ?
  ORDER BY date DESC''';

const daySql = '''SELECT i.id, i.party, i.credit, i.total, i.date,
    group_concat(l.name, '، ') AS info,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoices i JOIN invoice_lines l ON l.invoice_id = i.id
  WHERE i.cancelled = 0 AND i.type = ? AND substr(i.date, 1, ?) = ?
  GROUP BY i.id ORDER BY i.date DESC''';

const monthProfitSql = '''SELECT substr(i.date, 1, 7) AS k, SUM(l.total) AS total,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  WHERE i.cancelled = 0 AND i.type = 'sale' GROUP BY k ORDER BY k DESC''';

const materialProfitSql = '''SELECT m.name AS k, SUM(l.total) AS total,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  JOIN materials m ON m.id = l.material_id
  WHERE i.cancelled = 0 AND i.type = 'sale' GROUP BY m.id ORDER BY profit DESC''';

// ---------------- التقارير (بين تاريخين yyyy-MM-dd) ----------------
/// فواتير فيها مواد فقط، فالدين المسجل يدوياً لا يعتبر مبيعاً
const reportInvoicesSql = '''SELECT IFNULL(SUM(total), 0) AS total,
    IFNULL(SUM(CASE WHEN credit = 1 THEN total ELSE 0 END), 0) AS credit, COUNT(*) AS n
  FROM invoices i WHERE cancelled = 0 AND type = ? AND substr(date, 1, 10) BETWEEN ? AND ?
    AND EXISTS (SELECT 1 FROM invoice_lines l WHERE l.invoice_id = i.id)''';

/// الربح من بنود البيع فقط، فلا يُحتسب التسديد مرة ثانية
const reportProfitSql = '''SELECT IFNULL(SUM(l.total - (l.qty * l.cost + 500) / 1000), 0) AS profit
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  WHERE i.cancelled = 0 AND i.type = 'sale' AND substr(i.date, 1, 10) BETWEEN ? AND ?''';

const reportPaymentsSql = '''SELECT IFNULL(SUM(amount), 0) AS total FROM payments
  WHERE cancelled = 0 AND type = ? AND substr(date, 1, 10) BETWEEN ? AND ?''';

const reportTopSql = '''SELECT m.name AS name, m.unit AS unit, SUM(l.qty) AS qty, SUM(l.total) AS total,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id JOIN materials m ON m.id = l.material_id
  WHERE i.cancelled = 0 AND i.type = 'sale' AND substr(i.date, 1, 10) BETWEEN ? AND ?
  GROUP BY m.id ORDER BY total DESC LIMIT 20''';

class Report {
  Report(this.sales, this.salesCredit, this.salesCount, this.purchases, this.purchasesCredit, this.purchasesCount,
      this.profit, this.received, this.paid, this.top);
  final int sales, salesCredit, salesCount, purchases, purchasesCredit, purchasesCount, profit, received, paid;
  final List<Map<String, Object?>> top;
}

Future<Report> report(Database db, String from, String to) async {
  Future<Map<String, Object?>> one(String sql, List<Object?> args) async => (await db.rawQuery(sql, args)).first;
  final s = await one(reportInvoicesSql, ['sale', from, to]);
  final p = await one(reportInvoicesSql, ['purchase', from, to]);
  return Report(
    s['total'] as int, s['credit'] as int, s['n'] as int,
    p['total'] as int, p['credit'] as int, p['n'] as int,
    (await one(reportProfitSql, [from, to]))['profit'] as int,
    (await one(reportPaymentsSql, ['sale', from, to]))['total'] as int,
    (await one(reportPaymentsSql, ['purchase', from, to]))['total'] as int,
    await db.rawQuery(reportTopSql, [from, to]),
  );
}

/// صافي النقد المسجل منذ البداية: بيع نقدي وتسديدات الزبائن ناقص شراء نقدي وتسديدات المجهزين.
/// ليس رصيد صندوق: لا يشمل رصيداً افتتاحياً ولا مصاريف. قراءة فقط.
const cashNetSql = '''SELECT
  IFNULL((SELECT SUM(CASE WHEN type = 'sale' THEN total ELSE -total END) FROM invoices WHERE cancelled = 0 AND credit = 0), 0)
  + IFNULL((SELECT SUM(CASE WHEN type = 'sale' THEN amount ELSE -amount END) FROM payments WHERE cancelled = 0), 0) AS net''';
