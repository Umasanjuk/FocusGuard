import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/core/cloud/auth_client.dart';
import 'package:focusguard/features/cloud/cloud_page.dart';
import 'package:focusguard/features/profile/portrait.dart';
import 'package:focusguard/features/study_mode/focus_interruption_controller.dart';
import 'package:focusguard/features/wellbeing/progress.dart';
import 'package:focusguard/shared/widgets/ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show sqfliteFfiInit;
import 'app_test.dart' show Fixture, load;
import 'wellbeing_repository_test.dart' show fixture;

class RecordingSettings extends Fixture {
  RecordingSettings() : super(registered: true);
  final opened = <String>[];
  @override
  Future<void> openSetting(String step) async {
    opened.add(step);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test('HTTPS origin only', () {
    for (final v in [
      '',
      'https://',
      'http://bad',
      'https://foo:0',
      'https://foo:99999',
      'https://[',
      'https://u@host',
      'https://host/path',
      'https://host?q',
      'https://host#key',
      'https://a b',
    ]) {
      expect(cloudOrigin(v), isNull, reason: v);
    }
    expect(cloudOrigin('https://api.example.org:8443/')?.port, 8443);
  });
  test('denials distinguish ownership, quota, age, and identity', () {
    expect(
      cloudMessage(const CloudError(403, Denial.eligibility)),
      contains('eligible'),
    );
    expect(
      cloudMessage(const CloudError(403, Denial.ownership)),
      contains('ownership'),
    );
    expect(
      cloudMessage(const CloudError(403, Denial.identity)),
      contains('match'),
    );
    expect(cloudMessage(const CloudError(429)), contains('limit'));
    expect(cloudMessage(const CloudError(403)), isNot(contains('match')));
  });
  testWidgets('offline direct route cannot restore or register', (t) async {
    await t.pumpWidget(
      const ProviderScope(child: MaterialApp(home: CloudPage())),
    );
    expect(find.text('Offline edition'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  }, skip: cloudEnabled);
  testWidgets('unsupported age cannot save or restore offline', (t) async {
    final app = Fixture();
    await load(t, app);
    expect(find.text('Restore a cloud account'), findsNothing);
    final values = ['Test User', 'test@example.org', '+919999999999', '12'];
    for (int i = 0; i < 4; i++) {
      await t.enterText(find.byType(TextFormField).at(i), values[i]);
    }
    final review = find.text('Review profile');
    await t.ensureVisible(review);
    await t.pumpAndSettle();
    await t.tap(review);
    await t.pumpAndSettle();
    expect(find.textContaining('outside the supported range'), findsOneWidget);
    expect(app.user, isNull);
  }, skip: cloudEnabled);
  testWidgets('even manage requires distinct accessibility consent', (t) async {
    final app = RecordingSettings();
    await load(t, app);
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.text('Profile'));
    expect(find.text('Account & cloud sync'), findsNothing);
    await tap(find.text('Protection Health'));
    await tap(find.text('Enabled · Manage').at(1));
    expect(find.textContaining('passwords'), findsNWidgets(2));
    expect(app.opened, isEmpty);
    await tap(find.text('Cancel'));
    expect(app.opened, isEmpty);
    await tap(find.text('Enabled · Manage').first);
    await tap(find.text('Agree and open settings'));
    expect(app.opened, ['usage']);
  }, skip: cloudEnabled);
  test('no goal has no exclusions', () async {
    final db = await fixture();
    final id = (await db.query('user_profile')).single['id'];
    final result = await db.transaction(
      (t) => evaluate(t, id, DateTime(2026, 12, 31)),
    );
    expect(result.exclusions, isEmpty);
  });
  test('inactive or unverified DND surfaces review', () {
    for (final state in [
      'Inactive in Android',
      'Disabled in Android',
      'Requested · check Android',
      'Active',
    ]) {
      expect(
        InterruptionStatus({'enabled': true, 'dnd': state}).needsReview,
        state != 'Active',
      );
    }
  });
  testWidgets('corrupt portrait has a retake path', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: CropPortrait({
          'width': 20,
          'height': 20,
          'bytes': Uint8List.fromList([1, 2, 3]),
        }),
      ),
    );
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await t.pumpAndSettle();
    expect(find.textContaining('Cannot decode photo'), findsOneWidget);
    expect(
      t
          .widget<AppButton>(find.widgetWithText(AppButton, 'Use photo'))
          .onPressed,
      isNull,
    );
  });
}
