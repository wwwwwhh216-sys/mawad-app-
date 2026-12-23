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
    version: 4,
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
    },
    onUpgrade: (d, old, _) async {
      if (old < 2) await upgrade(d);
      if (old < 3) await upgrade3(d);
      if (old < 4) await upgrade4(d);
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

const ledgerSql = '''SELECT date, total AS amount, (
    SELECT group_concat(m.name, '، ') FROM invoice_lines l
    JOIN materials m ON m.id = l.material_id WHERE l.invoice_id = i.id) AS info
  FROM invoices i WHERE credit = 1 AND type = ? AND party = ?
  UNION ALL SELECT date, -amount, 'تسديد' FROM payments WHERE type = ? AND party = ?
  ORDER BY date DESC''';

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

class HomePage extends StatelessWidget {
  const HomePage({super.key});
  @override
  Widget build(BuildContext context) {
    Widget tile(IconData icon, String title, Color color, Widget page) => Material(
          color: color,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: () => open(context, page),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(icon, size: 44, color: Colors.white),
              const SizedBox(height: 10),
              Text(title, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold)),
            ]),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('إدارة المخزن'), centerTitle: true),
      body: GridView.count(
          padding: const EdgeInsets.all(16),
          crossAxisCount: 2, mainAxisSpacing: 14, crossAxisSpacing: 14,
          children: [
            tile(Icons.point_of_sale, 'بيع جديد', const Color(0xFF0F7B5F), const InvoicePage(sale: true)),
            tile(Icons.local_shipping, 'شراء جديد', const Color(0xFF1F5C99), const InvoicePage(sale: false)),
            tile(Icons.add_box, 'إضافة مادة', const Color(0xFFB7791F), const MaterialForm()),
            tile(Icons.inventory_2, 'المواد', navy, const MaterialsPage()),
            tile(Icons.account_balance_wallet, 'الديون', const Color(0xFF9B2C2C), const DebtsPage()),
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
                    padding: const EdgeInsets.all(8),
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
  const MaterialForm({super.key, this.old});
  final Map<String, Object?>? old;
  @override
  State<MaterialForm> createState() => _MaterialFormState();
}

class _MaterialFormState extends State<MaterialForm> {
  final name = TextEditingController(), brand = TextEditingController(), model = TextEditingController(),
      barcode = TextEditingController(), warranty = TextEditingController(text: '0'),
      buy = TextEditingController(), price = TextEditingController(), qty = TextEditingController(text: '0');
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
    final b = editing ? 0 : parseAmount(buy.text), q = editing ? 0 : parseQty(qty.text);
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
        'barcode': code, 'warranty': w, 'sale_price': s, 'image': image,
      };
      if (editing) {
        await db.update('materials', data, where: 'id = ?', whereArgs: [widget.old!['id']]);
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
    final b = editing ? widget.old!['cost'] as int : parseAmount(buy.text), s = parseAmount(price.text);
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'تعديل مادة' : 'إضافة مادة')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(onPressed: () => photo(ImageSource.camera), icon: const Icon(Icons.photo_camera)),
            thumb(image),
            IconButton(onPressed: () => photo(ImageSource.gallery), icon: const Icon(Icons.photo_library)),
          ]),
          field(name, 'اسم المادة (مثلاً: شاشة 43 إنج)', number: false),
          drop('التصنيف', cat, cats, (x) => cat = x),
          field(brand, 'الماركة', number: false),
          field(model, 'الموديل', number: false),
          field(barcode, 'الباركود (اختياري)', number: false),
          drop('الوحدة', unit, units, (x) => unit = x),
          if (!editing) ...[
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextField(controller: buy, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'سعر الشراء (د.ع)'), onChanged: (_) => setState(() {})),
            ),
            field(qty, 'الكمية المتوفرة'),
          ],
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
          if (!editing) TextButton(onPressed: () => save(again: true), child: const Text('حفظ وإضافة مادة ثانية')),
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
  final party = TextEditingController();
  final lines = <Line>[];
  bool credit = false, busy = false;
  bool get sale => widget.sale;
  int get total => lines.fold<int>(0, (s, l) => s + l.total);
  int get profit => total - lines.fold<int>(0, (s, l) => s + lineTotal(l.qty, l.cost));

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
          'credit': credit ? 1 : 0,
          'total': total,
          'date': DateTime.now().toIso8601String(),
        });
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
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(sale ? 'بيع جديد' : 'شراء جديد')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          field(party, sale ? 'اسم الزبون' : 'اسم المجهز', number: false),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('نقداً')),
              ButtonSegment(value: true, label: Text('بالدين')),
            ],
            selected: {credit},
            onSelectionChanged: (s) => setState(() => credit = s.first),
          ),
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
      );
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

  @override
  Widget build(BuildContext context) {
    final sum = rows.fold<int>(0, (s, r) => s + (r['bal'] as int));
    return Scaffold(
      appBar: AppBar(title: const Text('الديون')),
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
        Text('المجموع: ${money(sum)}', style: Theme.of(context).textTheme.titleLarge),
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

  Future<void> load() async {
    final r = await db.rawQuery(ledgerSql, [widget.type, widget.party, widget.type, widget.party]);
    if (mounted) setState(() => rows = r);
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
    await db.insert('payments', {
      'type': widget.type, 'party': widget.party, 'amount': v,
      'date': DateTime.now().toIso8601String(),
    });
    await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.party)),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          Text('الباقي: ${money(balance)}', style: Theme.of(context).textTheme.headlineSmall),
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
