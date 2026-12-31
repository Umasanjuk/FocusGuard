import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import '../../shared/widgets/ui.dart';

/// Swift transports FamilyActivitySelection tokens as opaque Data. Never resolve
/// these into package names or include them in the cloud sync payload.
final class IOSAppToken {
  IOSAppToken(Uint8List bytes)
    : data = Uint8List.fromList(bytes).asUnmodifiableView() {
    if (data.isEmpty) throw ArgumentError('Missing app token');
  }
  final Uint8List data;
}

class InterruptionStatus {
  const InterruptionStatus([this.fields = const {}]);
  final Map<String, Object?> fields;
  String get blocking => fields['blocking'] as String? ?? 'Unavailable';
  String get dnd => fields['dnd'] as String? ?? 'Unavailable';
  String get notifications =>
      fields['notifications'] as String? ?? 'Unavailable';
  int get sdk => fields['api'] as int? ?? 0;
  bool get contact => fields['contact'] == true;
  bool get enabled => fields['enabled'] == true;
  bool get needsReview =>
      enabled && !const {'Ready', 'Active', 'Off'}.contains(dnd);
  bool get repeat => fields['repeat'] != false;
}

abstract interface class FocusInterruptionController {
  Future<InterruptionStatus> reconcile({
    bool invalidate = false,
    bool? enabled,
    bool? repeat,
    bool clear = false,
  });
  Future<bool> pick({required bool consent});
  Future<void> dial();
}

class AndroidFocusInterruptionController
    implements FocusInterruptionController {
  static const channel = MethodChannel('com.focusguard.app/native.v1');
  @override
  Future<InterruptionStatus> reconcile({
    bool invalidate = false,
    bool? enabled,
    bool? repeat,
    bool clear = false,
  }) async {
    final raw = await channel.invokeMapMethod<String, Object?>('studyEffects', {
      'invalidate': invalidate,
      'clear': clear,
      'enabled': ?enabled,
      'repeat': ?repeat,
    });
    return InterruptionStatus(raw ?? {});
  }

  @override
  Future<bool> pick({required bool consent}) async =>
      consent && await channel.invokeMethod<bool>('chooseParent', true) == true;
  @override
  Future<void> dial() => channel.invokeMethod<void>('dialParent');
}

/// Step 3.4 Swift contract. FamilyControls authorization and picker stay in
/// Swift. ManagedSettings shields follow DeviceActivity intervals. A
/// SetFocusFilterIntent can pass app preferences in, never toggle system Focus.
class IOSFocusInterruptionController implements FocusInterruptionController {
  static const channel = MethodChannel('com.focusguard.app/study.ios.v1');
  Future<List<IOSAppToken>> pickStudyApps() async {
    final data =
        await channel.invokeListMethod<Uint8List>(
          'familyActivitySelection',
          5,
        ) ??
        [];
    if (data.length > 5) throw StateError('Select at most five applications');
    return data.map(IOSAppToken.new).toList(growable: false);
  }

  Future<void> schedule(
    String sessionId,
    List<IOSAppToken> tokens,
    int endUtcMs,
  ) {
    if (tokens.length > 5) {
      throw ArgumentError('Select at most five applications');
    }
    return channel.invokeMethod<void>('scheduleShields', {
      'sessionId': sessionId,
      'allow': tokens.map((t) => t.data).toList(),
      'endUtcMs': endUtcMs,
    });
  }

  Future<void> release(String sessionId) =>
      channel.invokeMethod<void>('clearShields', sessionId);
  @override
  Future<InterruptionStatus> reconcile({
    bool invalidate = false,
    bool? enabled,
    bool? repeat,
    bool clear = false,
  }) async => const InterruptionStatus({
    'blocking': 'Planned for 3.4',
    'dnd': 'Manual iOS Study Focus',
  });
  @override
  Future<bool> pick({required bool consent}) async => false;
  @override
  Future<void> dial() async =>
      throw UnsupportedError('iOS emergency shortcut unavailable');
}

final interruptions = Provider<FocusInterruptionController>(
  (ref) => defaultTargetPlatform == TargetPlatform.iOS
      ? IOSFocusInterruptionController()
      : AndroidFocusInterruptionController(),
);
