/// منطق قاعدة البيانات والحسابات (بدون واجهات) حتى يمكن اختباره
import 'package:sqflite/sqflite.dart';

const dbVersion = 6;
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
    if (qty != 0) await _move(d, id, 'opening', 0, qty, date: '');
    for (final h in history.where((h) => h['mid'] == id)) {
      final kind = h['kind'] as String, date = h['date'] as String;
      final before = kind == 'adjust' ? h['old_qty'] as int : qty;
      if (before != qty) await _move(d, id, 'reconcile', qty, before, date: date);
      qty = kind == 'adjust' ? h['new_qty'] as int : before + (kind == 'sale' ? -1 : 1) * (h['qty'] as int);
      await _move(d, id, kind, before, qty, invoiceId: h['invoice_id'] as int?, date: date);
    }
    if (qty != m['stock']) await _move(d, id, 'reconcile', qty, m['stock'] as int);
    // نقطة أساس مؤكدة للكمية والمتوسط، ومنها يعاد الحساب عند الإلغاء
    await _move(d, id, 'base', m['stock'] as int, m['stock'] as int, cost: m['cost'] as int);
  }
}

Future<void> _move(DatabaseExecutor t, int material, String kind, int before, int after, {int? invoiceId, int? cost, String? date}) =>
    t.insert('movements', {
      'material_id': material, 'kind': kind, 'qty_before': before, 'qty_after': after,
      'invoice_id': invoiceId, 'cost': cost, 'date': date ?? now(),
    });

// ---------------- المواد ----------------
Future<Map<String, Object?>> materialById(DatabaseExecutor t, int id) async =>
    (await t.query('materials', where: 'id = ?', whereArgs: [id])).single;

Future<int> createMaterial(Database db, Map<String, Object?> data, int cost, int qty) =>
    db.transaction((t) async {
      final id = await t.insert('materials', {...data, 'cost': cost, 'last_buy': cost, 'stock': qty, 'opening': qty});
      await _move(t, id, 'opening', 0, qty, cost: cost);
      return id;
    });

/// تعديل المادة. تغيير المتوسط يدوياً يُسجل حتى يبقى بعد أي إلغاء لاحق
Future<void> updateMaterial(Database db, int id, Map<String, Object?> data, int cost) => db.transaction((t) async {
      final old = await materialById(t, id);
      await t.update('materials', {...data, 'cost': cost}, where: 'id = ?', whereArgs: [id]);
      final stock = old['stock'] as int;
      if (old['cost'] != cost) await _move(t, id, 'cost_edit', stock, stock, cost: cost);
    });

