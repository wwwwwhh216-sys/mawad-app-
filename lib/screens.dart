import 'package:flutter/material.dart';
import 'backup_entry.dart';
import 'common.dart';
import 'data.dart';
import 'debts.dart';
import 'inventory.dart';
import 'reports.dart';

/// صف كبير يفتح صفحة
Widget menuTile(IconData icon, String title, String sub, Color color, VoidCallback onTap) => Card(
      color: Colors.white,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(radius: 24, backgroundColor: color, child: Icon(icon, color: Colors.white)),
        title: Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        subtitle: Text(sub),
        trailing: const Icon(Icons.chevron_left),
        onTap: onTap,
      ),
    );

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الإعدادات')),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          menuTile(Icons.category, 'الأصناف والوحدات', 'إضافة وتعديل وحذف', navy, () => open(context, const ListsPage())),
          menuTile(Icons.backup, 'النسخ الاحتياطي', 'حفظ واستعادة البيانات', green, () => open(context, const BackupPage())),
        ]),
      );
}

class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});
  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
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
      debts = d.fold<int>(0, (s, x) => s + ((x['bal'] as int) > 0 ? x['bal'] as int : 0));
    });
  }

  Future<void> go(Widget page) async {
    await open(context, page);
    if (mounted) load();
  }

  @override
  Widget build(BuildContext context) {
    Widget stat(String t, int v) => Expanded(
          child: Column(children: [
            Text(t, style: const TextStyle(color: Colors.white70)),
            FittedBox(child: Text(money(v), style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
          ]),
        );
    Widget heading(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
          child: Text(t, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: navy)),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('الحسابات')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: navy, borderRadius: BorderRadius.circular(16)),
          child: Row(children: [stat('مبيعات اليوم', sales), stat('ربح اليوم', profit), stat('ديون الزبائن', debts)]),
        ),
        heading('الأرباح والتقارير'),
        menuTile(Icons.trending_up, 'ربح اليوم', 'ربح مبيعات اليوم', amber, () => go(const ProfitPage())),
        menuTile(Icons.bar_chart, 'الأرباح', 'حسب الشهر والمادة', green, () => go(const ProfitsPage())),
        menuTile(Icons.assessment, 'التقارير', 'المبيعات والمشتريات لأي فترة', blue, () => go(const ReportsPage())),
        menuTile(Icons.receipt_long, 'مبيعات اليوم', 'فواتير البيع اليوم', green, () => go(const DayPage('sale'))),
        menuTile(Icons.shopping_bag, 'مشتريات اليوم', 'فواتير الشراء اليوم', blue, () => go(const DayPage('purchase'))),
        heading('الديون والأقساط'),
        menuTile(Icons.account_balance_wallet, 'الديون', 'الزبائن والمجهزين', red, () => go(const DebtsPage())),
        menuTile(Icons.calendar_month, 'الأقساط', 'المواعيد والمدفوع', red, () => go(const InstallmentsPage())),
        menuTile(Icons.payments, 'التسديد', 'سجل التسديدات', green, () => go(const PaymentsPage())),
      ]),
    );
  }
}
