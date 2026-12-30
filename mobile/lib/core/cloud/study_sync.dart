import 'dart:math';
import 'package:sqflite/sqflite.dart';
import 'auth_client.dart';

const _shared = [
  'id',
  'subject_tag',
  'mode_id',
  'preset',
  'status',
  'started_at_utc_ms',
  'ended_at_utc_ms',
  'cycles',
  'break_minutes',
  'focus_minutes',
  'timing_integrity',
];

/// Runtime, contact, question and reward records never enter the wire format.
/// Open recall on the most recent completion can still change. Publish after
/// it is answered, skipped or superseded, so retries remain immutable.
Future<List<Json>> studySummaries(Database db, {bool pending = false}) async {
  final rows = await db.rawQuery("""
 SELECT s.*,r.committed_focus_ms,r.strikes,
 count(a.selected_option) AS answered,coalesce(sum(a.is_correct),0) AS correct
 FROM study_sessions s JOIN study_session_runtime r ON s.id=r.session_id
 LEFT JOIN study_recall_attempts a ON s.id=a.session_id
 WHERE s.status IN ('COMPLETED','ABANDONED')
 ${pending ? "AND s.sync_status='PENDING'" : ""}
 GROUP BY s.id
 ${pending ? """HAVING s.recall_count<=count(a.selected_option) OR count(CASE WHEN a.question_id IS NOT NULL AND a.selected_option IS NULL THEN 1 END)=0
 OR EXISTS(SELECT 1 FROM study_sessions other JOIN study_session_runtime rt ON other.id=rt.session_id WHERE other.rowid>s.rowid)""" : ""}
 ORDER BY s.rowid
 """);
  return [for (final row in rows) summaryPayload(row)];
}

Json summaryPayload(Map<String, Object?> row) {
  int n(String key) => row[key] as int;
  final known = n('strike_tracking_available') == 1 || n('strikes') > 0;
  final planned = n('focus_minutes') * n('cycles') * 60;
  return {
    for (final key in _shared) key: row[key],
    'planned_focus_seconds': planned,
    'actual_focus_seconds': n('committed_focus_ms') ~/ 1000,
    'distraction_strikes': known ? n('strikes') : 0,
    'strike_tracking_available': known,
    'recall_total': n('answered'),
    'recall_correct': n('correct'),
  };
}

Future<bool> sendStudy(AuthClient auth, Database db) async {
  final rows = await studySummaries(db, pending: true);
  for (int i = 0; i < rows.length; i += 200) {
    final batch = rows.sublist(i, min(rows.length, i + 200));
    final receipt =
        await auth.call('sync/push', body: {'study_sessions': batch}) as Json;
    final accepted = (receipt['accepted_ids'] as List).toSet();
    if (accepted.length != batch.length ||
        batch.any((r) => !accepted.contains(r['id']))) {
      throw const CloudError(409);
    }
    // The following pull acknowledges only rows with an authoritative server stamp.
  }
  return rows.isNotEmpty;
}

Future<void> mergeStudy(Transaction tx, Object? owner, Json delta) async {
  for (final row in ((delta['study_sessions'] as List?) ?? []).cast<Json>()) {
    if (row['user_id'] != owner) {
      throw const CloudError(403);
    }
    if (!['COMPLETED', 'ABANDONED'].contains(row['status']) ||
        DateTime.tryParse(row['server_updated_at'] as String? ?? '') == null) {
      throw const CloudError(409);
    }
    final prior = (await tx.query(
      'study_sessions',
      where: 'id=?',
      whereArgs: [row['id']],
    )).firstOrNull;
    final metadata = {
      'sync_status': 'SYNCED',
      'server_updated_at': row['server_updated_at'],
    };
    if (prior != null) {
      if (prior['user_id'] != owner ||
          _shared.any((key) => prior[key] != row[key])) {
        throw const CloudError(409);
      }
      await tx.update(
        'study_sessions',
        metadata,
        where: 'id=?',
        whereArgs: [row['id']],
      );
    } else {
      // Imported terminal history has no device runtime, recall prompts or XP.
      await tx.insert('study_sessions', {
        for (final key in _shared) key: row[key],
        'user_id': owner,
        'seed': 0,
        'recall_count': row['recall_total'],
        'strike_tracking_available':
            row['strike_tracking_available'] == true ||
                row['strike_tracking_available'] == 1
            ? 1
            : 0,
        ...metadata,
      });
    }
  }
}
