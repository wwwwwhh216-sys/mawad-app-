import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

late final Database db;
const units = ['قطعة', 'متر', 'لفة', 'كيس', 'طن', 'متر مكعب'];
const cats = ['شاشات وتلفزيونات', 'سخانات', 'مراوح ومبردات', 'خلاطات', 'أجهزة منزلية', 'وايرات وكهربائيات', 'أخرى'];
const navy = Color(0xFF10263F), gold = Color(0xFFD99A2B);
const maxMoney = 1000000000, maxQty = 1000000000; // الكمية بأجزاء الألف

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await openDatabase(
    p.join(await getDatabasesPath(), 'mawad.db'),
    version: 5,
    onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
    onCreate: (d, _) async {
      await d.execute('''
        CREATE TABLE materials(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT NOT NULL UNIQUE,
          unit TEXT NOT NULL,
          sale_price INTEGER NOT NULL CHECK(sale_price >= 0),
          archived INTEGER NOT NULL DEFAULT 0)''');
      await upgrade(d);
      await upgrade3(d);
      await upgrade4(d);
      await upgrade5(d);
    },
    onUpgrade: (d, old, _) async {
      if (old < 2) await upgrade(d);
      if (old < 3) await upgrade3(d);
      if (old < 4) await upgrade4(d);
      if (old < 5) await upgrade5(d);
    },
  );
  runApp(const App());
}

/// الإصدار 2: يضيف ولا يحذف أي بيانات قديمة
Future<void> upgrade(Database d) async {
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

/// الإصدار 3: حقول الأجهزة، بدون حذف أي شي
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

/// الإصدار 4: جدول التسديدات
Future<void> upgrade4(Database d) => d.execute('''
  CREATE TABLE payments(
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    type TEXT NOT NULL CHECK(type IN ('sale','purchase')),
    party TEXT NOT NULL,
    amount INTEGER NOT NULL CHECK(amount > 0),
    date TEXT NOT NULL)''');

const balancesSql = '''SELECT party, SUM(amount) AS bal FROM (
  SELECT party, total AS amount FROM invoices WHERE credit = 1 AND type = ?
  UNION ALL SELECT party, -amount FROM payments WHERE type = ?
) GROUP BY party ORDER BY bal DESC''';

const ledgerSql = '''SELECT date, total AS amount, COALESCE((
    SELECT group_concat(m.name, '، ') FROM invoice_lines l
    JOIN materials m ON m.id = l.material_id WHERE l.invoice_id = i.id), 'دين')
    || CASE WHEN note = '' THEN '' ELSE ' - ' || note END AS info
  FROM invoices i WHERE credit = 1 AND type = ? AND party = ?
  UNION ALL SELECT date, -amount, 'تسديد' FROM payments WHERE type = ? AND party = ?
  ORDER BY date DESC''';

/// الإصدار 5: أقساط وهواتف وملاحظات وتعديل الكميات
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

const daySql = '''SELECT i.id, i.party, i.credit, i.total, i.date,
    group_concat(m.name, '، ') AS info,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoices i JOIN invoice_lines l ON l.invoice_id = i.id
  JOIN materials m ON m.id = l.material_id
  WHERE i.type = ? AND substr(i.date, 1, ?) = ?
  GROUP BY i.id ORDER BY i.date DESC''';

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar', 'IQ'),
        supportedLocales: const [Locale('ar', 'IQ')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: navy, primary: navy, secondary: gold),
          scaffoldBackgroundColor: const Color(0xFFF3F4F7),
          appBarTheme: const AppBarTheme(backgroundColor: navy, foregroundColor: Colors.white),
          inputDecorationTheme: InputDecorationTheme(
              filled: true, fillColor: Colors.white,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14))),
          filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(minimumSize: const Size(64, 52))),
        ),
        home: const HomePage(),
      );
}

