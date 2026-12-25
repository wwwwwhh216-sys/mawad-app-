import 'package:flutter/material.dart';
import 'common.dart';
import 'data.dart';
import 'inventory.dart';

class InvoicePage extends StatefulWidget {
  const InvoicePage({super.key, required this.sale, this.material});
  final bool sale;
  /// مادة محددة مسبقاً من صفحتها
  final Map<String, Object?>? material;
  @override
  State<InvoicePage> createState() => _InvoicePageState();
}

class _InvoicePageState extends State<InvoicePage> {
  final party = TextEditingController(), phone = TextEditingController(), note = TextEditingController(),
      down = TextEditingController();
  final lines = <Line>[];
  bool credit = false, busy = false;
  List<String> names = [];
  bool get sale => widget.sale;
  int get total => lines.fold<int>(0, (s, l) => s + l.total);
  int get profit => total - lines.fold<int>(0, (s, l) => s + lineTotal(l.qty, l.cost));
  int? get paid => down.text.trim().isEmpty ? 0 : parseAmount(down.text);

  @override
  void initState() {
    super.initState();
    loadNames();
    final m = widget.material;
    if (m != null) WidgetsBinding.instance.addPostFrameCallback((_) => lineFor(m));
  }

  Future<void> loadNames() async {
    final r = await db.query('customers', where: 'type = ?', whereArgs: [sale ? 'sale' : 'purchase'], orderBy: 'name');
    if (mounted) setState(() => names = [for (final x in r) x['name'] as String]);
  }

  /// أسماء سابقة تشبه المكتوب، حتى لا ينقسم دين الشخص على اسمين
  List<String> get matches {
    final q = party.text.trim();
    if (q.isEmpty) return const [];
    return names.where((n) => n != q && n.contains(q)).take(5).toList();
  }

  Future<void> addLine() async {
    final m = await open<Map<String, Object?>>(context, MaterialsPage(pick: true, purchase: !sale));
    if (m == null || !mounted) return;
    await lineFor(m);
  }

  Future<void> lineFor(Map<String, Object?> m) async {
    if (!mounted) return;
    final line = await showDialog<Line>(context: context, builder: (_) => LineDialog(m, sale, List.of(lines)));
    if (line != null && mounted) setState(() => lines.add(line));
  }

  Future<void> save() async {
    if (busy) return;
    final who = party.text.trim();
    final d = sale && credit ? paid : 0;
    if (lines.isEmpty) return toast(context, 'أضف مادة للفاتورة');
    if (credit && who.isEmpty) return toast(context, 'اكتب الاسم عند الدين');
    if (d == null || (d > 0 && d >= total)) return toast(context, 'الدفعة المقدمة يجب أن تكون أقل من المجموع');
    setState(() => busy = true);
    try {
      await saveInvoice(db,
          sale: sale, lines: lines, party: who, phone: phone.text, note: note.text.trim(), credit: credit, down: d);
      if (!mounted) return;
      toast(context, 'تم حفظ الفاتورة');
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() => busy = false);
      toast(context, e is StockError ? 'المخزون لا يكفي: ${e.material}' : 'تعذر الحفظ');
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: lines.isEmpty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await confirm(context, 'الفاتورة غير محفوظة. تريد الخروج؟') && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(sale ? 'بيع جديد' : 'شراء جديد')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          field(party, sale ? 'اسم الزبون' : 'اسم المجهز', number: false, onChanged: (_) => setState(() {})),
          if (matches.isNotEmpty)
            Wrap(spacing: 8, children: [
              for (final n in matches) ActionChip(label: Text(n), onPressed: () => setState(() => party.text = n)),
            ]),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('نقداً')),
              ButtonSegment(value: true, label: Text('بالدين')),
            ],
            selected: {credit},
            onSelectionChanged: (s) => setState(() => credit = s.first),
          ),
          if (credit) field(phone, 'رقم الهاتف (اختياري)'),
          if (credit && sale) field(down, 'الدفعة المقدمة (اختياري)', onChanged: (_) => setState(() {})),
          if (credit && sale) Text('الباقي دين: ${money(total - (paid ?? 0))}'),
          field(note, 'ملاحظات', number: false),
          const SizedBox(height: 12),
          for (final (i, l) in lines.indexed)
            Card(
              child: ListTile(
                title: Text(l.name),
                subtitle: Text('${qtyText(l.qty)} ${l.unit} × ${money(l.price)} = ${money(l.total)}'
                    '${l.serial.isEmpty ? '' : '\nالرقم التسلسلي: ${l.serial}'}'
                    '${sale && l.warranty > 0 ? '\nالضمان: ${l.warranty} شهر' : ''}'),
                trailing: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: busy ? null : () => setState(() => lines.removeAt(i))),
              ),
            ),
          OutlinedButton.icon(
              onPressed: busy ? null : addLine, icon: const Icon(Icons.add), label: const Text('إضافة مادة للفاتورة')),
        ]),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (sale && lines.isNotEmpty) Text('الربح المتوقع: ${money(profit)}'),
              FilledButton(onPressed: busy ? null : save, child: Text('حفظ الفاتورة، المجموع ${money(total)}')),
            ]),
          ),
        ),
      ));
}

