import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';
import '../../core/database/app_database.dart';
import 'study_engine.dart';

typedef Row = Map<String, Object?>;

class StudyStore {
  final AppDatabase app;
  StudyStore(this.app);
  Future<StudyClock> clock([StudySession? current]) async {
    final data = await app.bridge.studyClock(current?.id);
    if (current != null && data['revision'] != current.revision) {
      throw StateError('Session changed');
    }
    return StudyClock(data['utc']!, data['elapsed']!, data['boot']!);
  }

  Row _runtime(StudySession s) => {
    'boot_count': s.last.boot,
    'last_elapsed_ms': s.last.elapsed,
    'last_utc_ms': s.last.utc,
    'elapsed_ms': s.elapsed,
    'committed_focus_ms': s.committed,
    'phase_end_utc_ms': s.phaseEndUtc,
    'warning_until_utc_ms': s.warningUntil,
    'revision': s.revision,
    'strikes': s.strikes,
  };
  Future<Set<String>> unlocked() async => (await (await app.database).query(
    'focus_mode_unlocks',
  )).map((r) => r['mode_id'] as String).toSet();
  Future<StudySession> start(StudyPlan plan, {bool tracking = false}) async {
    final db = await app.database;
    final session = StudySession(const Uuid().v4(), plan, await clock());
    await db.transaction((t) async {
      final owner = (await t.query(
        'user_profile',
        columns: ['id'],
      )).single['id'];
      if ((await t.query(
        'focus_mode_unlocks',
        where: 'user_id=? AND mode_id=?',
        whereArgs: [owner, plan.scene],
      )).isEmpty) {
        throw StateError('Scene locked');
      }
      await t.insert('study_sessions', {
        'strike_tracking_available': tracking ? 1 : 0,
        'id': session.id,
        'user_id': owner,
        'status': 'RUNNING',
        'timing_integrity': 'MONOTONIC',
        'subject_tag': plan.subject,
        'preset': plan.preset,
        'mode_id': plan.scene,
        'seed': plan.seed,
        'focus_minutes': plan.minutes,
        'cycles': plan.cycles,
        'break_minutes': plan.breakMinutes,
        'recall_count': plan.recall,
        'started_at_utc_ms': session.last.utc,
      });
      await t.insert('study_session_runtime', {
        'session_id': session.id,
        ..._runtime(session),
      });
      for (final (i, pkg) in plan.apps.indexed) {
        await t.insert('study_session_apps', {
          'session_id': session.id,
          'slot': i + 1,
          'app_ref': pkg,
        });
      }
    });
    return session;
  }

  Future<StudySession?> latest() async {
    final db = await app.database;
    final rows = await db.rawQuery(
      'SELECT s.*,r.* FROM study_sessions s JOIN study_session_runtime r ON s.id=r.session_id ORDER BY s.rowid DESC LIMIT 1',
    );
    if (rows.isEmpty) return null;
    final r = rows.single;
    int n(String k) => r[k] as int;
    String str(String k) => r[k] as String;
    final apps = await db.query(
      'study_session_apps',
      where: 'session_id=?',
      whereArgs: [r['id']],
      orderBy: 'slot',
    );
    final plan = StudyPlan(
      subject: str('subject_tag'),
      preset: str('preset'),
      scene: str('mode_id'),
      seed: n('seed'),
      minutes: n('focus_minutes'),
      cycles: n('cycles'),
      breakMinutes: n('break_minutes'),
      recall: n('recall_count'),
      apps: apps.map((a) => a['app_ref'] as String).toList(),
    );
    return StudySession(
      str('id'),
      plan,
      StudyClock(n('last_utc_ms'), n('last_elapsed_ms'), n('boot_count')),
      status: StudyStatus.values.byName(str('status').toLowerCase()),
      elapsed: n('elapsed_ms'),
      revision: n('revision'),
      strikes: n('strikes'),
      warningUntil: r['warning_until_utc_ms'] as int?,
      verified: r['timing_integrity'] == 'MONOTONIC',
    );
  }