String group(int v) => v.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
String money(int v) => '${group(v)} د.ع';
String qtyText(int q) {
  final f = (q % 1000).toString().padLeft(3, '0').replaceAll(RegExp(r'0+$'), '');
  return f.isEmpty ? group(q ~/ 1000) : '${group(q ~/ 1000)}.$f';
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

/// يقبل الأرقام العربية والفواصل
int? parseAmount(String s) {
  final v = int.tryParse(latin(s).replaceAll(RegExp(r'[,،٬\s]'), ''));
  return v == null || v < 0 || v > maxMoney ? null : v;
}

/// كمية بثلاث مراتب عشرية كحد أقصى، ترجع بأجزاء الألف
int? parseQty(String s) {
  final m = RegExp(r'^(\d{1,7})(?:\.(\d{1,3}))?$')
      .firstMatch(latin(s).replaceAll('٫', '.'));
  if (m == null) return null;
  final v = int.parse(m[1]!) * 1000 + int.parse((m[2] ?? '').padRight(3, '0'));
  return v > maxQty ? null : v;
}

void open(BuildContext c, Widget page) =>
    Navigator.push(c, MaterialPageRoute(builder: (_) => page));

void toast(BuildContext c, String m) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

Widget field(TextEditingController c, String label, {bool number = true}) =>
    Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
          controller: c,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : TextInputType.text,
          decoration: InputDecoration(labelText: label)),
    );

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int sales = 0, profit = 0, debts = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.rawQuery(daySql, ['sale', 10, today()]);
    final d = await db.rawQuery(balancesSql, ['sale', 'sale']);
    if (!mounted) return;
    setState(() {
      sales = sum(r, 'total');
      profit = sum(r, 'profit');
      debts = sum(d, 'bal');
    });
  }

  @override
  Widget build(BuildContext context) {
    Widget tile(IconData icon, String title, Color color, Widget page) => Card(
          color: Colors.white,
          child: InkWell(
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => page));
              load();
            },
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              CircleAvatar(radius: 24, backgroundColor: color, child: Icon(icon, color: Colors.white)),
              const SizedBox(height: 8),
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ]),
          ),
        );
    Widget stat(String t, int v) => Expanded(
          child: Column(children: [
            Text(t, style: const TextStyle(color: Colors.white70)),
            FittedBox(child: Text(money(v), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
          ]),
        );
    const green = Color(0xFF0F7B5F), blue = Color(0xFF1F5C99), amber = Color(0xFFB7791F), red = Color(0xFF9B2C2C);
    return Scaffold(
      appBar: AppBar(title: const Text('إدارة المخزن'), centerTitle: true),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(18)),
          child: Row(children: [stat('مبيعات اليوم', sales), stat('ربح اليوم', profit), stat('ديون الزبائن', debts)]),
        ),
        const SizedBox(height: 8),
        GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2, childAspectRatio: 1.5,
            children: [
              tile(Icons.point_of_sale, 'بيع جديد', green, const InvoicePage(sale: true)),
              tile(Icons.local_shipping, 'شراء جديد', blue, const InvoicePage(sale: false)),
              tile(Icons.add_box, 'إضافة مادة', amber, const MaterialForm()),
              tile(Icons.inventory_2, 'المخزن', navy, const MaterialsPage()),
              tile(Icons.receipt_long, 'مبيعات اليوم', green, const DayPage('sale')),
              tile(Icons.shopping_bag, 'مشتريات اليوم', blue, const DayPage('purchase')),
              tile(Icons.trending_up, 'ربح اليوم', amber, const ProfitPage()),
              tile(Icons.bar_chart, 'الأرباح', green, const ProfitsPage()),
              tile(Icons.account_balance_wallet, 'ديون الزبائن', red, const DebtsPage()),
              tile(Icons.calendar_month, 'الأقساط', red, const InstallmentsPage()),
              tile(Icons.payments, 'التسديد', green, const PaymentsPage()),
            ]),
      ]),
    );
  }
}

Widget thumb(Object? image) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: image == null
        ? Container(width: 56, height: 56, color: const Color(0xFFE5E9F0), child: const Icon(Icons.devices_other, color: navy))
        : Image.memory(image as Uint8List, width: 56, height: 56, fit: BoxFit.cover, gaplessPlayback: true));

/// شاشة المواد، وتستعمل أيضاً لاختيار مادة للفاتورة (pick)
class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key, this.pick = false});
  final bool pick;
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  List<Map<String, Object?>> rows = [];
  String query = '';
  String? cat;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final like = '%${latin(query)}%', raw = '%$query%';
    final r = await db.query('materials',
        where: 'archived = 0 AND (name LIKE ? OR brand LIKE ? OR model LIKE ? OR barcode LIKE ?)'
            '${cat == null ? '' : ' AND category = ?'}',
        whereArgs: [raw, raw, like, like, if (cat != null) cat],
        orderBy: 'name');
    if (mounted) setState(() => rows = r);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.pick ? 'اختر المادة' : 'المواد')),
        floatingActionButton: widget.pick
            ? FloatingActionButton.extended(
                onPressed: () async {
                  await Navigator.push(context, MaterialPageRoute(builder: (_) => const MaterialForm(single: true)));
                  load();
                },
                icon: const Icon(Icons.add),
                label: const Text('مادة جديدة'))
            : null,
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'اسم، ماركة، موديل أو باركود'),
              onChanged: (v) {
                query = v.trim();
                load();
              },
            ),
          ),
          SizedBox(
            height: 48,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final c in [null, ...cats])
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(label: Text(c ?? 'الكل'), selected: cat == c, onSelected: (_) {
                    cat = c;
                    load();
                  }),
                ),
            ]),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('لا توجد مواد'))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final m = rows[i];
                      return Card(
                        color: Colors.white,
                        child: ListTile(
                          leading: thumb(m['image']),
                          title: Text(m['name'] as String, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('${m['brand']} ${m['model']}\n${m['stock'] == 0 ? 'نفذت من المخزن' : 'المتوفر: ${qtyText(m['stock'] as int)} ${m['unit']}'}'),
                          trailing: Text(money(m['sale_price'] as int)),
                          onTap: () async {
                            if (widget.pick) {
                              Navigator.pop(context, m);
                            } else {
                              await Navigator.push(context, MaterialPageRoute(builder: (_) => MaterialForm(old: m)));
                              load();
                            }
                          },
                        ),
                      );
                    }),
          ),
        ]),
      );
}

