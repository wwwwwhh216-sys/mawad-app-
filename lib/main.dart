import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

late final Database db;
const units = ['كيس', 'طن', 'متر', 'متر مكعب', 'قطعة'];
const maxMoney = 1000000000, maxQty = 1000000000; // الكمية بأجزاء الألف

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await openDatabase(
    p.join(await getDatabasesPath(), 'mawad.db'),
    version: 2,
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
    },
    onUpgrade: (d, old, _) async {
      if (old < 2) await upgrade(d);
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

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar', 'IQ'),
        supportedLocales: const [Locale('ar', 'IQ')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
            colorSchemeSeed: const Color(0xFF00695C),
            inputDecorationTheme:
                const InputDecorationTheme(border: OutlineInputBorder())),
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
    Widget card(IconData icon, String title, String sub, VoidCallback onTap) =>
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            contentPadding: const EdgeInsets.all(16),
            leading: CircleAvatar(radius: 26, child: Icon(icon)),
            title: Text(title, style: Theme.of(context).textTheme.titleLarge),
            subtitle: Text(sub),
            onTap: onTap,
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('مخزن المواد')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        card(Icons.point_of_sale, 'بيع جديد', 'فاتورة بيع نقداً أو بالدين',
            () => open(context, const InvoicePage(sale: true))),
        card(Icons.local_shipping, 'شراء جديد', 'فاتورة شراء وزيادة المخزون',
            () => open(context, const InvoicePage(sale: false))),
        card(Icons.add_box, 'إضافة مادة', 'تسجيل مادة جديدة', () async {
          final ok = await showDialog<bool>(
              context: context, builder: (_) => const AddDialog());
          if (ok == true && context.mounted) toast(context, 'تم حفظ المادة');
        }),
        card(Icons.inventory_2, 'المواد', 'البحث والأسعار والمخزون',
            () => open(context, const MaterialsPage())),
      ]),
    );
  }
}

class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key});
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  List<Map<String, Object?>> rows = [];
  String query = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.query('materials',
        where: 'archived = 0 AND name LIKE ?',
        whereArgs: ['%$query%'],
        orderBy: 'name');
    if (mounted) setState(() => rows = r);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المواد')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: () async {
              final ok = await showDialog<bool>(
                  context: context, builder: (_) => const AddDialog());
              if (ok == true) load();
            },
            icon: const Icon(Icons.add),
            label: const Text('إضافة مادة')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search), hintText: 'بحث عن مادة'),
              onChanged: (v) {
                query = v.trim();
                load();
              },
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const Center(child: Text('لا توجد مواد'))
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 88),
                    itemCount: rows.length,
                    itemBuilder: (_, i) {
                      final m = rows[i];
                      return ListTile(
                        title: Text(m['name'] as String),
                        subtitle: Text(
                            'المخزون: ${qtyText(m['stock'] as int)} ${m['unit']}'),
                        trailing: Text(money(m['sale_price'] as int)),
                      );
                    }),
          ),
        ]),
      );
}

class AddDialog extends StatefulWidget {
  const AddDialog({super.key});
  @override
  State<AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<AddDialog> {
  final name = TextEditingController(),
      buy = TextEditingController(),
      price = TextEditingController(),
      qty = TextEditingController(text: '0');
  String unit = units.first;
  String? error;
  bool busy = false;

  Future<void> save() async {
    if (busy) return;
    final n = name.text.trim();
    final b = parseAmount(buy.text),
        s = parseAmount(price.text),
        q = parseQty(qty.text);
    if (n.isEmpty || b == null || b == 0 || s == null || s == 0 || q == null) {
      setState(() => error = 'تأكد من الاسم والأسعار (أكبر من صفر) والكمية');
      return;
    }
    busy = true;
    try {
      await db.insert('materials', {
        'name': n, 'unit': unit, 'sale_price': s,
        'cost': b, 'stock': q, 'opening': q
      });
      if (mounted) Navigator.pop(context, true);
    } on DatabaseException catch (e) {
      busy = false;
      if (mounted) {
        setState(() => error =
            e.isUniqueConstraintError() ? 'المادة موجودة مسبقاً' : 'تعذر الحفظ');
      }
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('مادة جديدة'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            field(name, 'اسم المادة', number: false),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: unit,
              decoration: const InputDecoration(labelText: 'الوحدة'),
              items: units
                  .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                  .toList(),
              onChanged: (u) => unit = u!,
            ),
            field(buy, 'سعر الشراء (د.ع)'),
            field(price, 'سعر البيع (د.ع)'),
            field(qty, 'الكمية الموجودة'),
            if (error != null)
              Text(error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('إلغاء')),
          FilledButton(onPressed: save, child: const Text('حفظ')),
        ],
      );
}

class Line {
  Line(this.id, this.name, this.unit, this.qty, this.price);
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