  Future<StudySession> reconcile(
    StudySession old, {
    bool abandon = false,
    bool warn = false,
  }) async {
    if (!old.active) return old;
    final s = old.advance(await clock(old), abandon: abandon, warn: warn);
    await (await app.database).transaction((t) async {
      final changed = await t.update(
        'study_session_runtime',
        _runtime(s),
        where: 'session_id=? AND revision=?',
        whereArgs: [s.id, old.revision],
      );
      if (changed != 1) throw StateError('Stale focus checkpoint');
      await t.update(
        'study_sessions',
        {
          'status': s.status.name.toUpperCase(),
          'timing_integrity': s.verified ? 'MONOTONIC' : 'UNVERIFIED',
          'ended_at_utc_ms': s.active ? null : s.last.utc,
        },
        where: 'id=?',
        whereArgs: [s.id],
      );
      if (s.status != StudyStatus.completed || !s.verified) return;
      await _award(t, s.id, 'COMPLETION', s.committed ~/ 60000);
      if (s.plan.recall == 0) return;
      final bank = await t.rawQuery(
        """
       SELECT q.id,q.source_type FROM question_bank q JOIN study_sessions s ON s.id=?
       WHERE (q.source_type='AI_STUDY_NOTE' AND q.user_id=s.user_id)
          OR (q.source_type='BUILTIN' AND q.category='GK')
       ORDER BY q.source_type='BUILTIN',random() LIMIT ?
     """,
        [s.id, s.plan.recall],
      );
      for (final (i, q) in bank.indexed) {
        await t.insert('study_recall_attempts', {
          'session_id': s.id,
          'slot': i + 1,
          'question_id': q['id'],
          'source_type': q['source_type'],
        });
      }
    });
    return s;
  }

  Future<void> _award(Transaction t, String id, String key, int points) async {
    await t.insert('focus_xp_ledger', {
      'session_id': id,
      'reward_key': key,
      'points': points,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<int> xp([String? session]) async => Sqflite.firstIntValue(
    await (await app.database).rawQuery(
      """SELECT coalesce(sum(points),0) FROM focus_xp_ledger l
      JOIN study_sessions s ON s.id=l.session_id
      WHERE s.status='COMPLETED' AND s.timing_integrity='MONOTONIC'
      ${session == null ? "" : " AND session_id=?"}""",
      [?session],
    ),
  )!;
  Future<List<Row>> questions(String id) async => (await app.database).rawQuery(
    """
   SELECT a.slot,a.source_type,a.selected_option,a.is_correct,q.question_text,q.option_a,q.option_b,q.option_c,q.option_d,q.explanation
   FROM study_recall_attempts a JOIN question_bank q ON q.id=a.question_id JOIN study_sessions s ON s.id=a.session_id
   WHERE a.session_id=? AND (q.source_type='BUILTIN' OR q.user_id=s.user_id) AND (a.selected_option IS NOT NULL OR (s.sync_status='PENDING' AND s.recall_count>(SELECT count(selected_option) FROM study_recall_attempts WHERE session_id=s.id))) ORDER BY a.slot""",
    [id],
  );
  Future<bool> answer(String id, int slot, String option) async =>
      (await app.database).transaction((t) async {
        if (!const ['A', 'B', 'C', 'D'].contains(option)) {
          throw ArgumentError('Invalid answer');
        }
        final changed = await t.rawUpdate(
          """UPDATE study_recall_attempts SET selected_option=?,
      is_correct=(SELECT correct_option=? FROM question_bank WHERE id=question_id)
      WHERE session_id=? AND slot=? AND selected_option IS NULL AND question_id IS NOT NULL
      AND (SELECT count(selected_option) FROM study_recall_attempts prior WHERE prior.session_id=study_recall_attempts.session_id) <
          (SELECT recall_count FROM study_sessions WHERE id=study_recall_attempts.session_id AND sync_status='PENDING')
      AND EXISTS(SELECT 1 FROM study_sessions s JOIN question_bank q ON q.id=study_recall_attempts.question_id
        WHERE s.id=? AND s.status='COMPLETED' AND s.timing_integrity='MONOTONIC' AND (q.source_type='BUILTIN' OR q.user_id=s.user_id))""",
          [option, option, id, slot, id],
        );
        if (changed != 1) return false;
        final correct =
            (await t.query(
              'study_recall_attempts',
              where: 'session_id=? AND slot=?',
              whereArgs: [id, slot],
            )).single['is_correct'] ==
            1;
        if (correct) await _award(t, id, 'RECALL_$slot', 5);
        return correct;
      });
}