class MaterialForm extends StatefulWidget {
  const MaterialForm({super.key, this.old, this.single = false});
  final bool single;
  final Map<String, Object?>? old;
  @override
  State<MaterialForm> createState() => _MaterialFormState();
}

class _MaterialFormState extends State<MaterialForm> {
  final name = TextEditingController(), brand = TextEditingController(), model = TextEditingController(),
      barcode = TextEditingController(), warranty = TextEditingController(text: '0'),
      specs = TextEditingController(), buy = TextEditingController(), price = TextEditingController(), qty = TextEditingController(text: '0');
  String unit = units.first, cat = cats.first;
  Uint8List? image;
  bool busy = false;
  bool get editing => widget.old != null;

  @override
  void initState() {
    super.initState();
    final m = widget.old;
    if (m == null) return;
    name.text = m['name'] as String;
    brand.text = m['brand'] as String;
    specs.text = m['specs'] as String;
    buy.text = '${m['cost']}';
    model.text = m['model'] as String;
    barcode.text = m['barcode'] as String;
    warranty.text = '${m['warranty']}';
    price.text = '${m['sale_price']}';
    unit = m['unit'] as String;
    cat = m['category'] as String;
    image = m['image'] as Uint8List?;
  }

  Future<void> photo(ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(source: source, maxWidth: 480, maxHeight: 480, imageQuality: 70);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      if (mounted) setState(() => image = bytes);
    } catch (_) {
      if (mounted) toast(context, 'تعذر جلب الصورة');
    }
  }

  Future<void> save({bool again = false}) async {
    if (busy) return;
    final n = name.text.trim(), code = latin(barcode.text);
    final s = parseAmount(price.text), w = int.tryParse(latin(warranty.text));
    final b = parseAmount(buy.text), q = editing ? 0 : parseQty(qty.text);
    if (n.isEmpty || s == null || s == 0 || w == null || w < 0 || w > 240 || b == null || (!editing && b == 0) || q == null) {
      return toast(context, 'تأكد من الاسم والأسعار والكمية والضمان');
    }
    busy = true;
    try {
      if (code.isNotEmpty) {
        final dup = await db.query('materials',
            where: 'barcode = ? AND id != ?', whereArgs: [code, widget.old?['id'] ?? 0]);
        if (dup.isNotEmpty) {
          busy = false;
          if (mounted) toast(context, 'الباركود مستعمل لمادة: ${dup.first['name']}');
          return;
        }
      }
      final data = <String, Object?>{
        'name': n, 'unit': unit, 'category': cat, 'brand': brand.text.trim(), 'model': model.text.trim(),
        'barcode': code, 'specs': specs.text.trim(), 'warranty': w, 'sale_price': s, 'image': image,
      };
      if (editing) {
        await db.update('materials', {...data, 'cost': b}, where: 'id = ?', whereArgs: [widget.old!['id']]);
      } else {
        await db.insert('materials', {...data, 'cost': b, 'stock': q, 'opening': q});
      }
      if (!mounted) return;
      toast(context, 'تم الحفظ');
      if (again) {
        Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const MaterialForm()));
      } else {
        Navigator.pop(context);
      }
    } on DatabaseException catch (e) {
      busy = false;
      if (mounted) toast(context, e.isUniqueConstraintError() ? 'الاسم موجود مسبقاً' : 'تعذر الحفظ');
    }
  }

  Future<void> remove() async {
    if (!await confirm(context, 'حذف المادة؟ سجل عملياتها يبقى')) return;
    final m = widget.old!;
    // إخفاء بدل الحذف حتى تبقى الفواتير والأرباح صحيحة
    await db.update('materials', {'archived': 1, 'name': '${m['name']} (محذوفة ${m['id']})', 'barcode': ''},
        where: 'id = ?', whereArgs: [m['id']]);
    if (mounted) Navigator.pop(context);
  }

  Future<void> adjust() async {
    final v = await ask(context, 'الكمية الفعلية', ['الكمية']);
    if (v == null || !mounted) return;
    final q = parseQty(v[0]);
    if (q == null) return toast(context, 'كمية غير صحيحة');
    final m = widget.old!;
    await db.transaction((t) async {
      final now = (await t.query('materials', where: 'id = ?', whereArgs: [m['id']])).single;
      await t.insert('adjustments', {'material_id': m['id'], 'old_qty': now['stock'], 'new_qty': q, 'date': DateTime.now().toIso8601String()});
      await t.update('materials', {'stock': q}, where: 'id = ?', whereArgs: [m['id']]);
    });
    if (mounted) Navigator.pop(context);
  }

  Widget drop(String label, String value, List<String> items, void Function(String) onPick) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: DropdownButtonFormField<String>(
          value: value,
          decoration: InputDecoration(labelText: label),
          items: [for (final x in items) DropdownMenuItem(value: x, child: Text(x))],
          onChanged: (x) => onPick(x!),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final b = parseAmount(buy.text), s = parseAmount(price.text);
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'تعديل مادة' : 'إضافة مادة'), actions: [
        if (editing) IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete), onPressed: remove),
      ]),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(onPressed: () => photo(ImageSource.camera), icon: const Icon(Icons.photo_camera)),
            GestureDetector(
              onTap: image == null ? null : () => showDialog(context: context, builder: (_) => Dialog(child: Image.memory(image!))),
              child: thumb(image),
            ),
            IconButton(onPressed: () => photo(ImageSource.gallery), icon: const Icon(Icons.photo_library)),
          ]),
          field(name, 'اسم المادة (مثلاً: شاشة 43 إنج)', number: false),
          drop('التصنيف', cat, cats, (x) => cat = x),
          field(brand, 'الماركة', number: false),
          field(model, 'الموديل', number: false),
          field(specs, 'الحجم / المواصفات', number: false),
          field(barcode, 'الباركود (اختياري)', number: false),
          drop('الوحدة', unit, units, (x) => unit = x),
          Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextField(controller: buy, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'سعر الشراء (د.ع)'), onChanged: (_) => setState(() {})),
          ),
          if (!editing) field(qty, 'الكمية المتوفرة'),
          if (editing)
            OutlinedButton.icon(onPressed: adjust, icon: const Icon(Icons.edit),
                label: Text('تعديل الكمية (الحالية ${qtyText(widget.old!['stock'] as int)})')),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextField(controller: price, keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'سعر البيع (د.ع)'), onChanged: (_) => setState(() {})),
          ),
          if (b != null && s != null && b > 0)
            Text('ربح الوحدة: ${money(s - b)}',
                style: TextStyle(fontWeight: FontWeight.bold, color: s < b ? Colors.red : const Color(0xFF0F7B5F))),
          field(warranty, 'الضمان بالأشهر (0 = بدون)'),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => save(), child: const Text('حفظ')),
          if (!editing && !widget.single) TextButton(onPressed: () => save(again: true), child: const Text('حفظ وإضافة مادة ثانية')),
        ]),
      ),
    );
  }
}

