import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite/sqflite.dart';
import 'common.dart';
import 'data.dart';
import 'invoices.dart';
import 'screens.dart';

bool isLow(Map<String, Object?> m) => m['stock'] == 0 || (m['stock'] as int) <= (m['min_stock'] as int);

const sorts = {'name': 'الاسم', 'low': 'الأقل كمية', 'high': 'الأكثر كمية', 'value': 'أعلى قيمة', 'new': 'الأحدث'};

int costValue(Map<String, Object?> m) => lineTotal(m['stock'] as int, m['cost'] as int);

/// صفحة المخزون، وتستعمل أيضاً لاختيار مادة للفاتورة (pick)
class MaterialsPage extends StatefulWidget {
  const MaterialsPage({super.key, this.pick = false, this.purchase = false, this.lowOnly = false});
  final bool pick, purchase, lowOnly;
  @override
  State<MaterialsPage> createState() => _MaterialsPageState();
}

class _MaterialsPageState extends State<MaterialsPage> {
  List<Map<String, Object?>> all = [];
  List<String> cats = [];
  String query = '', sort = 'name';
  String? cat;
  late bool lowOnly = widget.lowOnly;
  bool outOnly = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final m = await db.query('materials', where: 'archived = 0');
    final c = await db.query('categories', orderBy: 'id');
    if (!mounted) return;
    setState(() {
      all = m;
      cats = [for (final x in c) x['name'] as String];
      if (!cats.contains(cat)) cat = null;
    });
  }

  List<Map<String, Object?>> get shown {
    final q = norm(query);
    final r = all
        .where((m) =>
            (cat == null || m['category'] == cat) &&
            (!lowOnly || isLow(m)) &&
            (!outOnly || m['stock'] == 0) &&
            (q.isEmpty || norm('${m['name']} ${m['specs']} ${m['barcode']}').contains(q)))
        .toList();
    int n(Map<String, Object?> m, String k) => m[k] as int;
    r.sort((a, b) => switch (sort) {
          'low' => n(a, 'stock').compareTo(n(b, 'stock')),
          'high' => n(b, 'stock').compareTo(n(a, 'stock')),
          'value' => costValue(b).compareTo(costValue(a)),
          'new' => n(b, 'id').compareTo(n(a, 'id')),
          _ => (a['name'] as String).compareTo(b['name'] as String),
        });
    return r;
  }

  Widget summary() {
    Widget stat(String t, String v) => Expanded(
          child: Column(children: [
            Text(t, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            FittedBox(child: Text(v, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold))),
          ]),
        );
    final low = all.where(isLow).length;
    return Container(
      color: navy,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Column(children: [
        if (low > 0)
          Card(
            color: const Color(0xFFFFF3DC),
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.warning_amber, color: amber),
              title: Text('$low مادة وصلت حد التنبيه', style: const TextStyle(fontWeight: FontWeight.bold)),
              trailing: Text(lowOnly ? 'عرض الكل' : 'عرضها'),
              onTap: () => setState(() => lowOnly = !lowOnly),
            ),
          ),
        Row(children: [
          stat('قيمة المخزون (كلفة)', money(all.fold<int>(0, (s, m) => s + costValue(m)))),
          stat('قيمته بسعر البيع', money(all.fold<int>(0, (s, m) => s + lineTotal(m['stock'] as int, m['sale_price'] as int)))),
        ]),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text('${all.length} مادة', style: const TextStyle(color: Colors.white)),
          FilterChip(label: const Text('نافدة'), selected: outOnly, onSelected: (v) => setState(() => outOnly = v)),
          FilterChip(
              label: Text('منخفضة ($low)'),
              selected: lowOnly,
              onSelected: (v) => setState(() => lowOnly = v)),
        ]),
      ]),
    );
  }

  Widget tile(Map<String, Object?> m) {
    final stock = m['stock'] as int;
    final color = stock == 0 ? red : (isLow(m) ? amber : green);
    return Card(
      color: Colors.white,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          if (widget.pick) {
            Navigator.pop(context, m);
          } else {
            await open(context, MaterialDetailPage(m['id'] as int));
            load();
          }
        },
        child: Container(
          decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: color, width: 5))),
          padding: const EdgeInsets.all(10),
          child: Row(children: [
            thumb(m['image']),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(m['name'] as String, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                Text(m['category'] as String, style: const TextStyle(color: Colors.black54)),
                Text('شراء ${money(m['cost'] as int)}، بيع ${money(m['sale_price'] as int)}', style: const TextStyle(fontSize: 12)),
              ]),
            ),
            Column(children: [
              Text(qtyText(stock), style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.bold)),
              Text(stock == 0 ? 'نفدت' : m['unit'] as String, style: TextStyle(color: color)),
            ]),
            if (!widget.pick)
              IconButton(
                  tooltip: 'تعديل المادة',
                  icon: const Icon(Icons.edit_outlined, color: navy),
                  onPressed: () async {
                    await open(context, MaterialForm(old: m));
                    load();
                  }),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rows = shown;
    return Scaffold(
      appBar: AppBar(title: Text(widget.pick ? 'اختر المادة' : 'المخزون'), actions: [
        PopupMenuButton<String>(
          tooltip: 'ترتيب',
          icon: const Icon(Icons.sort),
          initialValue: sort,
          onSelected: (v) => setState(() => sort = v),
          itemBuilder: (_) => [for (final s in sorts.entries) PopupMenuItem(value: s.key, child: Text(s.value))],
        ),
        if (!widget.pick)
          TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: Colors.white),
              icon: const Icon(Icons.settings),
              label: const Text('الإعدادات'),
              onPressed: () async {
                await open(context, const SettingsPage());
                load();
              }),
      ]),
      floatingActionButton: !widget.pick ? null : FloatingActionButton.extended(
          onPressed: () async {
            final id = await open<int>(context, MaterialForm(fromPurchase: widget.purchase));
            if (id == null) return;
            if (widget.pick) {
              final m = await materialById(db, id);
              if (context.mounted) Navigator.pop(context, m);
            } else {
              load();
            }
          },
          icon: const Icon(Icons.add),
          label: const Text('مادة جديدة')),
      body: Column(children: [
        if (!widget.pick) summary(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'ابحث بالاسم أو الملاحظات'),
            onChanged: (v) => setState(() => query = v),
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final c in [null, ...cats])
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: ChoiceChip(label: Text(c ?? 'الكل'), selected: cat == c, onSelected: (_) => setState(() => cat = c)),
              ),
          ]),
        ),
        Expanded(
          child: rows.isEmpty
              ? Center(child: Text(widget.pick ? 'لا توجد مواد. اضغط "مادة جديدة"' : 'لا توجد مواد. اضغط "إضافة مادة" في الأسفل'))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 88),
                  itemCount: rows.length,
                  itemBuilder: (_, i) => tile(rows[i])),
        ),
      ]),
    );
  }
}

