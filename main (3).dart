import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

late final Database db;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  db = await openDatabase(
    p.join(await getDatabasesPath(), 'mawad.db'),
    version: 1,
    onCreate: (d, _) => d.execute('''
      CREATE TABLE materials(
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        unit TEXT NOT NULL,
        sale_price INTEGER NOT NULL CHECK(sale_price >= 0),
        archived INTEGER NOT NULL DEFAULT 0)'''),
  );
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar', 'IQ'),
        supportedLocales: const [Locale('ar', 'IQ')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF00695C)),
        home: const MaterialsPage(),
      );
}

String money(int v) =>
    '${v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')} د.ع';

/// يقبل الأرقام العربية والفارسية والفواصل
int? parseAmount(String s) {
  const digits = ['٠١٢٣٤٥٦٧٨٩', '۰۱۲۳۴۵۶۷۸۹'];
  for (final set in digits) {
    for (var i = 0; i < 10; i++) {
      s = s.replaceAll(set[i], '$i');
    }
  }
  return int.tryParse(s.replaceAll(RegExp(r'[,،٬\s]'), ''));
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

  Future<void> add() async {
    final saved = await showDialog<bool>(
        context: context, builder: (_) => const AddDialog());
    if (saved == true) load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('المواد')),
        floatingActionButton: FloatingActionButton.extended(
            onPressed: add,
            icon: const Icon(Icons.add),
            label: const Text('إضافة مادة')),
        body: Column(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'بحث عن مادة',
                  border: OutlineInputBorder()),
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
                    itemBuilder: (_, i) => ListTile(
                      title: Text(rows[i]['name'] as String),
                      subtitle: Text(rows[i]['unit'] as String),
                      trailing: Text(money(rows[i]['sale_price'] as int)),
                    ),
                  ),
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
  final name = TextEditingController();
  final price = TextEditingController();
  String unit = 'كيس';
  String? error;
  bool busy = false;

  Future<void> save() async {
    final n = name.text.trim();
    final v = parseAmount(price.text);
    if (n.isEmpty || v == null || v < 0) {
      setState(() => error = 'اكتب اسم المادة وسعراً صحيحاً');
      return;
    }
    if (busy) return;
    busy = true;
    try {
      await db.insert('materials', {'name': n, 'unit': unit, 'sale_price': v});
      if (mounted) Navigator.pop(context, true);
    } on DatabaseException catch (e) {
      busy = false;
      if (mounted) {
        setState(() => error = e.isUniqueConstraintError()
            ? 'المادة موجودة مسبقاً'
            : 'تعذر الحفظ');
      }
    }
  }

  @override
  void dispose() {
    name.dispose();
    price.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('مادة جديدة'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
                controller: name,
                decoration: const InputDecoration(labelText: 'اسم المادة')),
            DropdownButtonFormField<String>(
              value: unit,
              decoration: const InputDecoration(labelText: 'الوحدة'),
              items: ['كيس', 'طن', 'متر', 'متر مكعب', 'قطعة']
                  .map((u) => DropdownMenuItem(value: u, child: Text(u)))
                  .toList(),
              onChanged: (u) => unit = u!,
            ),
            TextField(
                controller: price,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                    labelText: 'سعر البيع (د.ع)', errorText: error)),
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
