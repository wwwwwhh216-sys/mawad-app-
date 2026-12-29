/// واجهة التطبيق المشتركة بين Android ونسخة الويب. منقولة من main.dart دون تغيير
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'common.dart';
import 'dashboard.dart';
import 'inventory.dart';
import 'invoices.dart';
import 'screens.dart';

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

/// أربعة أقسام في الشريط السفلي، واللوحة الرئيسية تظهر أولاً
class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int tab = 0;

  void select(int i) => setState(() => tab = i);

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: tab == 0,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => tab = 0);
        },
        child: Scaffold(
          body: KeyedSubtree(
            key: ValueKey(tab),
            child: switch (tab) {
              1 => const MaterialsPage(),
              2 => const InvoicesPage(main: true),
              3 => const AccountsPage(),
              _ => DashboardPage(onAccounts: () => select(3)),
            },
          ),
          bottomNavigationBar: NavigationBar(
            height: 72,
            backgroundColor: Colors.white,
            selectedIndex: tab,
            onDestinationSelected: select,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'الرئيسية'),
              NavigationDestination(icon: Icon(Icons.inventory_2_outlined), selectedIcon: Icon(Icons.inventory_2), label: 'المخزون'),
              NavigationDestination(icon: Icon(Icons.swap_horiz), label: 'بيع وشراء'),
              NavigationDestination(icon: Icon(Icons.account_balance_wallet_outlined), selectedIcon: Icon(Icons.account_balance_wallet), label: 'الحسابات'),
            ],
          ),
        ),
      );
}