class Line {
  Line(this.id, this.name, this.unit, this.qty, this.price, this.cost, this.serial, this.warranty);
  final int cost, warranty;
  final String serial;
  final int id, qty, price;
  final String name, unit;
  int get total => lineTotal(qty, price);
}

class InvoicePage extends StatefulWidget {
  const InvoicePage({super.key, required this.sale});
  final bool sale;
  @override
  State<InvoicePage> createState() => _InvoicePageState();
}

class _InvoicePageState extends State<InvoicePage> {
  final party = TextEditingController(), phone = TextEditingController(), note = TextEditingController();
  final lines = <Line>[];
  bool credit = false, busy = false;
  bool get sale => widget.sale;
  int get total => lines.fold<int>(0, (s, l) => s + l.total);
  int get profit => total - lines.fold<int>(0, (s, l) => s + lineTotal(l.qty, l.cost));

  List<String> names = [];

  @override
  void initState() {
    super.initState();
    loadNames();
  }

  Future<void> loadNames() async {
    final r = await db.rawQuery(
        "SELECT DISTINCT party FROM invoices WHERE type = ? AND party != '' ORDER BY party",
        [sale ? 'sale' : 'purchase']);
    if (mounted) setState(() => names = [for (final x in r) x['party'] as String]);
  }

  /// أسماء سابقة تشبه المكتوب، حتى لا ينقسم دين الشخص على اسمين
  List<String> get matches {
    final q = party.text.trim();
    if (q.isEmpty) return const [];
    return names.where((n) => n != q && n.contains(q)).take(5).toList();
  }

  Future<void> addLine() async {
    final m = await Navigator.push<Map<String, Object?>>(
        context, MaterialPageRoute(builder: (_) => const MaterialsPage(pick: true)));
    if (m == null || !mounted) return;
    final line = await showDialog<Line>(context: context, builder: (_) => LineDialog(m, sale, List.of(lines)));
    if (line != null && mounted) setState(() => lines.add(line));
  }

