/// يتتبع استيرادات المشروع كما يختارها المترجم للويب ولأندرويد
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

const _web = {'dart.library.js_interop', 'dart.library.html', 'dart.library.js'};
const _io = {'dart.library.io', 'dart.library.ffi'};

/// يرجع ملفات المشروع (داخل lib) والمكتبات الخارجية التي يصل إليها [entry]
({Set<String> files, Set<String> external}) _walk(String entry, Set<String> defined) {
  final files = <String>{}, external = <String>{}, queue = [entry];
  while (queue.isNotEmpty) {
    final file = queue.removeLast();
    if (!files.add(file)) continue;
    final source = File('lib/$file').readAsStringSync().replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');
    for (final d in RegExp(r'^\s*(?:import|export|part)\s+([^;]+);', multiLine: true).allMatches(source)) {
      final body = d[1]!;
      var uri = RegExp('[\'"]([^\'"]+)[\'"]').firstMatch(body)![1]!;
      for (final c in RegExp('if\\s*\\(\\s*([\\w.]+)\\s*\\)\\s*[\'"]([^\'"]+)[\'"]').allMatches(body)) {
        if (defined.contains(c[1])) {
          uri = c[2]!;
          break;
        }
      }
      if (uri.startsWith('package:mawad_store/')) {
        queue.add(uri.substring('package:mawad_store/'.length));
      } else if (uri.contains(':')) {
        external.add(uri);
      } else {
        queue.add(Uri.parse(file).resolve(uri).path);
      }
    }
  }
  return (files: files, external: external);
}

void main() {
  test('مسار الويب لا يصل إلى كود أندرويد', () {
    final web = _walk('main_web.dart', _web);
    expect(web.files, containsAll(['app.dart', 'screens.dart', 'backup_entry.dart', 'backup_page_web.dart']));
    for (final f in ['main.dart', 'backup.dart', 'backup_page.dart']) {
      expect(web.files, isNot(contains(f)));
    }
    for (final bad in ['dart:io', 'dart:ffi', 'dart:isolate', 'dart:mirrors', 'package:file_picker/', 'package:sqflite_common_ffi/']) {
      expect(web.external.where((u) => u.startsWith(bad)), isEmpty, reason: bad);
    }
  });

  test('مسار أندرويد يبقى على صفحة النسخ الأصلية', () {
    final android = _walk('main.dart', _io);
    expect(android.files, containsAll(['app.dart', 'backup.dart', 'backup_page.dart']));
    expect(android.files, isNot(contains('backup_page_web.dart')));
  });
}