  Future<void> addLine() async {
    final materials =
        await db.query('materials', where: 'archived = 0', orderBy: 'name');
    if (!mounted) return;
    if (materials.isEmpty) return toast(context, 'أضف مادة أولاً');
    final line = await showDialog<Line>(
        context: context,
        builder: (_) => LineDialog(materials, sale, List.of(lines)));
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
            'price': l.price, 'cost': cost, 'total': l.total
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
                    '${qtyText(l.qty)} ${l.unit} × ${money(l.price)}\n${money(l.total)}'),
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
            child: FilledButton(
                onPressed: busy ? null : save,
                child: Text('حفظ • المجموع ${money(total)}')),
          ),
        ),
      );
}

class LineDialog extends StatefulWidget {
  const LineDialog(this.materials, this.sale, this.current, {super.key});
  final List<Map<String, Object?>> materials;
  final bool sale;
  final List<Line> current;
  @override
  State<LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<LineDialog> {
  final qty = TextEditingController(), price = TextEditingController();
  Map<String, Object?>? m;
  String? error;

  int get available => (m!['stock'] as int) -
      widget.current
          .where((l) => l.id == m!['id'])
          .fold<int>(0, (s, l) => s + l.qty);

  void add() {
    final q = parseQty(qty.text), v = parseAmount(price.text);
    String? e;
    if (m == null) {
      e = 'اختر المادة';
    } else if (q == null || q == 0 || v == null || v == 0) {
      e = 'اكتب كمية وسعراً صحيحين';
    } else if (widget.sale && q > available) {
      e = 'المتوفر فقط ${qtyText(available)}';
    }
    if (e != null) {
      setState(() => error = e);
      return;
    }
    Navigator.pop(context,
        Line(m!['id'] as int, m!['name'] as String, m!['unit'] as String, q!, v!));
  }

  @override
  Widget build(BuildContext context) {
    final t = parseQty(qty.text), v = parseAmount(price.text);
    return AlertDialog(
      title: const Text('مادة الفاتورة'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          DropdownMenu<Map<String, Object?>>(
            width: 240,
            label: const Text('ابحث واختر المادة'),
            enableFilter: true,
            requestFocusOnTap: true,
            menuHeight: 220,
            dropdownMenuEntries: [
              for (final x in widget.materials)
                DropdownMenuEntry(value: x, label: x['name'] as String)
            ],
            onSelected: (x) => setState(() {
              m = x;
              if (x == null) return;
              price.text =
                  '${widget.sale ? x['sale_price'] : x['cost']}';
            }),
          ),
          if (m != null)
            Text('المخزون: ${qtyText(available)} ${m!['unit']}'),
          Padding(
                padding: const EdgeInsets.only(top: 12),
                child: TextField(
                    controller: qty,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'الكمية'),
                    onChanged: (_) => setState(() {})),
              ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'سعر الوحدة (د.ع)'),
                onChanged: (_) => setState(() {})),
          ),
          if (t != null && v != null)
            Text('الإجمالي: ${money(lineTotal(t, v))}'),
          if (error != null)
            Text(error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('إلغاء')),
        FilledButton(onPressed: add, child: const Text('إضافة')),
      ],
    );
  }
}