const kinds = {
  'opening': 'رصيد أول', 'purchase': 'شراء', 'sale': 'بيع', 'adjust': 'تعديل يدوي',
  'cancel_sale': 'إلغاء بيع', 'cancel_purchase': 'إلغاء شراء', 'reconcile': 'فرق غير مسجل سابقاً',
  'base': 'رصيد عند التحديث', 'cost_edit': 'تعديل متوسط الكلفة',
};

/// صفحة المادة وحركاتها
class MaterialDetailPage extends StatefulWidget {
  const MaterialDetailPage(this.id, {super.key});
  final int id;
  @override
  State<MaterialDetailPage> createState() => _MaterialDetailPageState();
}

class _MaterialDetailPageState extends State<MaterialDetailPage> {
  Map<String, Object?>? m;
  List<Map<String, Object?>> moves = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await materialById(db, widget.id);
    final h = await db.query('movements', where: 'material_id = ?', whereArgs: [widget.id], orderBy: 'id DESC');
    if (mounted) {
      setState(() {
        m = r;
        moves = h;
      });
    }
  }

  Future<void> adjust() async {
    final v = await ask(context, 'الكمية الفعلية', ['الكمية']);
    if (v == null || !mounted) return;
    final q = parseQty(v[0]);
    if (q == null) return toast(context, 'كمية غير صحيحة');
    await adjustStock(db, widget.id, q);
    load();
  }

  Future<void> setMin() async {
    final v = await ask(context, 'نبّهني عندما تصل الكمية إلى', ['الحد الأدنى'], [qtyText(m!['min_stock'] as int).replaceAll(',', '')]);
    if (v == null || !mounted) return;
    final q = parseQty(v[0]);
    if (q == null) return toast(context, 'كمية غير صحيحة');
    await db.update('materials', {'min_stock': q}, where: 'id = ?', whereArgs: [widget.id]);
    load();
  }

  Future<void> trade(bool sale) async {
    await open(context, InvoicePage(sale: sale, material: m));
    load();
  }

  Future<void> remove() async {
    if (!await confirm(context, 'حذف المادة؟ سجل عملياتها يبقى')) return;
    // إخفاء بدل الحذف حتى تبقى الفواتير والأرباح صحيحة
    await db.update('materials', {'archived': 1, 'name': '${m!['name']} (محذوفة ${widget.id})', 'barcode': ''},
        where: 'id = ?', whereArgs: [widget.id]);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final x = m;
    if (x == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final unit = x['unit'] as String;
    Widget info(String t, String v) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(t, style: const TextStyle(color: Colors.black54)),
            Text(v, style: const TextStyle(fontWeight: FontWeight.bold)),
          ]),
        );
    final image = x['image'] as Uint8List?;
    final notes = x['specs'] as String, barcode = x['barcode'] as String, warranty = x['warranty'] as int;
    return Scaffold(
      appBar: AppBar(title: Text(x['name'] as String), actions: [
        IconButton(
            tooltip: 'تعديل',
            icon: const Icon(Icons.edit),
            onPressed: () async {
              await open(context, MaterialForm(old: x));
              load();
            }),
        IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete), onPressed: remove),
      ]),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        if (image != null) Image.memory(image, height: 180, fit: BoxFit.contain),
        Card(
          color: Colors.white,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              info('الكمية', '${qtyText(x['stock'] as int)} $unit'),
              info('الصنف', x['category'] as String),
              info('متوسط كلفة الشراء', money(x['cost'] as int)),
              info('آخر سعر شراء', money(x['last_buy'] as int)),
              info('سعر البيع', money(x['sale_price'] as int)),
              info('قيمة الموجود (كلفة)', money(costValue(x))),
              info('حد التنبيه', '${qtyText(x['min_stock'] as int)} $unit'),
              if (barcode.isNotEmpty) info('باركود (بيانات قديمة)', barcode),
              if (warranty > 0) info('ضمان (بيانات قديمة)', '$warranty شهر'),
              if (notes.isNotEmpty) Align(alignment: AlignmentDirectional.centerStart, child: Text(notes)),
            ]),
          ),
        ),
        Wrap(spacing: 8, children: [
          FilledButton.icon(onPressed: () => trade(true), icon: const Icon(Icons.point_of_sale), label: const Text('بيع')),
          FilledButton.icon(onPressed: () => trade(false), icon: const Icon(Icons.local_shipping), label: const Text('شراء')),
          OutlinedButton.icon(onPressed: adjust, icon: const Icon(Icons.scale), label: const Text('تعديل الكمية')),
          OutlinedButton.icon(onPressed: setMin, icon: const Icon(Icons.notifications_none), label: const Text('حد التنبيه')),
        ]),
        const Padding(padding: EdgeInsets.all(8), child: Text('حركات المادة', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
        if (moves.isEmpty) const Center(child: Text('لا توجد حركات')),
        for (final h in moves)
          row(
            '${kinds[h['kind']]}${h['invoice_id'] == null ? '' : ' (فاتورة ${h['invoice_id']})'}',
            '${(h['date'] as String).isEmpty ? 'قبل التحديث' : (h['date'] as String).substring(0, 16).replaceFirst('T', ' ')}\n'
                'قبل: ${qtyText(h['qty_before'] as int)}   بعد: ${qtyText(h['qty_after'] as int)}',
            '${(h['qty_after'] as int) > (h['qty_before'] as int) ? '+' : ''}${qtyText((h['qty_after'] as int) - (h['qty_before'] as int))}',
            h['invoice_id'] == null
                ? null
                : () async {
                    await open(context, InvoiceView(h['invoice_id'] as int));
                    load();
                  },
            (h['qty_after'] as int) >= (h['qty_before'] as int) ? green : red,
          ),
      ]),
    );
  }
}

