import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/main.dart';
import 'package:focusguard/shared/widgets/ui.dart';

class Fixture implements FocusApi {
  String? gate;
  bool empty = false;
  bool? immediate;
  Set<String>? removed;
  @override
  Future<void> removeRestrictions(
    Set<String> packages, {
    required bool now,
    String reason = 'Unspecified',
  }) async {
    removed = packages;
    immediate = now;
  }

  bool vivo = false;
  MonitorSnapshot monitor = const MonitorSnapshot();
  Person? user;
  int? savedMinutes, savedExtension;
  WindowRule? savedWindow;
  @override
  Future<List<Choice>> apps() async => [
    Choice(packageId: 'example.media', label: 'Media'),
    Choice(packageId: 'example.app', label: 'Reader'),
  ];
  @override
  Future<void> budget(
    Choice app,
    int minutes,
    bool enabled,
    int extension,
  ) async {
    savedMinutes = minutes;
    savedExtension = extension;
  }

  @override
  Future<void> saveWindow(WindowRule rule) async {
    savedWindow = rule;
  }

  @override
  Future<void> openSetting(String step) async {}
  @override
  Future<void> removeWindow(String id) async {
    savedWindow = null;
  }

  @override
  Future<void> setWellness(Wellness settings) async {}
  @override
  Future<void> erase() async {
    user = null;
  }

  Fixture({bool registered = false, int age = 29}) {
    if (registered) {
      user = Person(
        fullName: 'Sanju K',
        email: 'sanju@example.com',
        phone: '+919999999999',
        age: age,
      );
    }
  }
  @override
  Future<void> register(Person profile) async {
    user = profile;
  }

  @override
  Future<Overview> overview() async => Overview(
    profile: user,
    vivo: vivo,
    monitor: monitor,
    usage: true,
    access: true,
    overlay: true,
    notifications: false,
    battery: false,
    budgets: empty
        ? []
        : [
            Budget(
              app: Choice(packageId: 'example.app', label: 'Reader'),
              gate: gate,
              minutes: 30,
              enabled: true,
              secondsUsed: 600,
              extraSeconds: 0,
              lives: gate == 'EXHAUSTED' ? 0 : 3,
              scheduled: false,
              partial: false,
            ),
          ],
    windows: [],
    wellness: Wellness(remind: false),
    weekSeconds: [0, 0, 120, 240, 60, 0, 600],
    weekGrants: List.filled(7, 0),
    day: '2026-12-27',
  );
}