Future<void> adjustStock(Database db, int id, int qty) => db.transaction((t) async {
      final old = (await materialById(t, id))['stock'] as int;
      if (old == qty) return;
      await t.insert('adjustments', {'material_id': id, 'old_qty': old, 'new_qty': qty, 'date': now()});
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

Future<void> savePhone(DatabaseExecutor t, String name, String phone) async {
  if (name.isEmpty || phone.trim().isEmpty) return;
  await t.insert('parties', {'name': name, 'phone': latin(phone)}, conflictAlgorithm: ConflictAlgorithm.replace);
}

Future<int> saveInvoice(Database db,
    {required bool sale, required List<Line> lines, String party = '', String phone = '', String note = '', bool credit = false, int down = 0}) {
  final total = lines.fold<int>(0, (s, l) => s + l.total);
  if (lines.isEmpty) throw ArgumentError('empty');
  if (credit && party.isEmpty) throw ArgumentError('party');
  if (down < 0 || (down > 0 && (!credit || down >= total))) throw ArgumentError('down');
  final type = sale ? 'sale' : 'purchase';
  return db.transaction((t) async {
    final inv = await t.insert('invoices',
        {'type': type, 'party': party, 'note': note, 'credit': credit ? 1 : 0, 'total': total, 'date': now()});
    await savePhone(t, party, phone);
    for (final l in lines) {
      final m = await materialById(t, l.id);
      final stock = m['stock'] as int, oldCost = m['cost'] as int;
      if (sale && l.qty > stock) throw StockError(l.name); // يلغي العملية كلها
      final newStock = sale ? stock - l.qty : stock + l.qty;
      // متوسط الكلفة المرجح يتغير بالشراء فقط
      final cost = sale ? oldCost : _average(stock, oldCost, l.qty, l.price);
      await t.insert('invoice_lines', {
        'invoice_id': inv, 'material_id': l.id, 'qty': l.qty, 'price': l.price, 'cost': cost, 'total': l.total,
        'serial': l.serial, 'warranty': sale ? l.warranty : 0,
      });
      await t.update('materials', {'stock': newStock, 'cost': cost, if (!sale) 'last_buy': l.price},
          where: 'id = ?', whereArgs: [l.id]);
      await _move(t, l.id, type, stock, newStock, invoiceId: inv);
    }
    // الدفعة المقدمة تخص هذه الفاتورة ولا تطفي أقساط دين سابق
    if (down > 0) {
      await t.insert('payments', {'type': type, 'party': party, 'amount': down, 'date': now(), 'invoice_id': inv});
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
      if (sale && inv['credit'] == 1) await _trimInstallments(t, inv['party'] as String);
    });

/// حتى لا تبقى أقساط أكبر من الدين بعد الإلغاء (الأبعد موعداً أولاً)
Future<void> _trimInstallments(DatabaseExecutor t, String party) async {
  final balance = sum(await t.rawQuery(ledgerSql, ['sale', party, 'sale', party]), 'amount');
  final due = await t.query('installments', where: 'party = ? AND payment_id IS NULL', whereArgs: [party], orderBy: 'due DESC, id DESC');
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
Future<void> addPayment(Database db, String type, String party, int amount, [int? first]) =>
    db.transaction((t) async {
      final id = await t.insert('payments', {'type': type, 'party': party, 'amount': amount, 'date': now()});
      if (type != 'sale') return;
      var left = amount;
      final due = await t.query('installments',
          where: 'party = ? AND payment_id IS NULL', whereArgs: [party], orderBy: 'id != ${first ?? -1}, due, id');
      for (final x in due) {
        if (left <= 0) break;
        final a = x['amount'] as int;
        if (a <= left) {
          await t.update('installments', {'payment_id': id}, where: 'id = ?', whereArgs: [x['id']]);
          left -= a;
        } else {
          await t.update('installments', {'amount': a - left}, where: 'id = ?', whereArgs: [x['id']]);
          await t.insert('installments', {'party': party, 'amount': left, 'due': x['due'], 'payment_id': id});
          left = 0;
        }
      }
    });

// ---------------- الاستعلامات ----------------
const balancesSql = '''SELECT party, SUM(amount) AS bal FROM (
  SELECT party, total AS amount FROM invoices WHERE credit = 1 AND cancelled = 0 AND type = ?
  UNION ALL SELECT party, -amount FROM payments WHERE cancelled = 0 AND type = ?
) GROUP BY party ORDER BY bal DESC''';

const ledgerSql = '''SELECT date, total AS amount, COALESCE((
    SELECT group_concat(m.name, '، ') FROM invoice_lines l
    JOIN materials m ON m.id = l.material_id WHERE l.invoice_id = i.id), 'دين')
    || CASE WHEN note = '' THEN '' ELSE ' - ' || note END AS info
  FROM invoices i WHERE credit = 1 AND cancelled = 0 AND type = ? AND party = ?
  UNION ALL SELECT date, -amount, CASE WHEN invoice_id IS NULL THEN 'تسديد' ELSE 'دفعة مقدمة' END
  FROM payments WHERE cancelled = 0 AND type = ? AND party = ?
  ORDER BY date DESC''';

const daySql = '''SELECT i.id, i.party, i.credit, i.total, i.date,
    group_concat(m.name, '، ') AS info,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoices i JOIN invoice_lines l ON l.invoice_id = i.id
  JOIN materials m ON m.id = l.material_id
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
