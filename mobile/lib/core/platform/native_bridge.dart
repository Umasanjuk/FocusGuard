import 'package:flutter/services.dart';
import '../../features/lock_engine/models.dart';

class NativeBridge {
  const NativeBridge();
  static const _channel = MethodChannel('com.focusguard.app/native.v1');

  Future<bool> celebrationClear() async =>
      await _channel.invokeMethod<bool>('celebrationClear') ?? false;
  Future<Map<String, dynamic>?> monitoringSummary() =>
      _channel.invokeMapMethod<String, dynamic>('monitoringSummary');
  Future<String?> parity() => _channel.invokeMethod<String>('wellbeingParity');
  Future<bool> refreshWellbeing() async =>
      await _channel.invokeMethod<bool>('refreshWellbeing') ?? false;
  Future<String?> health() => _channel.invokeMethod<String>('protectionHealth');
  Future<String> report(String pkg) async =>
      (await _channel.invokeMethod<String>('usageReport', pkg))!;
  Future<void> preference(String key, bool value) =>
      _channel.invokeMethod<void>(key, value);
  Future<Map<String, int>> studyClock(String? id) async =>
      (await _channel.invokeMapMethod<String, int>('studyClock', id))!;
  Future<void> rulesChanged() => _channel.invokeMethod<void>('rulesChanged');
  Future<String?> iconPath(String pkg) =>
      _channel.invokeMethod<String>('iconPath', pkg);
  Future<bool> appInfo(String pkg) async =>
      await _channel.invokeMethod<bool>('appInfo', pkg) ?? false;
  Future<Map<String, Object?>?> challenge(
    String pkg, {
    String? offer,
    int? slot,
  }) => _channel.invokeMapMethod<String, Object?>('challenge', {
    'package': pkg,
    'offer': offer,
    'slot': slot,
  });

  Future<String?> session() => _channel.invokeMethod<String>('session');
  Future<void> saveSession(String? value) =>
      _channel.invokeMethod<void>('saveSession', value);
  Future<String> zone() async =>
      (await _channel.invokeMethod<String>('zone')) ?? 'UTC';
  Future<Map<String, Object?>?> pickNote() =>
      _channel.invokeMapMethod<String, Object?>('pickNote');

  Future<Map<String, Object?>> refresh() async =>
      (await _channel.invokeMapMethod<String, Object?>('refresh'))!;

  Future<List<Choice>> apps() async {
    final rows = await _channel.invokeListMethod<Object?>('apps');
    return rows!.map((item) {
      final row = item as Map<Object?, Object?>;
      return Choice(
        packageId: row['package'] as String,
        label: row['label'] as String,
      );
    }).toList();
  }

  Future<void> checkTarget(String package) =>
      _channel.invokeMethod<void>('checkTarget', package);
  Future<void> openSetting(String step) =>
      _channel.invokeMethod<void>('openSetting', step);
  Future<void> resumeErasure() => _channel.invokeMethod<void>('resumeErasure');
  Future<void> erase() => _channel.invokeMethod<void>('erase');

  Future<List<String>> contacts(
    List<String> fields, {
    required bool encrypt,
  }) async => (await _channel.invokeListMethod<String>(
    encrypt ? 'seal' : 'reveal',
    fields,
  ))!;
}
