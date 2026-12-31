import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/lock_engine/models.dart';
import 'package:focusguard/features/profile/personal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const account = Person(
    fullName: 'Account Name',
    email: 'account@example.com',
    phone: '5550100',
    age: 30,
  );

  test(
    'display name trims and falls back through preferred and full names',
    () {
      final preferred = Personal(
        'id',
        {'Preferred Name': '  Alex  ', 'Full Name': 'Local Name'},
        false,
        DateTime(2026),
        null,
      );
      final fullName = Personal(
        'id',
        {'Preferred Name': '  ', 'Full Name': '  Local Name  '},
        false,
        DateTime(2026),
        null,
      );
      final accountName = Personal(
        'id',
        {'Preferred Name': ' ', 'Full Name': ' '},
        false,
        DateTime(2026),
        null,
      );

      expect(preferred.name(account), 'Alex');
      expect(fullName.name(account), 'Local Name');
      expect(accountName.name(account), 'Account Name');
    },
  );

  test(
    'save sends trimmed local fields and portrait to the native vault',
    () async {
      MethodCall? captured;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(profileChannel, (call) async {
        captured = call;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(profileChannel, null),
      );

      await Personal('id', {}, false, DateTime(2026), null).save({
        'Full Name': ' Alex Smith ',
        'Preferred Name': ' Alex ',
        'Bio': ' ',
      }, Uint8List.fromList([1, 2, 3]));

      expect(captured?.method, 'displayProfile');
      final arguments = captured!.arguments as Map<Object?, Object?>;
      final data =
          jsonDecode(arguments['data']! as String) as Map<String, dynamic>;
      expect(data['Full Name'], 'Alex Smith');
      expect(data['Preferred Name'], 'Alex');
      expect(data['Bio'], isNull);
      expect(data['portrait'], base64Encode([1, 2, 3]));
    },
  );

  test('linked account email is not copied into local profile data', () async {
    MethodCall? captured;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(profileChannel, (call) async {
      captured = call;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(profileChannel, null));

    await Personal('id', {}, true, DateTime(2026), null).save({
      'Full Name': 'Alex Smith',
      'Email Address': 'account@example.com',
    }, null);

    final arguments = captured!.arguments as Map<Object?, Object?>;
    final data =
        jsonDecode(arguments['data']! as String) as Map<String, dynamic>;
    expect(data['Full Name'], 'Alex Smith');
    expect(data.containsKey('Email Address'), isFalse);
  });
}