Future<void> load(WidgetTester tester, Fixture native) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [api.overrideWithValue(native)],
      child: const FocusGuard(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  Future<void> tap(WidgetTester t, String label) async {
    final f = find.text(label);
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  for (final dark in [true, false]) {
    testWidgets('360dp enlarged navigation and empty removal dark=$dark', (
      t,
    ) async {
      t.platformDispatcher.platformBrightnessTestValue = dark
          ? Brightness.dark
          : Brightness.light;
      t.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await load(t, Fixture(registered: true)..empty = true);
      t.view.physicalSize = const Size(360, 800);
      await t.pumpAndSettle();
      for (final label in ['Today', 'Focus', 'Limits', 'Insights', 'Profile']) {
        final text = t.widget<Text>(find.text(label));
        expect(text.maxLines, 1);
        expect(text.softWrap, false);
        expect(
          t
              .getSize(
                find
                    .ancestor(
                      of: find.text(label),
                      matching: find.byType(FittedBox),
                    )
                    .first,
              )
              .width,
          lessThanOrEqualTo(72),
        );
      }
      await tap(t, 'Focus');
      expect(find.text('Focus Mode'), findsOneWidget);
      await tap(t, 'Limits');
      await tap(t, 'Remove an app');
      expect(find.text('No app restrictions to remove.'), findsOneWidget);
    });
  }
  for (final entry in ['picker', 'edit', 'locked']) {
    testWidgets('zero lives removal via $entry', (t) async {
      final fake = Fixture(registered: true)..gate = 'EXHAUSTED';
      await load(t, fake);
      t.view.physicalSize = const Size(360, 800);
      await t.pumpAndSettle();
      await tap(t, 'Limits');
      if (entry == 'picker') {
        await tap(t, 'Remove an app');
        expect(find.textContaining('0 of 3 lives'), findsOneWidget);
        await tap(t, 'Reader');
        await tap(t, 'Review removal (1)');
        final hold = find.text('Remove now (urgent / needed)');
        final finger = await t.startGesture(t.getCenter(hold));
        await t.pump(const Duration(milliseconds: 2999));
        expect(fake.removed, isNull);
        await t.pump(const Duration(milliseconds: 1));
        await finger.up();
        await t.pumpAndSettle();
      } else {
        if (entry == 'edit') {
          await t.tap(find.byTooltip('Edit Reader'));
          await t.pumpAndSettle();
        } else {
          await tap(t, 'Locked · View options');
        }
        await tap(t, 'Remove restriction');
        if (entry == 'edit') {
          await tap(t, 'Remove tomorrow');
        } else {
          await tap(t, 'Confirm with taps instead');
          expect(fake.removed, isNull);
          await tap(t, 'Confirm now');
        }
      }
      expect(fake.immediate, entry != 'edit');
      expect(fake.removed, {'example.app'});
    });
  }
  testWidgets('locked row offers manual settings and the native quiz', (
    tester,
  ) async {
    final fake = Fixture(registered: true)..gate = 'CHALLENGE';
    const channel = MethodChannel('com.focusguard.app/native.v1');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'appInfo') return false;
      if (call.method == 'challenge') {
        if (call.arguments['slot'] == null) {
          return {
            'id': 'q',
            'prompt': 'Which number?',
            'options': ['One', 'Two', 'Three', 'Four'],
          };
        }
        fake.gate = 'OPEN';
        return {'minutes': 5};
      }
      return null;
    });
    await load(tester, fake);
    for (final label in ['Limits', 'Reader', 'Open App Info']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(calls.last.arguments, 'example.app');
    expect(find.text('App info is unavailable.'), findsOneWidget);
    for (final label in ['Request Extension', 'Two']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(calls.lastWhere((c) => c.method == 'challenge').arguments, {
      'package': 'example.app',
      'offer': 'q',
      'slot': 2,
    });
    expect(find.text('Added 5 minutes'), findsOneWidget);
  });

  testWidgets(
    'Protection Health shows alert denial, manual review and local report',
    (tester) async {
      const channel = MethodChannel('com.focusguard.app/native.v1');
      final calls = <MethodCall>[];
      final fake = Fixture(registered: true);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        calls.add(call);
        if (call.method == 'reviewed') {
          fake.monitor = const MonitorSnapshot(reviewed: true);
        }
        if (call.method == 'usageReport') return 'Credited · 190000 ms';
        return null;
      });
      await load(tester, fake);
      expect(
        find.textContaining('Protection alerts unavailable'),
        findsOneWidget,
      );
      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Protection Health'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('I reviewed these options'),
        220,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('I reviewed these options'));
      await tester.pumpAndSettle();
      expect(find.text('Reviewed by you'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Usage Diagnostics'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Usage Diagnostics'));
      await tester.pumpAndSettle();
      expect(find.textContaining('190000'), findsOneWidget);
      await tester.ensureVisible(find.text("Reconcile today's usage"));
      await tester.tap(find.text("Reconcile today's usage"));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'rulesChanged'), hasLength(1));
      expect(
        calls.lastWhere((c) => c.method == 'usageReport').arguments,
        'example.app',
      );
    },
  );

  testWidgets('Vivo guidance is manual and diagnostics show interruption', (
    tester,
  ) async {
    final fake = Fixture(registered: true)
      ..vivo = true
      ..monitor = const MonitorSnapshot(
        heartbeat: 12345,
        interrupted: true,
        lastError: 'heartbeat: SQLiteBusy',
      );
    await load(tester, fake);
    final status = find.text('Protection · Interrupted');
    await tester.ensureVisible(status);
    await tester.pumpAndSettle();
    await tester.tap(status);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Review Autostart'), 250);
    expect(find.textContaining('Manual review'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Monitoring · Interrupted'), 200);
    expect(find.textContaining('SQLiteBusy'), findsOneWidget);
  });
  test('protection requires a healthy monitor', () async {
    final fake = Fixture(registered: true);
    expect((await fake.overview()).health, 'Limited');
    fake.monitor = const MonitorSnapshot(heartbeat: 12345);
    expect((await fake.overview()).health, 'Active');
  });

  testWidgets('invalid form never commits an account', (tester) async {
    final fake = Fixture();
    await load(tester, fake);
    await tester.enterText(find.byType(TextFormField).at(1), 'invalid');
    await tester.enterText(find.byType(TextFormField).at(2), '12345');
    final review = find.text('Review profile');
    await tester.ensureVisible(review);
    await tester.pumpAndSettle();
    await tester.tap(review);
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid email'), findsOneWidget);
    expect(find.text('Enter your full name'), findsOneWidget);
    expect(find.textContaining('Include your country code'), findsOneWidget);
    expect(find.textContaining('outside the supported range'), findsOneWidget);
    expect(fake.user, isNull);
  });
  for (final pair in const [
    ('', ''),
    ('alex@example.org', ''),
    ('', '+91 99999 99999'),
  ]) {
    testWidgets('optional contacts $pair register after confirmation', (
      t,
    ) async {
      final fake = Fixture();
      await load(t, fake);
      final values = ['Alex', pair.$1, pair.$2, '30'];
      for (var i = 0; i < 4; i++) {
        await t.enterText(find.byType(TextFormField).at(i), values[i]);
      }
      final button = find.text('Review profile');
      await t.ensureVisible(button);
      await t.pumpAndSettle();
      await t.tap(button);
      await t.pumpAndSettle();
      expect(fake.user, isNull);
      await t.tap(find.text('Confirm and save'));
      await t.pumpAndSettle();
      expect(fake.user!.email, pair.$1);
      expect(fake.user!.phone, pair.$2.replaceAll(' ', ''));
      expect(fake.user!.mode, ProtectionMode.gentle);
    });
  }
  testWidgets('registration requires confirmation and opens setup', (
    tester,
  ) async {
    final fake = Fixture();
    await load(tester, fake);
    final values = ['Sanju K', 'sanju@example.com', '+91 99999 99999', '29'];
    for (int i = 0; i < 4; i++) {
      await tester.enterText(find.byType(TextFormField).at(i), values[i]);
    }
    final button = find.text('Review profile');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(fake.user, isNull);
    await tester.tap(find.text('Confirm and save'));
    await tester.pumpAndSettle();
    expect(fake.user?.phone, '+919999999999');
    expect(find.text('Protection setup'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Hello, Sanju.'), findsOneWidget);
  });
  testWidgets('overview, limits and weekly analytics render', (tester) async {
    await load(tester, Fixture(registered: true));
    expect(find.text('Reader'), findsOneWidget);
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    expect(find.text('Scheduled windows'), findsOneWidget);
    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('Your patterns'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('age 30 shows wellness preferences', (tester) async {
    final fake = Fixture(registered: true, age: 30);
    await load(tester, fake);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    expect(find.text('20-20-20 reminders'), findsOneWidget);
  });

  testWidgets('picker excludes existing apps and saves a new budget', (
    tester,
  ) async {
    final native = Fixture(registered: true);
    await load(tester, native);
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose an app'));
    await tester.pumpAndSettle();
    expect(find.text('Reader'), findsNothing);
    await tester.tap(find.text('Media'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15'));
    await tester.tap(find.text('+10 min'));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(native.savedMinutes, 15);
    expect(native.savedExtension, 10);
  });
  testWidgets('scheduled window requires a target and saves weekdays', (
    tester,
  ) async {
    final native = Fixture(registered: true);
    await load(tester, native);
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Add a scheduled window'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a scheduled window'));
    await tester.pumpAndSettle();
    final button = find.text('Save window');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(native.savedWindow, isNull);
    await tester.tap(find.text('Reader'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(native.savedWindow!.packages, ['example.app']);
    expect(native.savedWindow!.days, [1, 2, 3, 4, 5]);
  });

  testWidgets('compact dark screens support enlarged text across all tabs', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    tester.platformDispatcher.textScaleFactorTestValue = 1.7;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await load(tester, Fixture(registered: true, age: 30));
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    for (final tab in ['Focus', 'Limits', 'Insights', 'Profile', 'Today']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('gentle profile never offers the quiz time selector', (
    tester,
  ) async {
    await load(tester, Fixture(registered: true, age: 30));
    await tester.tap(find.text('Limits'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Edit Reader'));
    await tester.pumpAndSettle();
    expect(find.text('Daily minutes'), findsOneWidget);
    expect(find.text('+10 min'), findsNothing);
    expect(find.text('+5 min'), findsNothing);
  });
}
