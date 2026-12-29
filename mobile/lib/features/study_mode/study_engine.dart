enum StudyStatus { idle, running, warning, completed, abandoned }

class StudyClock {
  final int utc, elapsed, boot;
  const StudyClock(this.utc, this.elapsed, this.boot);
}

class StudyPlan {
  final String subject, preset, scene;
  final int minutes, cycles, breakMinutes, recall, seed;
  final List<String> apps;
  StudyPlan({
    required this.subject,
    required this.preset,
    required this.scene,
    required this.minutes,
    required this.seed,
    this.cycles = 1,
    this.breakMinutes = 0,
    this.recall = 0,
    List<String> apps = const [],
  }) : apps = List.unmodifiable(apps) {
    if (subject.trim().isEmpty ||
        subject.runes.length > 64 ||
        minutes < 5 ||
        minutes > 180 ||
        cycles < 1 ||
        cycles > 8 ||
        breakMinutes < 0 ||
        breakMinutes > 60 ||
        recall < 0 ||
        recall > 3 ||
        apps.length > 5 ||
        apps.toSet().length != apps.length ||
        apps.any((a) => a.trim().isEmpty)) {
      throw ArgumentError('Invalid study plan');
    }
  }
  int get focus => minutes * 60000;
  int get period => focus + breakMinutes * 60000;
  int get total => cycles * focus;
  int get duration => (cycles - 1) * period + focus;
}

class StudySession {
  final String id;
  final StudyPlan plan;
  final StudyStatus status;
  final StudyClock last;
  final int elapsed, revision, strikes;
  final int? warningUntil;
  final bool verified;
  const StudySession(
    this.id,
    this.plan,
    this.last, {
    this.elapsed = 0,
    this.status = StudyStatus.running,
    this.revision = 0,
    this.strikes = 0,
    this.warningUntil,
    this.verified = true,
  });
  bool get active =>
      status == StudyStatus.running || status == StudyStatus.warning;
  int get cycle => (elapsed ~/ plan.period + 1).clamp(1, plan.cycles);
  int get inCycle => elapsed - (cycle - 1) * plan.period;
  bool get resting => inCycle >= plan.focus && cycle < plan.cycles;
  int get committed => (cycle - 1) * plan.focus + inCycle.clamp(0, plan.focus);
  int get remaining => (resting ? plan.period : plan.focus) - inCycle;
  int get phaseEndUtc => last.utc + (active ? remaining : 0);
  double get progress => committed / plan.total;

  StudySession advance(
    StudyClock now, {
    bool abandon = false,
    bool warn = false,
  }) {
    if (!active) return this;
    final step = now.elapsed - last.elapsed;
    final valid =
        verified &&
        last.boot >= 0 &&
        now.boot == last.boot &&
        step >= 0 &&
        (now.utc - last.utc - step).abs() <= 5000;
    final measured = valid ? (elapsed + step).clamp(0, plan.duration) : elapsed;
    final until = warn ? now.utc + 3000 : warningUntil;
    final next = !valid
        ? StudyStatus.abandoned
        : measured == plan.duration
        ? StudyStatus.completed
        : abandon
        ? StudyStatus.abandoned
        : until != null && until > now.utc
        ? StudyStatus.warning
        : StudyStatus.running;
    // A late resume records the actual final boundary, even hours later.
    final overshoot = next == StudyStatus.completed
        ? elapsed + step - plan.duration
        : 0;
    return StudySession(
      id,
      plan,
      overshoot == 0
          ? now
          : StudyClock(now.utc - overshoot, now.elapsed - overshoot, now.boot),
      elapsed: measured,
      status: next,
      revision: revision + 1,
      warningUntil: next == StudyStatus.warning ? until : null,
      strikes: strikes + (warn ? 1 : 0),
      verified: valid,
    );
  }
}

class AmbientAudioController {
  bool get muted => true;
  bool get available => false;
}
