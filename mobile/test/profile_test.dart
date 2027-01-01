import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:focusguard/features/wellbeing/overview.dart';
import 'package:focusguard/features/wellbeing/wellbeing_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:focusguard/features/profile/personal.dart';
import 'package:focusguard/features/profile/profile_view.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:focusguard/shared/widgets/ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Display fields round-trip across provider restarts without changing identity',
    () async {
      sqfliteFfiInit();
      final app = AppDatabase(
        factory: databaseFactoryFfi,
        location: inMemoryDatabasePath,
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      String? sealedPayload;
      messenger.setMockMethodCallHandler(profileChannel, (call) async {
        if (call.method == 'zone') return 'UTC';
        if (call.method == 'session') return null;
        expect(call.method, 'displayProfile');
        final args = call.arguments as Map;
        if (args.containsKey('data')) {
          sealedPayload = args['data'] as String;
          return null;
        }
        return sealedPayload;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(profileChannel, null),
      );
      final db = await app.database;
      addTearDown(db.close);
      await db.insert('user_profile', {
        'id': 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
        'age': 16,
        'protection_mode': 'COGNITIVE_FRICTION',
        'is_onboarding_complete': 1,
        'full_name': 'sealed',
        'email': 'sealed',
        'phone_number': 'sealed',
        'created_at': '2026-01-01 00:00:00',
      });
      final before = await db.query('user_profile');
      Future<Personal> reload() async {
        final scope = ProviderContainer(
          overrides: [api.overrideWithValue(app)],
        );
        try {
          final result = await scope.read(personal.future);
          return result!;
        } finally {
          scope.dispose();
        }
      }

      const fields = {
        'Full Name': 'Local Name',
        'Preferred Name': 'Alex',
        'Age': '25',
        'Email Address': 'display@example.org',
        'Gender': 'Prefer not to say',
        'Occupation': 'Student',
        'Bio': 'Learning',
        'Personal Goal': 'Improve focus',
      };
      final photo = Uint8List.fromList([1, 2, 3]);
      await (await reload()).save(fields, photo);
      final saved = await reload();
      expect(saved.fields, fields);
      expect(saved.photo, photo);
      expect(saved.since.toUtc(), DateTime.utc(2026));
      expect(await db.query('user_profile'), before);
      await saved.save({...fields, 'Email Address': '', 'Phone': ''}, null);
      final cleared = await reload();
      expect(cleared.fields['Email Address'], '');
      expect(cleared.fields['Phone'], '');
      expect(await db.query('user_profile'), before);
      await saved.save(fields, null);
      expect((await reload()).photo, isNull);
      await db.update('user_profile', {
        'sync_status': 'SYNCED',
        'created_at': '2026-01-01T00:00:00Z',
      });
      final linked = await reload();
      expect(linked.linked, isTrue);
      expect(linked.fields.containsKey('Email Address'), isFalse);
      expect(linked.since, saved.since);
    },
  );
  testWidgets(
    'cleared offline contacts display as Not provided and persist empty overrides',
    (t) async {
      const p = Person(
        fullName: 'Alex',
        email: 'original@example.org',
        phone: '+919999999999',
        age: 26,
      );
      final local = Personal(
        'id',
        {'Email Address': '', 'Phone': ''},
        false,
        DateTime(2026),
        null,
      );
      final messenger = t.binding.defaultBinaryMessenger;
      String? stored;
      messenger.setMockMethodCallHandler(profileChannel, (call) async {
        if (call.method == 'displayProfile') {
          stored = call.arguments['data'] as String;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(profileChannel, null),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [reports.overrideWith((ref, period) async => null)],
          child: MaterialApp(
            home: Scaffold(body: Body([ProfileDetails(p, local)])),
          ),
        ),
      );
      Future<void> tap(String text) async {
        FocusManager.instance.primaryFocus?.unfocus();
        await t.pumpAndSettle();
        await t.ensureVisible(find.text(text));
        await t.pumpAndSettle();
        await t.tap(find.text(text));
        await t.pumpAndSettle();
      }

      await tap('Personal details');
      expect(find.text('Not provided'), findsNWidgets(2));
      await tap('Edit Profile');
      final inputs = find.byType(TextFormField);
      await t.enterText(inputs.at(3), 'new@example.org');
      await t.enterText(inputs.at(4), '+919999999999');
      await t.enterText(inputs.at(3), '');
      await t.enterText(inputs.at(4), '');
      await tap('Save Changes');
      expect(stored, contains('"Email Address":""'));
      expect(stored, contains('"Phone":""'));
    },
  );
  for (final mode in Brightness.values) {
    testWidgets('Profile statistics and edit at 360 dp enlarged $mode', (
      t,
    ) async {
      t.view.physicalSize = const Size(360, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      const report = Report(
        apps: [],
        hours: [],
        trend: [],
        partial: true,
        progress: Progress(
          visits: Streak(3, 8, null, 11),
          goals: Streak(1, 4),
          days: {
            'day': {'coverage': 'PARTIAL', 'discipline_result': null},
          },
          awards: [Award('id', 'CONSISTENCY', 3, 10, 'date', false)],
        ),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [reports.overrideWith((ref, period) async => report)],
          child: MaterialApp(
            theme: theme(mode),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.5)),
              child: child!,
            ),
            home: Scaffold(
              body: Body([
                ProfileDetails(
                  const Person(
                    fullName: 'Example Name',
                    email: 'a@example.org',
                    phone: '123',
                    age: 16,
                  ),
                  Personal(
                    'id',
                    {'Preferred Name': 'Alex'},
                    false,
                    DateTime(2026),
                    null,
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      for (final label in [
        '3 days',
        '8 days',
        '1 day',
        '4 days',
        'Total Time Saved · Building baseline',
        'Badges Earned · 1 / 14',
        'Goals Achieved · 0',
        'Active Days · 11',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      await t.ensureVisible(find.text('Edit Profile'));
      await t.pumpAndSettle();
      await t.tap(find.text('Edit Profile'));
      await t.pumpAndSettle();
      expect(find.byType(EditProfile), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  test('Only verified consecutive comparable days contribute reductions', () {
    RecordMap day(int n, int ms) => {
      'coverage': 'COMPLETE',
      'timezone': 'Asia/Kolkata',
      'gap_flags': 0,
      'covered_ms': 100,
      'day_start_ms': 100 * n,
      'day_end_ms': 100 * n + 100,
      'total_ms': ms,
    };
    final history = {'1': day(1, 75), '2': day(2, 45), '3': day(3, 60)};
    final p = Progress(days: history);
    expect(savedTime(p, 299), isNull);
    expect(savedTime(p, 400), 30);
    for (final field in [
      {'coverage': 'PARTIAL'},
      {'gap_flags': 1},
      {'timezone': 'UTC'},
      {'covered_ms': 90},
    ]) {
      history['2'] = {...day(2, 45), ...field};
      expect(savedTime(p, 400), isNull);
    }
    history.remove('2');
    expect(savedTime(p, 400), isNull);
  });
  test(
    'Initials preserve graphemes',
    () => expect(initials('  🧑🏽‍🎓   sam '), '🧑🏽‍🎓S'),
  );
  for (final mode in Brightness.values) {
    testWidgets('Profile validates, cancels and saves at 320 dp $mode', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 680);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final writes = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        profileChannel,
        (call) async {
          writes.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          profileChannel,
          null,
        ),
      );
      const p = Person(
        fullName: 'Test Name',
        email: 'a@example.org',
        phone: '+919999999999',
        age: 16,
      );
      final data = Personal('id', {}, true, DateTime(2026), null);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme(mode),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => EditProfile(p, data)),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(String title) async {
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final f = find.text(title);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap('Open');
      final inputs = find.byType(TextFormField);
      expect(
        tester.widget<TextField>(find.byType(TextField).at(3)).readOnly,
        isTrue,
      );
      await tester.enterText(inputs.at(4), '12345');
      await tester.pump();
      expect(find.textContaining('Include your country code'), findsOneWidget);
      await tester.enterText(inputs.at(2), '200');
      await tester.pump();
      expect(find.text('Enter an age from 5 to 120'), findsOneWidget);
      await tap('Cancel');
      expect(writes, isEmpty);
      await tap('Open');
      await tester.enterText(inputs.at(2), '22');
      await tester.enterText(inputs.at(1), 'Lex');
      await tap('Save Changes');
      expect(writes.single.method, 'displayProfile');
      expect(writes.single.arguments['data'], contains('Lex'));
      expect(p.age, 16);
      expect(tester.takeException(), isNull);
    });
  }
}