  Future<void> save() async {
    if (busy) return;
    final who = party.text.trim();
    if (lines.isEmpty) return toast(context, 'أضف مادة للفاتورة');
    if (credit && who.isEmpty) return toast(context, 'اكتب الاسم عند الدين');
    setState(() => busy = true);
    try {
      await db.transaction((t) async {
        final inv = await t.insert('invoices', {
          'type': sale ? 'sale' : 'purchase',
          'party': who,
          'note': note.text.trim(),
          'credit': credit ? 1 : 0,
          'total': total,
          'date': DateTime.now().toIso8601String(),
        });
        await savePhone(t, who, phone.text);
        for (final l in lines) {
          final m = (await t
                  .query('materials', where: 'id = ?', whereArgs: [l.id]))
              .single;
          final stock = m['stock'] as int;
          var cost = m['cost'] as int;
          if (sale && l.qty > stock) throw StateError(l.name);
          final newStock = sale ? stock - l.qty : stock + l.qty;
          // متوسط الكلفة المرجح عند الشراء
          if (!sale) {
            cost = (stock * cost + l.qty * l.price + newStock ~/ 2) ~/ newStock;
          }
          await t.insert('invoice_lines', {
            'invoice_id': inv, 'material_id': l.id, 'qty': l.qty,
            'price': l.price, 'cost': cost, 'total': l.total,
            'serial': l.serial, 'warranty': sale ? l.warranty : 0
          });
          await t.update('materials', {'stock': newStock, 'cost': cost},
              where: 'id = ?', whereArgs: [l.id]);
        }
      });
      if (!mounted) return;
      toast(context, 'تم حفظ الفاتورة');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      toast(context,
          e is StateError ? 'المخزون لا يكفي: ${e.message}' : 'تعذر الحفظ');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: lines.isEmpty,
        onPopInvokedWithResult: (didPop, _) async {
          if (didPop) return;
          if (await confirm(context, 'الفاتورة غير محفوظة. تريد الخروج؟') && context.mounted) {
            Navigator.pop(context);
          }
        },
        child: Scaffold(
        appBar: AppBar(title: Text(sale ? 'بيع جديد' : 'شراء جديد')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          TextField(
              controller: party,
              decoration: InputDecoration(labelText: sale ? 'اسم الزبون' : 'اسم المجهز'),
              onChanged: (_) => setState(() {})),
          if (matches.isNotEmpty)
            Wrap(spacing: 8, children: [
              for (final n in matches)
                ActionChip(label: Text(n), onPressed: () => setState(() => party.text = n)),
            ]),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('نقداً')),
              ButtonSegment(value: true, label: Text('بالدين')),
            ],
            selected: {credit},
            onSelectionChanged: (s) => setState(() => credit = s.first),
          ),
          if (credit) field(phone, 'رقم الهاتف (اختياري)'),
          field(note, 'ملاحظات', number: false),
          const SizedBox(height: 12),
          for (final (i, l) in lines.indexed)
            Card(
              child: ListTile(
                title: Text(l.name),
                subtitle: Text(
                    '${qtyText(l.qty)} ${l.unit} × ${money(l.price)} = ${money(l.total)}'
                    '${l.serial.isEmpty ? '' : '\nالرقم التسلسلي: ${l.serial}'}'
                    '${sale && l.warranty > 0 ? '\nالضمان: ${l.warranty} شهر' : ''}'),
                trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: busy
                        ? null
                        : () => setState(() => lines.removeAt(i))),
              ),
            ),
          OutlinedButton.icon(
              onPressed: busy ? null : addLine,
              icon: const Icon(Icons.add),
              label: const Text('إضافة مادة للفاتورة')),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (sale && lines.isNotEmpty) Text('الربح المتوقع: ${money(profit)}'),
              FilledButton(onPressed: busy ? null : save, child: Text('حفظ • المجموع ${money(total)}')),
            ]),
          ),
        ),
      ));
}

class LineDialog extends StatefulWidget {
  const LineDialog(this.m, this.sale, this.current, {super.key});
  final Map<String, Object?> m;
  final bool sale;
  final List<Line> current;
  @override
  State<LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<LineDialog> {
  final qty = TextEditingController(text: '1'), serial = TextEditingController();
  late final price = TextEditingController(text: '${widget.m[widget.sale ? 'sale_price' : 'cost']}');
  String? error;

  int get available => (widget.m['stock'] as int) -
      widget.current.where((l) => l.id == widget.m['id']).fold<int>(0, (s, l) => s + l.qty);

  void add() {
    final q = parseQty(qty.text), v = parseAmount(price.text);
    if (q == null || q == 0 || v == null || v == 0) {
      setState(() => error = 'اكتب كمية وسعراً صحيحين');
    } else if (widget.sale && q > available) {
      setState(() => error = 'المتوفر فقط ${qtyText(available)}');
    } else {
      final m = widget.m;
      Navigator.pop(context, Line(m['id'] as int, m['name'] as String, m['unit'] as String,
          q, v, m['cost'] as int, serial.text.trim(), m['warranty'] as int));
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = parseQty(qty.text), v = parseAmount(price.text);
    Widget input(TextEditingController c, String label, TextInputType type) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextField(controller: c, keyboardType: type,
              decoration: InputDecoration(labelText: label), onChanged: (_) => setState(() {})),
        );
    return AlertDialog(
      title: Text(widget.m['name'] as String),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('المتوفر: ${qtyText(available)} ${widget.m['unit']}'),
          input(qty, 'الكمية', const TextInputType.numberWithOptions(decimal: true)),
          input(price, 'سعر الوحدة (د.ع)', TextInputType.number),
          input(serial, 'الرقم التسلسلي (اختياري)', TextInputType.text),
          if (q != null && v != null) Text('الإجمالي: ${money(lineTotal(q, v))}'),
          if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(onPressed: add, child: const Text('إضافة')),
      ],
    );
  }
}

class DebtsPage extends StatefulWidget {
  const DebtsPage({super.key});
  @override
  State<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends State<DebtsPage> {
  String type = 'sale';
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.rawQuery(balancesSql, [type, type]);
    if (mounted) setState(() => rows = r);
  }

