import 'dart:convert';
import 'package:sqflite/sqflite.dart';

/// Called inside sqflite's schema creation transaction. An invalid asset rolls
/// back both DDL and seed data, so Android cannot observe a half-built bank.
Future<void> seedQuestions(DatabaseExecutor db, String source) async {
  final questions = (jsonDecode(source) as List<Object?>)
      .cast<Map<String, Object?>>();
  final prompts = <String>{};
  final groups = <String>{};
  final batch = db.batch();
  for (final row in questions) {
    final options = [
      for (final letter in 'abcd'.split(''))
        (row['option_$letter'] as String).trim(),
    ];
    final prompt = (row['question_text'] as String).trim();
    if (options.toSet().length != 4 ||
        options.contains('') ||
        prompt.isEmpty ||
        !prompts.add(prompt)) {
      throw const FormatException('Invalid question catalog');
    }
    groups.add('${row['category']}/${row['difficulty']}');
    batch.insert('question_bank', row);
  }
  for (final category in ['GK', 'APTITUDE', 'REASONING']) {
    for (int level = 1; level <= 3; level++) {
      if (!groups.contains('$category/$level')) {
        throw FormatException('Missing $category level $level');
      }
    }
  }
  await batch.commit(noResult: true);
}
