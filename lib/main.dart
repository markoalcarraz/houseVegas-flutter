import 'package:flutter/material.dart';

import 'data/local/db.dart';
import 'ui/floors_page.dart';

void main() {
  final db = AppDb();
  runApp(MaterialApp(
    title: 'House Vegas',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(colorSchemeSeed: const Color(0xFF6A1B9A), useMaterial3: true),
    home: FloorsPage(db: db),
  ));
}