  Future<void> addDebt() async {
    final v = await ask(context, 'دين جديد', ['اسم الزبون', 'رقم الهاتف', 'المبلغ (د.ع)', 'ملاحظات']);
    if (v == null || !mounted) return;
    final amount = parseAmount(v[2]);
    if (v[0].isEmpty || amount == null || amount == 0) return toast(context, 'اكتب الاسم ومبلغاً صحيحاً');
    await db.transaction((t) async {
      await t.insert('invoices', {'type': 'sale', 'party': v[0], 'credit': 1, 'total': amount, 'note': v[3], 'date': DateTime.now().toIso8601String()});
      await savePhone(t, v[0], v[1]);
    });
    load();
  }

  @override
  Widget build(BuildContext context) {
    final total = rows.fold<int>(0, (s, r) => s + (r['bal'] as int));
    return Scaffold(
      appBar: AppBar(title: const Text('الديون')),
      floatingActionButton: type == 'sale'
          ? FloatingActionButton.extended(onPressed: addDebt, icon: const Icon(Icons.add), label: const Text('دين جديد'))
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'sale', label: Text('أطلب الزبائن')),
              ButtonSegment(value: 'purchase', label: Text('مطلوب للمجهزين')),
            ],
            selected: {type},
            onSelectionChanged: (v) {
              type = v.first;
              rows = [];
              load();
            },
          ),
        ),
        Text('المجموع: ${money(total)}', style: Theme.of(context).textTheme.titleLarge),
        Expanded(
          child: rows.isEmpty
              ? const Center(child: Text('لا توجد ديون'))
              : ListView(children: [
                  for (final r in rows)
                    Card(
                      color: Colors.white,
                      child: ListTile(
                        leading: const Icon(Icons.person),
                        title: Text(r['party'] as String),
                        trailing: Text(r['bal'] == 0 ? 'مسدد' : money(r['bal'] as int)),
                        onTap: () async {
                          await Navigator.push(context,
                              MaterialPageRoute(builder: (_) => LedgerPage(type, r['party'] as String)));
                          load();
                        },
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}

class LedgerPage extends StatefulWidget {
  const LedgerPage(this.type, this.party, {super.key});
  final String type, party;
  @override
  State<LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends State<LedgerPage> {
  List<Map<String, Object?>> rows = [];
  int get balance => rows.fold<int>(0, (s, r) => s + (r['amount'] as int));

  @override
  void initState() {
    super.initState();
    load();
  }

  String phone = '';

  Future<void> load() async {
    final p = await db.query('parties', where: 'name = ?', whereArgs: [widget.party]);
    if (p.isNotEmpty) phone = p.first['phone'] as String;
    final r = await db.rawQuery(ledgerSql, [widget.type, widget.party, widget.type, widget.party]);
    if (mounted) setState(() => rows = r);
  }

  Future<void> plan() async {
    final old = await db.query('installments', where: 'party = ? AND payment_id IS NULL', whereArgs: [widget.party]);
    final free = balance - sum(old, 'amount');
    if (!mounted) return;
    if (free <= 0) return toast(context, 'الدين مجدول كله');
    final v = await ask(context, 'أقساط شهرية لمبلغ ${money(free)}', ['عدد الأقساط']);
    if (v == null || !mounted) return;
    final n = int.tryParse(latin(v[0]));
    if (n == null || n < 1 || n > 60 || n > free) return toast(context, 'العدد من 1 إلى 60');
    final first = await showDatePicker(context: context, initialDate: DateTime.now(), firstDate: DateTime.now(), lastDate: DateTime(2040), helpText: 'موعد أول قسط');
    if (first == null) return;
    final batch = db.batch();
    for (var i = 0; i < n; i++) {
      final last = DateTime(first.year, first.month + i + 1, 0).day;
      final due = DateTime(first.year, first.month + i, first.day > last ? last : first.day);
      batch.insert('installments', {'party': widget.party, 'amount': i == n - 1 ? free - (free ~/ n) * (n - 1) : free ~/ n, 'due': due.toIso8601String().substring(0, 10)});
    }
    await batch.commit(noResult: true);
    if (mounted) toast(context, 'تم، تلقاها بقسم الأقساط');
  }

  Future<void> pay() async {
    final amount = TextEditingController(text: '$balance');
    final v = await showDialog<int>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('تسديد'),
        content: field(amount, 'المبلغ (د.ع)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(c, parseAmount(amount.text) ?? 0),
              child: const Text('حفظ')),
        ],
      ),
    );
    if (v == null || !mounted) return;
    if (v <= 0 || v > balance) return toast(context, 'المبلغ لازم يكون بين 1 و ${money(balance)}');
    if (!await confirm(context, 'تسجيل تسديد ${money(v)}؟')) return;
    await addPayment(widget.type, widget.party, v);
    await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.party)),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          if (phone.isNotEmpty) SelectableText('الهاتف: $phone'),
          Text('الكلي: ${money(rows.fold<int>(0, (s, r) => s + ((r['amount'] as int) > 0 ? r['amount'] as int : 0)))}'),
          Text('المدفوع: ${money(rows.fold<int>(0, (s, r) => s - ((r['amount'] as int) < 0 ? r['amount'] as int : 0)))}'),
          Text('الباقي: ${money(balance)}', style: Theme.of(context).textTheme.headlineSmall),
          if (widget.type == 'sale' && balance > 0)
            OutlinedButton.icon(onPressed: plan, icon: const Icon(Icons.calendar_month), label: const Text('جدولة أقساط')),
          for (final r in rows)
            Card(
              color: Colors.white,
              child: ListTile(
                title: Text('${r['info']}'),
                subtitle: Text((r['date'] as String).substring(0, 10)),
                trailing: Text(
                    (r['amount'] as int) > 0
                        ? 'دين ${money(r['amount'] as int)}'
                        : 'دفع ${money(-(r['amount'] as int))}',
                    style: TextStyle(color: (r['amount'] as int) > 0 ? Colors.red : Colors.green)),
              ),
            ),
        ]),
        bottomNavigationBar: balance > 0
            ? SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(onPressed: pay, child: const Text('تسديد مبلغ'))))
            : null,
      );
}

