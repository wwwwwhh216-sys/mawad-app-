import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'common.dart';
import 'data.dart';

class DebtsPage extends StatefulWidget {
  const DebtsPage({super.key, this.type = 'sale'});
  /// التبويب الذي يفتح أولاً: sale زبائن، purchase مجهزين
  final String type;
  @override
  State<DebtsPage> createState() => _DebtsPageState();
}

class _DebtsPageState extends State<DebtsPage> {
  late String type = widget.type;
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

  Future<void> newDebt() async {
    final v = await ask(context, 'دين جديد', ['اسم الزبون', 'رقم الهاتف', 'المبلغ (د.ع)', 'ملاحظات']);
    if (v == null || !mounted) return;
    final amount = parseAmount(v[2]);
    if (v[0].isEmpty || amount == null || amount == 0) return toast(context, 'اكتب الاسم ومبلغاً صحيحاً');
    await addDebt(db, v[0], v[1], amount, v[3]);
    load();
  }

  @override
  Widget build(BuildContext context) {
    final total = rows.fold<int>(0, (s, r) => s + ((r['bal'] as int) > 0 ? r['bal'] as int : 0));
    return Scaffold(
      appBar: AppBar(title: const Text('الديون')),
      floatingActionButton: type == 'sale'
          ? FloatingActionButton.extended(onPressed: newDebt, icon: const Icon(Icons.add), label: const Text('دين جديد'))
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
                              MaterialPageRoute(builder: (_) => LedgerPage(type, r['party_id'] as int)));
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
  const LedgerPage(this.type, this.partyId, {super.key});
  final String type;
  final int partyId;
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

  String phone = '', party = '';

  Future<void> load() async {
    final c = await db.query('customers', where: 'id = ?', whereArgs: [widget.partyId]);
    final r = await db.rawQuery(ledgerSql, [widget.partyId, widget.partyId]);
    if (mounted) {
      setState(() {
        party = c.single['name'] as String;
        phone = c.single['phone'] as String;
        rows = r;
      });
    }
  }

  Future<void> edit() async {
    final v = await ask(context, 'تعديل العميل', ['اسم', 'رقم الهاتف'], [party, phone]);
    if (v == null || v[0].isEmpty) return;
    try {
      await editCustomer(db, widget.partyId, v[0], v[1]);
    } on DatabaseException {
      if (mounted) toast(context, 'الاسم موجود لعميل آخر');
    }
    load();
  }

  Future<void> plan() async {
    final old = await db.query('installments', where: 'party_id = ? AND payment_id IS NULL', whereArgs: [widget.partyId]);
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
      batch.insert('installments', {'uuid': newUuid(), 'party': party, 'party_id': widget.partyId, 'amount': i == n - 1 ? free - (free ~/ n) * (n - 1) : free ~/ n, 'due': due.toIso8601String().substring(0, 10)});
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
    await addPayment(db, widget.partyId, v);
    await load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(party), actions: [IconButton(tooltip: 'تعديل الاسم والهاتف', icon: const Icon(Icons.edit), onPressed: edit)]),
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
    final r = await db.rawQuery('''SELECT x.*, IFNULL(c.name, x.party) AS shown FROM installments x
        LEFT JOIN customers c ON c.id = x.party_id ORDER BY payment_id IS NOT NULL, due''');
    if (mounted) setState(() => rows = r);
  }

  Future<void> tap(Map<String, Object?> x) async {
    final party = x['shown'] as String, id = x['party_id'] as int, amount = x['amount'] as int;
    if (!await confirm(context, 'تسديد قسط $party بمبلغ ${money(amount)}؟')) return;
    final bal = sum(await db.rawQuery(ledgerSql, [id, id]), 'amount');
    if (amount > bal) {
      if (!mounted) return;
      if (await confirm(context, 'القسط أكبر من الباقي (${money(bal)}). تحذف هذا القسط؟')) {
        await db.delete('installments', where: 'id = ?', whereArgs: [x['id']]);
      }
    } else {
      await addPayment(db, id, amount, x['id'] as int);
    }
    load();
  }

  @override
  Widget build(BuildContext context) => listPage(
        'الأقساط',
        'المتبقي: ${money(sum(rows.where((x) => x['payment_id'] == null).toList(), 'amount'))}',
        [
          for (final x in rows)
            row('${x['shown']}', 'الموعد: ${x['due']}${x['payment_id'] != null ? ' • مدفوع' : (x['due'] as String).compareTo(today()) < 0 ? ' • متأخر' : ''}',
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
    final r = await db.rawQuery('''SELECT x.*, IFNULL(c.name, x.party) AS shown FROM payments x
        LEFT JOIN customers c ON c.id = x.party_id WHERE x.cancelled = 0 ORDER BY date DESC''');
    if (mounted) setState(() => rows = r);
  }

  Future<void> remove(int id) async {
    if (!await confirm(context, 'إلغاء هذا التسديد؟ يرجع المبلغ دين')) return;
    await removePayment(db, id);
    load();
  }

  @override
  Widget build(BuildContext context) => listPage(
        'سجل التسديدات',
        'اضغط على تسديد حتى تلغيه إذا انسجل غلط',
        [
          for (final x in rows)
            row('${x['shown']}', '${(x['date'] as String).substring(0, 10)} • ${x['type'] == 'sale' ? 'من زبون' : 'لمجهز'}',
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