/// ثمانية حقول: الاسم، الصنف، الوحدة، الكمية، الشراء، البيع، الصورة، الملاحظات
class MaterialForm extends StatefulWidget {
  const MaterialForm({super.key, this.old, this.fromPurchase = false});
  final Map<String, Object?>? old;
  final bool fromPurchase;
  @override
  State<MaterialForm> createState() => _MaterialFormState();
}

class _MaterialFormState extends State<MaterialForm> {
  final name = TextEditingController(), notes = TextEditingController(), buy = TextEditingController(),
      price = TextEditingController(), qty = TextEditingController(text: '0');
  List<String> cats = [], units = [];
  String? cat, unit;
  Uint8List? image;
  bool busy = false;
  bool get editing => widget.old != null;

  @override
  void initState() {
    super.initState();
    final m = widget.old;
    if (m != null) {
      name.text = m['name'] as String;
      notes.text = m['specs'] as String;
      buy.text = '${m['cost']}';
      price.text = '${m['sale_price']}';
      cat = m['category'] as String;
      unit = m['unit'] as String;
      image = m['image'] as Uint8List?;
    }
    loadLists();
  }

  Future<void> loadLists() async {
    final c = await db.query('categories', orderBy: 'id'), u = await db.query('units', orderBy: 'id');
    if (!mounted) return;
    setState(() {
      cats = [for (final x in c) x['name'] as String];
      units = [for (final x in u) x['name'] as String];
      cat ??= cats.first;
      unit ??= units.first;
    });
  }

