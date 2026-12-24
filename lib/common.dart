import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

late Database db;
late String dbPath;
const navy = Color(0xFF10263F), gold = Color(0xFFD99A2B);
const green = Color(0xFF0F7B5F), blue = Color(0xFF1F5C99), amber = Color(0xFFB7791F), red = Color(0xFF9B2C2C);

Future<T?> open<T>(BuildContext c, Widget page) => Navigator.push<T>(c, MaterialPageRoute(builder: (_) => page));

void toast(BuildContext c, String m) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));

Widget field(TextEditingController c, String label, {bool number = true, int lines = 1, ValueChanged<String>? onChanged}) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: TextField(
          controller: c,
          maxLines: lines,
          onChanged: onChanged,
          keyboardType: number
              ? const TextInputType.numberWithOptions(decimal: true)
              : (lines > 1 ? TextInputType.multiline : TextInputType.text),
          decoration: InputDecoration(labelText: label)),
    );

Widget thumb(Object? image) => ClipRRect(
    borderRadius: BorderRadius.circular(12),
    child: image == null
        ? Container(width: 56, height: 56, color: const Color(0xFFE5E9F0), child: const Icon(Icons.inventory_2_outlined, color: navy))
        : Image.memory(image as Uint8List, width: 56, height: 56, fit: BoxFit.cover, gaplessPlayback: true));

Future<bool> confirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(content: SingleChildScrollView(child: Text(text)), actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('رجوع')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('تأكيد')),
      ]),
    ) ??
    false;

Future<List<String>?> ask(BuildContext context, String title, List<String> labels, [List<String>? initial]) {
  final c = [for (var i = 0; i < labels.length; i++) TextEditingController(text: initial?[i])];
  return showDialog<List<String>>(
    context: context,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < labels.length; i++)
            field(c[i], labels[i], number: !(labels[i].startsWith('اسم') || labels[i] == 'ملاحظات')),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(d, [for (final x in c) x.text.trim()]), child: const Text('حفظ')),
      ],
    ),
  );
}

Widget row(String title, String sub, String end, [VoidCallback? onTap, Color? color]) => Card(
      color: Colors.white,
      child: ListTile(
        title: Text(title),
        subtitle: Text(sub),
        trailing: Text(end, style: TextStyle(fontWeight: FontWeight.bold, color: color)),
        onTap: onTap,
      ),
    );

Widget listPage(String title, String header, List<Widget> children, [Widget? action]) => Scaffold(
      appBar: AppBar(title: Text(title)),
      floatingActionButton: action,
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), children: [
        Text(header, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        if (children.isEmpty) const Padding(padding: EdgeInsets.all(32), child: Center(child: Text('لا توجد عمليات'))),
        ...children,
      ]),
    );
