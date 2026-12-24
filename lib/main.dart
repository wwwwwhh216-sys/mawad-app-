import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'backup.dart';
import 'backup_page.dart';
import 'common.dart';
import 'data.dart';
import 'debts.dart';
import 'inventory.dart';
import 'invoices.dart';
import 'reports.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    dbPath = p.join(await getDatabasesPath(), 'mawad.db');
    db = await openSafely(dbPath, openRaw, openStore);
    runApp(const App());
  } catch (e) {
    runApp(StartError('$e'));
  }
}

/// إذا فشل الفتح، يبقى بالإمكان إخراج البيانات دون فتح الملف الأصلي
class StartError extends StatefulWidget {
  const StartError(this.error, {super.key});
  final String error;
  @override
  State<StartError> createState() => _StartErrorState();
}

class _StartErrorState extends State<StartError> {
  String status = '';
  bool busy = false;

  Future<void> save() async {
    setState(() {
      busy = true;
      status = '';
    });
    var message = '';
    try {
      final r = await rescueData(dbPath, openRaw, stamp());
      if (await saveOutside(r.bytes, r.name)) {
        message = r.verified
            ? 'تم حفظ نسخة سليمة: ${r.name}'
            : 'تعذر صنع نسخة سليمة، فحُفظت الملفات الخام: ${r.name}. احتفظ بها كما هي لمختص.';
      }
    } catch (e) {
      message = 'تعذر الحفظ: $e';
    }
    if (mounted) {
      setState(() {
        busy = false;
        status = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('تعذر فتح البيانات. لا تحذف التطبيق ولا تمسح بياناته.\n\n${widget.error}'),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: busy ? null : save, child: const Text('حفظ ملف البيانات')),
                  const SizedBox(height: 12),
                  Text(status),
                ]),
              ),
            ),
          ),
        ),
      );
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
    if (mounted) load();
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
        if (low > 0)
          Card(
            color: const Color(0xFFFFF3DC),
            child: ListTile(
              leading: const Icon(Icons.warning_amber, color: amber),
              title: Text('$low مادة وصلت حد التنبيه'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => go(const MaterialsPage(lowOnly: true)),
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
              tile(Icons.assessment, 'التقارير', blue, const ReportsPage()),
              tile(Icons.backup, 'النسخ الاحتياطي', navy, const BackupPage()),
            ]),
      ]),
    );
  }
}

