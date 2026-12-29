import 'package:flutter/material.dart';
import 'common.dart';

class BackupPage extends StatelessWidget {
  const BackupPage({super.key});
  @override
  Widget build(BuildContext context) => listPage(
      'النسخ الاحتياطي', 'غير متاح في النسخة التجريبية', const [Text('النسخ والاستعادة يعملان في تطبيق Android فقط.')]);
}