String today() => DateTime.now().toIso8601String().substring(0, 10);
int sum(List<Map<String, Object?>> rows, String key) => rows.fold<int>(0, (s, r) => s + ((r[key] ?? 0) as int));

Future<void> savePhone(DatabaseExecutor t, String name, String phone) async {
  if (name.isEmpty || phone.trim().isEmpty) return;
  await t.insert('parties', {'name': name, 'phone': latin(phone)}, conflictAlgorithm: ConflictAlgorithm.replace);
}

/// يسجل التسديد ويطفي أقساط الزبون بنفس المبلغ (الأقدم أولاً)، وكلها بعملية واحدة
Future<void> addPayment(String type, String party, int amount, [int? first]) =>
    db.transaction((t) async {
      final id = await t.insert('payments', {'type': type, 'party': party, 'amount': amount, 'date': DateTime.now().toIso8601String()});
      if (type != 'sale') return;
      var left = amount;
      final due = await t.query('installments',
          where: 'party = ? AND payment_id IS NULL',
          whereArgs: [party],
          orderBy: 'id != ${first ?? -1}, due, id');
      for (final x in due) {
        if (left <= 0) break;
        final a = x['amount'] as int;
        if (a <= left) {
          await t.update('installments', {'payment_id': id}, where: 'id = ?', whereArgs: [x['id']]);
          left -= a;
        } else {
          // دفعة جزئية: يبقى الباقي من القسط، وينحفظ الجزء المدفوع بسطر مستقل
          await t.update('installments', {'amount': a - left}, where: 'id = ?', whereArgs: [x['id']]);
          await t.insert('installments', {'party': party, 'amount': left, 'due': x['due'], 'payment_id': id});
          left = 0;
        }
      }
    });

Future<bool> confirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(content: Text(text), actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد')),
      ]),
    ) ??
    false;

Future<List<String>?> ask(BuildContext context, String title, List<String> labels) {
  final c = [for (final _ in labels) TextEditingController()];
  return showDialog<List<String>>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < labels.length; i++)
            field(c[i], labels[i], number: !(labels[i].startsWith('اسم') || labels[i] == 'ملاحظات')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(d, [for (final x in c) x.text.trim()]), child: const Text('حفظ')),
      ],
    ),
  );
}

Widget row(String title, String sub, String end, [VoidCallback? onTap, Color? color]) => Card(
      color: Colors.white,
      child: ListTile(
        title: Text(title),
        subtitle: Text(sub),
        trailing: Text(end, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
        onTap: onTap,
      ),
    );

Widget listPage(String title, String header, List<Widget> children, [Widget? action]) => Scaffold(
      appBar: AppBar(title: Text(title)),
      floatingActionButton: action,
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), children: [
        Text(header, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        if (children.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('لا توجد عمليات'))),
        ...children,
      ]),
    );

class DayPage extends StatelessWidget {
  const DayPage(this.type, {super.key});
  final String type;
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: db.rawQuery(daySql, [type, 10, today()]),
        builder: (_, snap) {
          final r = snap.data ?? [];
          return listPage(type == 'sale' ? 'مبيعات اليوم' : 'مشتريات اليوم', 'المجموع: ${money(sum(r, 'total'))}', [
            for (final x in r)
              row('${x['info']}', '${x['party']} ${x['credit'] == 1 ? '(دين)' : '(نقد)'} • ${(x['date'] as String).substring(11, 16)}', money(x['total'] as int)),
          ]);
        },
      );
}

class ProfitPage extends StatelessWidget {
  const ProfitPage({super.key});
  @override
  Widget build(BuildContext context) => FutureBuilder(
        future: Future.wait([
          db.rawQuery(daySql, ['sale', 10, today()]),
          db.rawQuery(daySql, ['sale', 7, today().substring(0, 7)]),
          db.rawQuery(daySql, ['sale', 0, '']),
        ]),
        builder: (_, snap) {
          final d = snap.data ?? [[], [], []];
          final day = d[0].cast<Map<String, Object?>>();
          return listPage('ربح اليوم',
              'اليوم: ${money(sum(day, 'profit'))}\nهذا الشهر: ${money(sum(d[1].cast(), 'profit'))}\nالكلي: ${money(sum(d[2].cast(), 'profit'))}\n(سعر البيع ناقص كلفة الشراء، قبل المصاريف)', [
            for (final x in day) row('${x['info']}', 'البيع: ${money(x['total'] as int)}', 'ربح ${money(x['profit'] as int)}'),
          ]);
        },
      );
}

