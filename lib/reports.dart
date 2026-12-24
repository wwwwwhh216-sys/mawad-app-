import 'package:flutter/material.dart';
import 'common.dart';
import 'data.dart';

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

class ReportsPage extends StatefulWidget {
  const ReportsPage({super.key});
  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends State<ReportsPage> {
  String period = 'month';
  late String from = '${today().substring(0, 7)}-01', to = today();
  Report? data;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final a = from, b = to;
    final r = await report(db, a, b);
    if (mounted && a == from && b == to) setState(() => data = r);
  }

  Future<void> choose(String p) async {
    var a = from, b = today();
    if (p == 'day') a = today();
    if (p == 'month') a = '${today().substring(0, 7)}-01';
    if (p == 'year') a = '${today().substring(0, 4)}-01-01';
    if (p == 'all') {
      a = '0000-01-01';
      b = '9999-12-31';
    }
    if (p == 'custom') {
      final r = await showDateRangePicker(context: context, firstDate: DateTime(2020), lastDate: DateTime.now());
      if (r == null) return;
      a = r.start.toIso8601String().substring(0, 10);
      b = r.end.toIso8601String().substring(0, 10);
    }
    setState(() {
      period = p;
      from = a;
      to = b;
      data = null;
    });
    load();
  }

  @override
  Widget build(BuildContext context) {
    final r = data;
    const names = {'day': 'اليوم', 'month': 'الشهر', 'year': 'السنة', 'all': 'الكل', 'custom': 'فترة'};
    return listPage('التقارير', period == 'all' ? 'كل السجلات' : 'من $from إلى $to', [
      Wrap(spacing: 8, children: [
        for (final e in names.entries)
          ChoiceChip(label: Text(e.value), selected: period == e.key, onSelected: (_) => choose(e.key)),
      ]),
      if (r == null)
        const Center(child: CircularProgressIndicator())
      else ...[
        row('المبيعات (${r.salesCount} فاتورة)', 'نقد ${money(r.sales - r.salesCredit)}، دين ${money(r.salesCredit)}', money(r.sales)),
        row('المشتريات (${r.purchasesCount} فاتورة)', 'نقد ${money(r.purchases - r.purchasesCredit)}، دين ${money(r.purchasesCredit)}', money(r.purchases)),
        row('الربح الإجمالي', 'سعر البيع ناقص الكلفة وقت البيع', money(r.profit), null, r.profit < 0 ? red : green),
        row('المقبوض من الزبائن', 'يشمل الدفعات المقدمة، ولا يضاف للربح', money(r.received)),
        row('المدفوع للمجهزين', 'تسديد ديون الشراء', money(r.paid)),
        const Padding(padding: EdgeInsets.all(8), child: Text('أكثر المواد مبيعاً', style: TextStyle(fontWeight: FontWeight.bold))),
        for (final x in r.top)
          row('${x['name']}', '${qtyText(x['qty'] as int)} ${x['unit']}، ربح ${money(x['profit'] as int)}', money(x['total'] as int)),
      ],
    ]);
  }
}