  Future<void> photo(ImageSource source) async {
    try {
      final f = await ImagePicker().pickImage(source: source, maxWidth: 480, maxHeight: 480, imageQuality: 70);
      if (f == null) return;
      final bytes = await f.readAsBytes();
      if (mounted) setState(() => image = bytes);
    } catch (_) {
      if (mounted) toast(context, 'تعذر جلب الصورة');
    }
  }

  Future<void> save() async {
    if (busy || cat == null || unit == null) return;
    final n = name.text.trim();
    final s = parseAmount(price.text), b = parseAmount(buy.text);
    final q = editing || widget.fromPurchase ? 0 : parseQty(qty.text);
    if (n.isEmpty || s == null || s == 0 || b == null || b == 0 || q == null) {
      return toast(context, 'تأكد من الاسم والأسعار والكمية');
    }
    busy = true;
    try {
      final data = <String, Object?>{
        'name': n, 'category': cat, 'unit': unit, 'sale_price': s, 'image': image, 'specs': notes.text.trim(),
      };
      int id;
      if (editing) {
        id = widget.old!['id'] as int;
        await updateMaterial(db, id, data, b);
      } else {
        id = await createMaterial(db, data, b, q);
      }
      if (!mounted) return;
      toast(context, 'تم الحفظ');
      Navigator.pop(context, id);
    } on DatabaseException catch (e) {
      busy = false;
      if (mounted) toast(context, e.isUniqueConstraintError() ? 'الاسم موجود مسبقاً' : 'تعذر الحفظ');
    }
  }