const monthProfitSql = '''SELECT substr(i.date, 1, 7) AS k, SUM(l.total) AS total,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  WHERE i.type = 'sale' GROUP BY k ORDER BY k DESC''';

const materialProfitSql = '''SELECT m.name AS k, SUM(l.total) AS total,
    SUM(l.total - (l.qty * l.cost + 500) / 1000) AS profit
  FROM invoice_lines l JOIN invoices i ON i.id = l.invoice_id
  JOIN materials m ON m.id = l.material_id
  WHERE i.type = 'sale' GROUP BY m.id ORDER BY profit DESC''';

class ProfitsPage extends StatefulWidget {
  const ProfitsPage({super.key});
  @override
  State<ProfitsPage> createState() => _ProfitsPageState();
}

class _ProfitsPageState extends State<ProfitsPage> {
  bool byMonth = true;
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final month = byMonth;
    final r = await db.rawQuery(month ? monthProfitSql : materialProfitSql);
    if (mounted && month == byMonth) setState(() => rows = r);
  }

  @override
  Widget build(BuildContext context) => listPage('الأرباح', 'الربح الكلي: ${money(sum(rows, 'profit'))}', [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('حسب الشهر')),
              ButtonSegment(value: false, label: Text('حسب المادة')),
            ],
            selected: {byMonth},
            onSelectionChanged: (v) {
              setState(() {
                byMonth = v.first;
                rows = [];
              });
              load();
            },
          ),
        ),
        for (final x in rows)
          row('${x['k']}', 'المبيعات: ${money(x['total'] as int)}', 'ربح ${money(x['profit'] as int)}'),
      ]);
}

class InstallmentsPage extends StatefulWidget {
  const InstallmentsPage({super.key});
  @override
  State<InstallmentsPage> createState() => _InstallmentsPageState();
}

class _InstallmentsPageState extends State<InstallmentsPage> {
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.query('installments', orderBy: 'payment_id IS NOT NULL, due');
    if (mounted) setState(() => rows = r);
  }

  Future<void> tap(Map<String, Object?> x) async {
    final party = x['party'] as String, amount = x['amount'] as int;
    if (!await confirm(context, 'تسديد قسط $party بمبلغ ${money(amount)}؟')) return;
    final bal = sum(await db.rawQuery(ledgerSql, ['sale', party, 'sale', party]), 'amount');
    if (amount > bal) {
      if (!mounted) return;
      if (await confirm(context, 'القسط أكبر من الباقي (${money(bal)}). تحذف هذا القسط؟')) {
        await db.delete('installments', where: 'id = ?', whereArgs: [x['id']]);
      }
    } else {
      await addPayment('sale', party, amount, x['id'] as int);
    }
    load();
  }

  @override
  Widget build(BuildContext context) => listPage(
        'الأقساط',
        'المتبقي: ${money(sum(rows.where((x) => x['payment_id'] == null).toList(), 'amount'))}',
        [
          for (final x in rows)
            row('${x['party']}', 'الموعد: ${x['due']}${x['payment_id'] != null ? ' • مدفوع' : (x['due'] as String).compareTo(today()) < 0 ? ' • متأخر' : ''}',
                money(x['amount'] as int), x['payment_id'] == null ? () => tap(x) : null,
                x['payment_id'] != null ? Colors.green : Colors.red),
        ],
        FloatingActionButton.extended(
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const DebtsPage()));
              load();
            },
            label: const Text('قسط جديد: اختر الزبون')),
      );
}

class PaymentsPage extends StatefulWidget {
  const PaymentsPage({super.key});
  @override
  State<PaymentsPage> createState() => _PaymentsPageState();
}

class _PaymentsPageState extends State<PaymentsPage> {
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.query('payments', orderBy: 'date DESC');
    if (mounted) setState(() => rows = r);
  }

  Future<void> remove(int id) async {
    if (!await confirm(context, 'حذف هذا التسديد؟ يرجع المبلغ دين')) return;
    await db.transaction((t) async {
      await t.update('installments', {'payment_id': null}, where: 'payment_id = ?', whereArgs: [id]);
      await t.delete('payments', where: 'id = ?', whereArgs: [id]);
    });
    load();
  }

  @override
  Widget build(BuildContext context) => listPage(
        'سجل التسديدات',
        'اضغط على تسديد حتى تحذفه إذا انسجل غلط',
        [
          for (final x in rows)
            row('${x['party']}', '${(x['date'] as String).substring(0, 10)} • ${x['type'] == 'sale' ? 'من زبون' : 'لمجهز'}',
                money(x['amount'] as int), () => remove(x['id'] as int)),
        ],
        FloatingActionButton.extended(
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => const DebtsPage()));
              load();
            },
            label: const Text('تسديد جديد: اختر الاسم')),
      );
}
