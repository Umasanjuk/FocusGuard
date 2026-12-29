enum ProtectionMode {
  cognitive('COGNITIVE_FRICTION'),
  gentle('GENTLE_WELLNESS');

  const ProtectionMode(this.code);
  final String code;
  static ProtectionMode forAge(int age) {
    RangeError.checkValueInInterval(age, 5, 120);
    return age < 30 ? cognitive : gentle;
  }
}

class Person {
  const Person({
    required this.fullName,
    required this.email,
    required this.phone,
    required this.age,
  });
  final String fullName, email, phone;
  final int age;
  ProtectionMode get mode => ProtectionMode.forAge(age);
}

class Choice {
  const Choice({required this.packageId, required this.label});
  final String packageId, label;
}

class Budget {
  final String? gate;
  final int waitMs;
  const Budget({
    this.gate,
    this.waitMs = 0,
    required this.app,
    required this.minutes,
    required this.enabled,
    required this.secondsUsed,
    required this.extraSeconds,
    required this.lives,
    required this.scheduled,
    required this.partial,
    this.extension = 5,
    this.nextMinutes,
    this.nextEnabled,
    this.nextExtension,
    this.overrunSeconds = 0,
    this.removing = false,
  });
  final Choice app;
  final int minutes,
      secondsUsed,
      extraSeconds,
      lives,
      extension,
      overrunSeconds;
  final bool enabled, scheduled, partial, removing;
  final int? nextMinutes, nextExtension;
  final bool? nextEnabled;
  int get allowance => minutes * 60 + extraSeconds + overrunSeconds;
}

class WindowRule {
  const WindowRule({
    required this.id,
    required this.title,
    required this.startMinute,
    required this.endMinute,
    required this.days,
    required this.packages,
    required this.enabled,
  });
  final String id, title;
  final int startMinute, endMinute;
  final List<int> days;
  final List<String> packages;
  final bool enabled;
}

class Wellness {
  const Wellness({required this.remind, this.startMinute, this.endMinute});
  final bool remind;
  final int? startMinute, endMinute;
}

class MonitorSnapshot {
  const MonitorSnapshot({
    this.activePackage = '',
    this.heartbeat = 0,
    this.reconciled = 0,
    this.lastError = '',
    this.errorTime = 0,
    this.interrupted = false,
    this.reviewed = false,
    this.ongoing = false,
  });
  final String activePackage, lastError;
  final int heartbeat, reconciled, errorTime;
  final bool interrupted, reviewed, ongoing;

  factory MonitorSnapshot.decode(Object? value) {
    final m = value as Map<Object?, Object?>? ?? {};
    return MonitorSnapshot(
      activePackage: m['activePackage'] as String? ?? '',
      lastError: m['lastError'] as String? ?? '',
      heartbeat: m['heartbeat'] as int? ?? 0,
      reconciled: m['reconciled'] as int? ?? 0,
      errorTime: m['errorTime'] as int? ?? 0,
      interrupted: m['interrupted'] == true,
      reviewed: m['reviewed'] == true,
      ongoing: m['ongoing'] == true,
    );
  }
}

class Overview {
  const Overview({
    this.vivo = false,
    this.monitor = const MonitorSnapshot(),
    required this.profile,
    required this.usage,
    required this.access,
    required this.overlay,
    required this.notifications,
    required this.battery,
    required this.budgets,
    required this.windows,
    required this.wellness,
    required this.weekSeconds,
    required this.weekGrants,
    required this.day,
  });
  final bool vivo;
  final MonitorSnapshot monitor;
  String get health {
    if (monitor.interrupted || (!access && monitor.heartbeat > 0)) {
      return 'Interrupted';
    }
    if (!access || !usage || !overlay || monitor.heartbeat == 0) {
      return 'Limited';
    }
    return 'Active';
  }

  final Person? profile;
  final bool usage, access, overlay, notifications, battery;
  final List<Budget> budgets;
  final List<WindowRule> windows;
  final Wellness wellness;
  final List<int> weekSeconds, weekGrants;
  final String day;
  bool get quizMode => profile?.mode == ProtectionMode.cognitive;
}

abstract interface class FocusApi {
  Future<Overview> overview();
  Future<void> register(Person profile);
  Future<void> openSetting(String step);
  Future<List<Choice>> apps();
  Future<void> budget(Choice app, int minutes, bool enabled, int extension);
  Future<void> saveWindow(WindowRule rule);
  Future<void> removeRestrictions(
    Set<String> packages, {
    required bool now,
    String reason = 'Unspecified',
  });
  Future<void> removeWindow(String id);
  Future<void> setWellness(Wellness settings);
  Future<void> erase();
}
