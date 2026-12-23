import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'backup.dart';
import 'common.dart';
import 'data.dart';
import 'inventory.dart';
import 'invoices.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final path = p.join(await getDatabasesPath(), 'mawad.db');
    await backupBeforeUpgrade(path, (x) => openDatabase(x, singleInstance: false));
    db = await openDatabase(
      path,
      version: dbVersion,
      onConfigure: configureDb,
      onCreate: createDb,
      onUpgrade: migrateDb,
    );
    runApp(const App());
  } catch (e) {
    runApp(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('تعذر فتح البيانات. لا تحذف التطبيق، فبياناتك محفوظة داخله.\n\n$e', textDirection: TextDirection.rtl),
          ),
        ),
      ),
    ));
  }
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

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int sales = 0, profit = 0, debts = 0, stockValue = 0, low = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.rawQuery(daySql, ['sale', 10, today()]);
    final d = await db.rawQuery(balancesSql, ['sale', 'sale']);
    final m = await db.query('materials', columns: ['stock', 'cost', 'min_stock'], where: 'archived = 0');
    if (!mounted) return;
    setState(() {
      sales = sum(r, 'total');
      profit = sum(r, 'profit');
      debts = d.fold<int>(0, (s, x) => s + ((x['bal'] as int) > 0 ? x['bal'] as int : 0));
      stockValue = m.fold<int>(0, (s, x) => s + costValue(x));
      low = m.where(isLow).length;
    });
  }

  Future<void> go(Widget page) async {
    await open(context, page);
    load();
  }

  @override
  Widget build(BuildContext context) {
    Widget tile(IconData icon, String title, Color color, Widget page) => Card(
          color: Colors.white,
          child: InkWell(
            onTap: () => go(page),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              CircleAvatar(radius: 22, backgroundColor: color, child: Icon(icon, color: Colors.white)),
              const SizedBox(height: 6),
              Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ]),
          ),
        );
    Widget stat(String t, int v) => Expanded(
          child: Column(children: [
            Text(t, style: const TextStyle(color: Colors.white70)),
            FittedBox(child: Text(money(v), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('إدارة المخزن'), centerTitle: true),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Card(
          color: navy,
          child: ListTile(
            contentPadding: const EdgeInsets.all(16),
            leading: const Icon(Icons.inventory_2, color: gold, size: 40),
            title: const Text('المخزون', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
            subtitle: Text('القيمة: ${money(stockValue)}\nمواد منخفضة: $low', style: const TextStyle(color: Colors.white70)),
            onTap: () => go(const MaterialsPage()),
          ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [stat('مبيعات اليوم', sales), stat('ربح اليوم', profit), stat('ديون الزبائن', debts)]),
        ),
        GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            childAspectRatio: 1.5,
            children: [
              tile(Icons.point_of_sale, 'بيع جديد', green, const InvoicePage(sale: true)),
              tile(Icons.local_shipping, 'شراء جديد', blue, const InvoicePage(sale: false)),
              tile(Icons.add_box, 'إضافة مادة', amber, const MaterialForm()),
              tile(Icons.description, 'الفواتير', navy, const InvoicesPage()),
              tile(Icons.receipt_long, 'مبيعات اليوم', green, const DayPage('sale')),
              tile(Icons.shopping_bag, 'مشتريات اليوم', blue, const DayPage('purchase')),
              tile(Icons.trending_up, 'ربح اليوم', amber, const ProfitPage()),
              tile(Icons.bar_chart, 'الأرباح', green, const ProfitsPage()),
              tile(Icons.account_balance_wallet, 'ديون الزبائن', red, const DebtsPage()),
              tile(Icons.calendar_month, 'الأقساط', red, const InstallmentsPage()),
              tile(Icons.payments, 'التسديد', green, const PaymentsPage()),
              tile(Icons.tune, 'الأصناف والوحدات', navy, const ListsPage()),
            ]),
      ]),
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
    final total = rows.fold<int>(0, (s, r) => s + ((r['bal'] as int) > 0 ? r['bal'] as int : 0));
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
                        trailing: Text(r['bal'] == 0 ? 'مسدد' : (r['bal'] as int) < 0 ? 'له ${money(-(r['bal'] as int))}' : money(r['bal'] as int)),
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
    await addPayment(db, widget.type, widget.party, v);
    await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.party)),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          if (phone.isNotEmpty) SelectableText('الهاتف: $phone'),
          Text('الكلي: ${money(rows.fold<int>(0, (s, r) => s + ((r['amount'] as int) > 0 ? r['amount'] as int : 0)))}'),
          Text('المدفوع: ${money(rows.fold<int>(0, (s, r) => s - ((r['amount'] as int) < 0 ? r['amount'] as int : 0)))}'),
          Text(balance < 0 ? 'رصيد له: ${money(-balance)}' : 'الباقي: ${money(balance)}', style: Theme.of(context).textTheme.headlineSmall),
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
      await addPayment(db, 'sale', party, amount, x['id'] as int);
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
    final r = await db.query('payments', where: 'cancelled = 0', orderBy: 'date DESC');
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