class LineDialog extends StatefulWidget {
  const LineDialog(this.m, this.sale, this.current, {super.key});
  final Map<String, Object?> m;
  final bool sale;
  final List<Line> current;
  @override
  State<LineDialog> createState() => _LineDialogState();
}

class _LineDialogState extends State<LineDialog> {
  final qty = TextEditingController(text: '1'), serial = TextEditingController();
  late final price = TextEditingController(text: '${widget.m[widget.sale ? 'sale_price' : 'last_buy']}');
  String? error;

  int get available =>
      (widget.m['stock'] as int) - widget.current.where((l) => l.id == widget.m['id']).fold<int>(0, (s, l) => s + l.qty);

  void add() {
    final q = parseQty(qty.text), v = parseAmount(price.text);
    if (q == null || q == 0 || v == null || v == 0) {
      setState(() => error = 'اكتب كمية وسعراً صحيحين');
    } else if (widget.sale && q > available) {
      setState(() => error = 'المتوفر فقط ${qtyText(available)}');
    } else {
      final m = widget.m;
      Navigator.pop(
          context,
          Line(m['id'] as int, m['name'] as String, m['unit'] as String, q, v, m['cost'] as int,
              serial: serial.text.trim(), warranty: m['warranty'] as int));
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = parseQty(qty.text), v = parseAmount(price.text);
    void refresh(String _) => setState(() {});
    return AlertDialog(
      title: Text(widget.m['name'] as String),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (widget.sale) Text('المتوفر: ${qtyText(available)} ${widget.m['unit']}'),
          field(qty, 'الكمية', onChanged: refresh),
          field(price, 'سعر الوحدة (د.ع)', onChanged: refresh),
          if (widget.sale) field(serial, 'الرقم التسلسلي (اختياري)', number: false),
          if (q != null && v != null) Text('الإجمالي: ${money(lineTotal(q, v))}'),
          if (error != null) Text(error!, style: const TextStyle(color: red)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        FilledButton(onPressed: add, child: const Text('إضافة')),
      ],
    );
  }
}

/// سجل فواتير البيع والشراء
class InvoicesPage extends StatefulWidget {
  const InvoicesPage({super.key, this.main = false});
  /// قسم "بيع وشراء": زرا البيع والشراء فوق سجل الفواتير
  final bool main;
  @override
  State<InvoicesPage> createState() => _InvoicesPageState();
}

class _InvoicesPageState extends State<InvoicesPage> {
  String type = 'sale';
  List<Map<String, Object?>> rows = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final t = type;
    final r = await db.rawQuery('''SELECT i.id, i.party, i.total, i.date, i.cancelled, group_concat(l.name, '، ') AS info
        FROM invoices i JOIN invoice_lines l ON l.invoice_id = i.id
        WHERE i.type = ? GROUP BY i.id ORDER BY i.id DESC''', [t]);
    if (mounted && t == type) setState(() => rows = r);
  }

  Future<void> create(bool sale) async {
    await open(context, InvoicePage(sale: sale));
    if (!mounted) return;
    setState(() {
      type = sale ? 'sale' : 'purchase';
      rows = [];
    });
    load();
  }

