import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'backup.dart';
import 'backup_page.dart';
import 'common.dart';
import 'data.dart';
import 'inventory.dart';
import 'invoices.dart';
import 'screens.dart';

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
          textTheme: const TextTheme(bodyLarge: TextStyle(fontSize: 17), bodyMedium: TextStyle(fontSize: 15.5)),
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

/// أربعة أقسام في الشريط السفلي، والمخزون هو الواجهة الأساسية
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0, version = 0;

  Future<void> select(int i) async {
    if (i == 1) {
      // إضافة مادة تفتح كصفحة كاملة، وبعد الحفظ نرجع للمخزون
      final id = await open<int>(context, const MaterialForm());
      if (id != null && mounted) {
        setState(() {
          tab = 0;
          version++;
        });
      }
      return;
    }
    setState(() => tab = i);
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => tab = 0);
        },
        child: Scaffold(
          body: KeyedSubtree(
            key: ValueKey('$tab-$version'),
            child: switch (tab) {
              2 => const InvoicesPage(main: true),
              3 => const AccountsPage(),
              _ => const MaterialsPage(),
            },
          ),
          bottomNavigationBar: NavigationBar(
            height: 72,
            backgroundColor: Colors.white,
            selectedIndex: tab,
            onDestinationSelected: select,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'المخزون'),
              NavigationDestination(icon: Icon(Icons.add_circle_outline), label: 'إضافة مادة'),
              NavigationDestination(icon: Icon(Icons.swap_horiz), label: 'بيع وشراء'),
              NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'الحسابات'),
            ],
          ),
        ),
      );
}
