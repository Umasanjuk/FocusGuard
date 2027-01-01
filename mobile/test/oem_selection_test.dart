import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focusguard/features/permissions/tutorials/oem_steps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.focusguard.app/native.v1');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'auto-selection only reads the MainActivity manufacturer channel',
    () async {
      for (final entry in const <String?, Oem>{
        '  ViVo ': Oem.vivo,
        'SAMSUNG': Oem.samsung,
        'Redmi': Oem.xiaomi,
        'OnePlus': Oem.onePlus,
        'realme': Oem.oppo,
        'Unknown brand': Oem.stock,
        '': Oem.stock,
        null: Oem.stock,
      }.entries) {
        final calls = <MethodCall>[];
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return entry.key;
        });
        expect(await Oem.device(), entry.value, reason: entry.key);
        expect(calls.single.method, 'manufacturer');
        expect(calls.single.arguments, isNull);
      }
    },
  );

  test(
    'a missing or unavailable manufacturer bridge defaults to stock',
    () async {
      expect(await Oem.device(), Oem.stock);
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'unavailable');
      });
      expect(await Oem.device(), Oem.stock);
    },
  );
}