  Widget big(IconData icon, String label, Color color, bool sale) => Expanded(
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: color, padding: const EdgeInsets.symmetric(vertical: 20)),
          onPressed: () => create(sale),
          child: Column(children: [
            Icon(icon, size: 34),
            const SizedBox(height: 6),
            Text(label, style: const TextStyle(fontSize: 18)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) => listPage(widget.main ? 'بيع وشراء' : 'الفواتير', 'اضغط على فاتورة لعرضها أو إلغائها', [
        if (widget.main)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              big(Icons.point_of_sale, 'بيع جديد', green, true),
              const SizedBox(width: 12),
              big(Icons.local_shipping, 'شراء جديد', blue, false),
            ]),
          ),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'sale', label: Text('البيع')),
            ButtonSegment(value: 'purchase', label: Text('الشراء')),
          ],
          selected: {type},
          onSelectionChanged: (v) {
            setState(() {
              type = v.first;
              rows = [];
            });
            load();
          },
        ),
        for (final x in rows)
          row('${x['info']}', '${x['id']}: ${x['party']}\n${(x['date'] as String).substring(0, 10)}',
              x['cancelled'] == 1 ? 'ملغاة' : money(x['total'] as int), () async {
            await open(context, InvoiceView(x['id'] as int));
            load();
          }, x['cancelled'] == 1 ? red : null),
      ]);
}

class InvoiceView extends StatefulWidget {
  const InvoiceView(this.id, {super.key});
  final int id;
  @override
  State<InvoiceView> createState() => _InvoiceViewState();
}

class _InvoiceViewState extends State<InvoiceView> {
  Map<String, Object?>? inv;
  List<Map<String, Object?>> lines = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final i = await db.query('invoices', where: 'id = ?', whereArgs: [widget.id]);
    final l = await db.query('invoice_lines', where: 'invoice_id = ?', whereArgs: [widget.id]);
    if (mounted) {
      setState(() {
        inv = i.single;
        lines = l;
      });
    }
  }

  String describe(CancelEffect e) => [
        '${e.name}: الكمية ${qtyText(e.stock)} ← ${qtyText(e.newStock)}',
        'متوسط الكلفة ${money(e.cost)} ← ${money(e.newCost)}',
        if (e.sales > 0)
          'بنود بيع لاحقة (${e.sales}) سُجلت بكلفة ${e.costDiff > 0 ? 'أعلى' : 'أقل'} من الصحيحة بمقدار ${money(e.costDiff.abs())}. '
              'ربحها المسجل لن يتغير، فيظهر ${e.costDiff > 0 ? 'أقل' : 'أكثر'} من الحقيقي بهذا المبلغ.',
        if (e.consumed) 'جزء من بضاعة هذه الفاتورة بيع قبل وصول شراء لاحق.',
        if (e.estimated) 'تنبيه: الفاتورة أقدم من التحديث، فالمتوسط الجديد تقديري. راجعه وعدّله من تعديل المادة.',
        if (e.adjusted) 'يوجد تعديل يدوي للكمية بعد هذه الفاتورة، تأكد من الكمية بالعدّ بعد الإلغاء.',
      ].join('\n');

  Future<void> cancel() async {
    try {
      final effects = await planCancel(db, widget.id);
      if (!mounted) return;
      final extra = inv!['credit'] == 1
          ? '\n\nسيُحذف دينها وتُلغى دفعتها المقدمة. التسديدات اللاحقة تبقى رصيداً لصاحبها.'
          : '';
      if (!await confirm(context, 'إلغاء الفاتورة؟\n\n${effects.map(describe).join('\n\n')}$extra')) return;
      await cancelInvoice(db, widget.id);
      await load();
    } on StockError catch (e) {
      if (mounted) toast(context, 'لا يمكن الإلغاء، جزء من ${e.material} بيع أو نقص من المخزون');
    } catch (_) {
      if (mounted) toast(context, 'تعذر الإلغاء');
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = inv;
    if (i == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final note = i['note'] as String;
    return listPage(
      '${i['type'] == 'sale' ? 'فاتورة بيع' : 'فاتورة شراء'} ${widget.id}',
      '${i['party']}\n${(i['date'] as String).substring(0, 10)}، ${i['credit'] == 1 ? 'دين' : 'نقد'}\nالمجموع: ${money(i['total'] as int)}'
          '${note.isEmpty ? '' : '\n$note'}',
      [
        for (final l in lines)
          row('${l['name']}',
              '${qtyText(l['qty'] as int)} ${l['unit']} × ${money(l['price'] as int)}${l['serial'] == '' ? '' : '\nتسلسلي: ${l['serial']}'}',
              money(l['total'] as int)),
        const SizedBox(height: 12),
        if (i['cancelled'] == 1)
          const Center(child: Text('هذه الفاتورة ملغاة', style: TextStyle(color: red)))
        else
          OutlinedButton.icon(onPressed: cancel, icon: const Icon(Icons.undo), label: const Text('إلغاء الفاتورة')),
      ],
    );
  }
}
