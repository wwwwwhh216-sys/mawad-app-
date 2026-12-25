import 'package:flutter/material.dart';
import 'common.dart';
import 'data.dart';
import 'debts.dart';
import 'inventory.dart';
import 'invoices.dart';
import 'reports.dart';
import 'screens.dart';

const _bg = Color(0xFFF5F7FA), _ink = Color(0xFF1B1F24), _line = Color(0xFF8A8F98);
const _teal = Color(0xFF1F9688), _indigo = Color(0xFF3446D8), _orange = Color(0xFFF59E0B);
const _coral = Color(0xFFE63E4E), _maroon = Color(0xFF6B1A1F), _navy = Color(0xFF1E3A8A), _slate = Color(0xFF47606E);

/// اللوحة الرئيسية. كل الأرقام من قاعدة البيانات.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.onAccounts});
  final VoidCallback onAccounts;
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  Map<String, int>? v;
  int low = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final sales = await db.rawQuery(daySql, ['sale', 10, today()]);
    final buys = await db.rawQuery(daySql, ['purchase', 10, today()]);
    final customers = await db.rawQuery(balancesSql, ['sale', 'sale']);
    final suppliers = await db.rawQuery(balancesSql, ['purchase', 'purchase']);
    final cash = await db.rawQuery(cashNetSql);
    final materials = await db.query('materials', columns: ['stock', 'min_stock'], where: 'archived = 0');
    int owed(List<Map<String, Object?>> rows) =>
        rows.fold<int>(0, (s, x) => s + ((x['bal'] as int) > 0 ? x['bal'] as int : 0));
    if (!mounted) return;
    setState(() {
      low = materials.where(isLow).length;
      v = {
        'sales': sum(sales, 'total'),
        'buys': sum(buys, 'total'),
        'profit': sum(sales, 'profit'),
        'cash': cash.first['net'] as int,
        'customers': owed(customers),
        'suppliers': owed(suppliers),
      };
    });
  }

  Future<void> go(Widget page) async {
    await open(context, page);
    if (mounted) load();
  }

  Future<void> explainCash() => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('صافي النقد المسجل'),
          content: const Text('البيع النقدي وتسديدات الزبائن، ناقص الشراء النقدي وتسديدات المجهزين، منذ البداية.\n\n'
              'ليس رصيد الصندوق: لا يشمل المبلغ الذي بدأت به ولا المصاريف.'),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('حسناً'))],
        ),
      );

  Widget card(Widget child, VoidCallback onTap) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20), side: const BorderSide(color: _line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(onTap: onTap, child: child),
      );

  Widget chip(IconData icon, Color color, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color.withAlpha(30), borderRadius: BorderRadius.circular(size / 4)),
        child: Icon(icon, color: color, size: size * 0.55),
      );

  Widget action(String label, IconData icon, Color color, VoidCallback onTap) => card(
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 14, 6, 12),
          child: Column(children: [
            chip(icon, color, 56),
            const SizedBox(height: 10),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: _ink)),
          ]),
        ),
        onTap,
      );

  Widget kpi(String title, String key, IconData icon, Color color, VoidCallback onTap) {
    final value = v?[key];
    return card(
      Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(title, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: _slate))),
            const SizedBox(width: 6),
            chip(icon, color, 40),
          ]),
          const SizedBox(height: 16),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value == null ? '…' : (value < 0 ? '-${group(-value)}' : group(value)),
                textDirection: TextDirection.ltr,
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: key == 'cash' && (value ?? 0) < 0 ? _coral : color)),
          ),
          const Text('د.ع', style: TextStyle(fontSize: 12, color: _slate)),
        ]),
      ),
      onTap,
    );
  }

  /// صف بطاقات متساوية الارتفاع، يتمدد مع حجم خط الهاتف
  Widget line(List<Widget> cards) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (i, c) in cards.indexed) ...[if (i > 0) const SizedBox(width: 12), Expanded(child: c)],
          ]),
        ),
      );

  Widget heading(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 8, 2, 14),
        child: Text(t, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: _ink)),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: _bg,
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: _ink,
          surfaceTintColor: Colors.white,
          centerTitle: true,
          title: const Text('مخزن المواد', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          leading: IconButton(tooltip: 'الإعدادات', icon: const Icon(Icons.settings_outlined), onPressed: () => go(const SettingsPage())),
          actions: [
            // الجرس يعرض تنبيه المخزون المنخفض الموجود في التطبيق
            IconButton(
              tooltip: 'المواد المنخفضة',
              icon: Badge(isLabelVisible: low > 0, label: Text('$low'), child: const Icon(Icons.notifications_outlined)),
              onPressed: () => go(const MaterialsPage(lowOnly: true)),
            ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          heading('إجراءات سريعة'),
          line([
            action('بيع جديد', Icons.point_of_sale, _teal, () => go(const InvoicePage(sale: true))),
            action('شراء جديد', Icons.shopping_cart, _indigo, () => go(const InvoicePage(sale: false))),
            action('إضافة مادة', Icons.add_box, _orange, () => go(const MaterialForm())),
          ]),
          line([
            action('التقارير', Icons.bar_chart, _coral, () => go(const ReportsPage())),
            action('الأرباح', Icons.attach_money, _maroon, () => go(const ProfitsPage())),
            action('الحسابات', Icons.account_balance_wallet, _navy, widget.onAccounts),
          ]),
          heading('مؤشرات الأداء'),
          line([
            kpi('مبيعات اليوم', 'sales', Icons.trending_up, _teal, () => go(const DayPage('sale'))),
            kpi('مشتريات اليوم', 'buys', Icons.shopping_cart, _indigo, () => go(const DayPage('purchase'))),
          ]),
          line([
            kpi('ربح اليوم', 'profit', Icons.attach_money, _slate, () => go(const ProfitPage())),
            kpi('صافي النقد المسجل', 'cash', Icons.account_balance_wallet, _teal, explainCash),
          ]),
          line([
            kpi('ديون الزبائن', 'customers', Icons.people, _teal, () => go(const DebtsPage())),
            kpi('ديون المجهزين', 'suppliers', Icons.local_shipping, _coral, () => go(const DebtsPage(type: 'purchase'))),
          ]),
        ]),
      );
}
