"""Run with Python 3.11+. Exercises the shipped SQLite schema and catalog."""
import json
from pathlib import Path
import sqlite3
import unittest
from uuid import UUID, uuid4

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'mobile/assets/data'
SCHEMA = (ROOT / 'docs/schema.sql').read_text(encoding='utf-8')
BANK = json.loads((DATA / 'question_bank_v1.json').read_text(encoding='utf-8'))
TODAY = '2026-12-31'
TOMORROW = '2027-01-01'


def uid():
    return str(uuid4())


class Storage(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(':memory:', isolation_level=None)
        self.addCleanup(self.db.close)
        self.db.row_factory = sqlite3.Row
        self.sql = self.db.execute
        self.db.executescript(SCHEMA)
        self.user = uid()
        self.profile(29, 'COGNITIVE_FRICTION')
        for package, grant in [('video', 5), ('social', 10)]:
            self.sql("""INSERT INTO app_limits
                (id,user_id,package_name,app_label,daily_limit_minutes,extension_minutes)
                VALUES (?,?,?,?,1,?)""", (uid(), self.user, package, package, grant))
            self.day(package, TODAY, 60)
        keys = list(BANK[0])
        self.db.executemany(
            f"INSERT INTO question_bank ({','.join(keys)}) VALUES ({','.join(':'+k for k in keys)})",
            BANK,
        )

    def profile(self, age, mode):
        self.sql("""INSERT OR REPLACE INTO user_profile
            (id,full_name,email,phone_number,age,protection_mode,is_onboarding_complete)
            VALUES (?,'name','email','phone',?,?,1)""", (self.user, age, mode))

    def day(self, pkg, day, spent=0):
        self.sql("""INSERT INTO daily_usage_logs
            (id,user_id,package_name,usage_date,used_seconds) VALUES (?,?,?,?,?)""",
                 (uid(), self.user, pkg, day, spent))

    def state(self, pkg='video', day=TODAY):
        return self.sql("SELECT * FROM daily_usage_logs WHERE package_name=? AND usage_date=?",
                        (pkg, day)).fetchone()

    def issue(self, pkg='video', level=None):
        row = self.state(pkg)
        level = level or min(row['extensions_count'] + 1, 3)
        question = self.sql('SELECT * FROM question_bank WHERE difficulty=? LIMIT 1', (level,)).fetchone()
        offer = uid()
        self.sql('UPDATE daily_usage_logs SET pending_question_id=?,pending_attempt_id=? WHERE id=?',
                 (question['id'], offer, row['id']))
        return offer, question

    def submit(self, offer, q, pkg='video', right=True, award=None, day=TODAY):
        option = q['correct_option']
        if not right:
            option = 'B' if option == 'A' else 'A'
        if award is None:
            award = (5 if pkg == 'video' else 10) if right else 0
        after = self.state(pkg)['lives_remaining'] - int(not right)
        self.sql("""INSERT INTO unlock_attempts
            (id,user_id,package_name,usage_date,question_id,selected_option,is_correct,
            extension_granted_minutes,lives_after_attempt,attempted_ms,elapsed_ms,boot_count)
            VALUES (?,?,?,?,?,?,?,?,?,1798675200500,10000,1)""",
            (offer, self.user, pkg, day, q['id'], option, int(right), award, after))

    def test_bank_and_schema_match_assets(self):
        self.assertEqual(SCHEMA, (DATA / 'schema.sql').read_text(encoding='utf-8'))
        self.assertEqual(len({r['question_text'] for r in BANK}), 600)
        self.assertEqual({(r['category'], r['difficulty']) for r in BANK},
                         {(c, d) for c in ['GK','APTITUDE','REASONING'] for d in [1, 2, 3]})
        for row in BANK:
            self.assertEqual(UUID(row['id']).version, 4)
            self.assertEqual(len({row['option_'+letter] for letter in 'abcd'}), 4)
            self.assertTrue(row['option_'+row['correct_option'].lower()])
        self.assertFalse(self.sql('PRAGMA foreign_key_check').fetchall())

    def test_profile_cannot_be_unlocked_or_replaced(self):
        for clause in ['age=28', 'age=30,protection_mode="GENTLE_WELLNESS"',
                       'is_onboarding_complete=0', 'protection_mode="GENTLE_WELLNESS"']:
            with self.assertRaises(sqlite3.IntegrityError):
                self.sql('UPDATE user_profile SET ' + clause)
        with self.assertRaises(sqlite3.IntegrityError):
            self.profile(30, 'GENTLE_WELLNESS')
        with self.assertRaises(sqlite3.IntegrityError):
            self.sql('DELETE FROM user_profile')
        self.sql("UPDATE user_profile SET sync_status='SYNCED'")

    def test_routing_and_gentle_mode(self):
        other = sqlite3.connect(':memory:')
        self.addCleanup(other.close)
        other.executescript(SCHEMA)
        for age, mode in [(29, 'GENTLE_WELLNESS'), (30, 'COGNITIVE_FRICTION'),
                          (4, 'COGNITIVE_FRICTION'), (121, 'GENTLE_WELLNESS')]:
            with self.assertRaises(sqlite3.IntegrityError):
                other.execute("""INSERT INTO user_profile
                    (id,full_name,email,phone_number,age,protection_mode) VALUES (?,'x','y','z',?,?)""",
                    (uid(), age, mode))

    def test_both_grant_sizes_and_replays(self):
        for pkg, seconds in [('video', 300), ('social', 600)]:
            offer, q = self.issue(pkg)
            self.submit(offer, q, pkg)
            self.assertEqual(self.state(pkg)['granted_extension_seconds'], seconds)
            self.assertEqual(self.state(pkg)['extensions_count'], 1)
            self.assertEqual(self.state(pkg)['lives_remaining'], 3)
            with self.assertRaises(sqlite3.IntegrityError):
                self.submit(offer, q, pkg)
        with self.assertRaises(sqlite3.IntegrityError):
            self.sql('UPDATE unlock_attempts SET selected_option="B"')
        self.sql("UPDATE unlock_attempts SET sync_status='SYNCED'")

    def test_wrong_cooldown_hard_lock_and_midnight(self):
        for lives in [2, 1, 0]:
            self.submit(*self.issue(), right=False)
            row = self.state()
            self.assertEqual(row['lives_remaining'], lives)
            self.assertEqual(row['cooldown_elapsed_ms'], 40000)
            self.assertEqual(row['cooldown_until_utc'], '2026-12-31T00:00:30.500Z')
            self.assertEqual(row['is_hard_locked'], int(lives == 0))
            self.assertEqual(self.state('social')['lives_remaining'], 3)
            with self.assertRaises(sqlite3.IntegrityError):
                self.submit(*self.issue())
            # Simulate the service clearing the cooldown after its monotonic check.
            self.sql("""UPDATE daily_usage_logs SET cooldown_until_utc=NULL,
                cooldown_elapsed_ms=NULL,cooldown_boot=NULL WHERE package_name='video'""")
        with self.assertRaises(sqlite3.IntegrityError):
            self.submit(*self.issue())
        with self.assertRaises(sqlite3.IntegrityError):
            self.sql('UPDATE daily_usage_logs SET lives_remaining=3,is_hard_locked=0')
        self.day('video', TOMORROW)
        row = self.state(day=TOMORROW)
        self.assertEqual((row['used_seconds'], row['lives_remaining'], row['is_hard_locked']), (0, 3, 0))
        self.assertEqual(self.state()['lives_remaining'], 0)

    def test_no_inflated_reward_or_wrong_level(self):
        with self.assertRaises(sqlite3.IntegrityError):
            self.submit(*self.issue(), award=10)
        with self.assertRaises(sqlite3.IntegrityError):
            self.submit(*self.issue(level=2))
        self.assertEqual(self.state()['extensions_count'], 0)
        for n in range(1, 5):
            self.submit(*self.issue())
            self.assertEqual(self.state()['extensions_count'], n)
            self.sql("UPDATE daily_usage_logs SET used_seconds=used_seconds+300 WHERE package_name='video'")

    def test_invalid_days_and_settings(self):
        for invalid in ['2026-02-29', '2026-1-1', 'today']:
            with self.assertRaises(sqlite3.IntegrityError):
                self.day('video', invalid)
        for clause in ['extension_minutes=6', 'daily_limit_minutes=0', 'max_daily_lives=5',
                       'cooldown_seconds=0', "id='invalid'"]:
            with self.assertRaises(sqlite3.IntegrityError):
                self.sql('UPDATE app_limits SET ' + clause)

    def test_failed_transaction_has_no_effect(self):
        self.sql('BEGIN IMMEDIATE')
        self.submit(*self.issue())
        self.sql('ROLLBACK')
        self.assertEqual(self.sql('SELECT COUNT(*) FROM unlock_attempts').fetchone()[0], 0)
        self.assertEqual(self.state()['granted_extension_seconds'], 0)
        self.assertIsNone(self.state()['pending_attempt_id'])

    def test_offer_cannot_cross_day_or_package(self):
        self.day('video', TOMORROW, 60)
        offer, q = self.issue()
        with self.assertRaises(sqlite3.IntegrityError):
            self.submit(offer, q, day=TOMORROW)
        with self.assertRaises(sqlite3.IntegrityError):
            self.submit(offer, q, pkg='social')
        self.assertEqual(self.sql('PRAGMA integrity_check').fetchone()[0], 'ok')


if __name__ == '__main__':
    unittest.main()