  Widget drop(String label, String table, String? value, List<String> items, void Function(String) onPick) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          Expanded(
            child: DropdownButtonFormField<String>(
              key: ValueKey('$table-$value-${items.length}'),
              value: items.contains(value) ? value : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: label),
              items: [for (final x in items) DropdownMenuItem(value: x, child: Text(x))],
              onChanged: (x) => onPick(x!),
            ),
          ),
          IconButton(
              tooltip: 'إضافة $label',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () async {
                final v = await ask(context, 'إضافة $label', ['اسم $label']);
                if (v == null || v[0].isEmpty) return;
                await db.insert(table, {'name': v[0]}, conflictAlgorithm: ConflictAlgorithm.ignore);
                onPick(v[0]);
                await loadLists();
              }),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final b = parseAmount(buy.text), s = parseAmount(price.text);
    void refresh(String _) => setState(() {});
    return Scaffold(
      appBar: AppBar(title: Text(editing ? 'تعديل مادة' : 'إضافة مادة')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          field(name, 'اسم المادة', number: false),
          drop('الصنف', 'categories', cat, cats, (x) => setState(() => cat = x)),
          drop('الوحدة', 'units', unit, units, (x) => setState(() => unit = x)),
          if (!editing && !widget.fromPurchase) field(qty, 'الكمية'),
          if (widget.fromPurchase)
            const Padding(padding: EdgeInsets.only(top: 12), child: Text('الكمية تُكتب في فاتورة الشراء بعد الحفظ')),
          if (editing)
            Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('الكمية ${qtyText(widget.old!['stock'] as int)}، وتعديلها من صفحة المادة')),
          field(buy, editing ? 'سعر الشراء، متوسط الكلفة (د.ع)' : 'سعر الشراء (د.ع)', onChanged: refresh),
          field(price, 'سعر البيع (د.ع)', onChanged: refresh),
          if (b != null && s != null && b > 0)
            Text('ربح الوحدة: ${money(s - b)}', style: TextStyle(fontWeight: FontWeight.bold, color: s < b ? red : green)),
          const SizedBox(height: 12),
          Row(children: [
            thumb(image),
            const SizedBox(width: 8),
            const Expanded(child: Text('صورة (اختياري)')),
            IconButton(tooltip: 'كاميرا', onPressed: () => photo(ImageSource.camera), icon: const Icon(Icons.photo_camera)),
            IconButton(tooltip: 'المعرض', onPressed: () => photo(ImageSource.gallery), icon: const Icon(Icons.photo_library)),
          ]),
          field(notes, 'ملاحظات (اختياري)', number: false, lines: 3),
          const SizedBox(height: 16),
          FilledButton(onPressed: save, child: const Text('حفظ المادة')),
        ]),
      ),
    );
  }
}

/// إضافة وتعديل الأصناف والوحدات
class ListsPage extends StatefulWidget {
  const ListsPage({super.key});
  @override
  State<ListsPage> createState() => _ListsPageState();
}

class _ListsPageState extends State<ListsPage> {
  String table = 'categories';
  List<String> items = [];

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final r = await db.query(table, orderBy: 'id');
    if (mounted) setState(() => items = [for (final x in r) x['name'] as String]);
  }

  Future<void> edit([String? old]) async {
    final v = await ask(context, old == null ? 'إضافة' : 'تعديل', ['اسم'], old == null ? null : [old]);
    if (v == null || v[0].isEmpty || v[0] == old) return;
    try {
      if (old == null) {
        await db.insert(table, {'name': v[0]});
      } else {
        await renameEntry(db, table, table == 'categories' ? 'category' : 'unit', old, v[0]);
      }
    } on DatabaseException {
      if (mounted) toast(context, 'الاسم موجود مسبقاً');
    }
    load();
  }

  Future<void> remove(String name) async {
    if (!await confirm(context, 'حذف "$name"؟')) return;
    final done = await deleteEntry(db, table, table == 'categories' ? 'category' : 'unit', name);
    if (!done && mounted) toast(context, 'لا يمكن حذفه لأنه مستعمل أو هو الوحيد');
    load();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('الأصناف والوحدات')),
        floatingActionButton: FloatingActionButton.extended(onPressed: edit, icon: const Icon(Icons.add), label: const Text('إضافة')),
        body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), children: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'categories', label: Text('الأصناف')),
              ButtonSegment(value: 'units', label: Text('الوحدات')),
            ],
            selected: {table},
            onSelectionChanged: (v) {
              table = v.first;
              items = [];
              load();
            },
          ),
          for (final x in items)
            Card(
              color: Colors.white,
              child: ListTile(
                title: Text(x),
                subtitle: const Text('اضغط للتعديل'),
                trailing: IconButton(tooltip: 'حذف', icon: const Icon(Icons.delete_outline), onPressed: () => remove(x)),
                onTap: () => edit(x),
              ),
            ),
        ]),
      );
}
