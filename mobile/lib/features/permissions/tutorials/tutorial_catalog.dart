enum Guide {
  usage(
    'Usage access',
    'Measure app time and recover missed sessions.',
    'FocusGuard reads activity times across apps for all-app screen time, opens and session recovery. Wellbeing history and diagnostics stay on this device. Linked builds can optionally sync selected app usage. Declining leaves reports incomplete and disables usage recovery.',
  ),
  access(
    'Accessibility service',
    'Detect app changes for live blocking.',
    'FocusGuard uses app identifiers and window changes across apps for local screen-time history, diagnostics, app limits and Study Mode blocking. It never reads screen text or passwords or performs gestures. Optional cloud sync in linked builds shares selected usage and rules, not detailed wellbeing history or diagnostics. Decline to leave live blocking off.',
  ),
  overlay('Display over other apps', 'Show a pause when a limit is reached.'),
  notifications('Protection alerts', 'Get notified when protection stops.'),
  battery('Battery settings', 'Review background power use if checks stop.'),
  autostart(
    'Background activity',
    'Review whether Android can restart FocusGuard.',
  ),
  blocking('App blocking', 'Choose which apps to limit.'),
  study('Study Mode', 'Plan a focus period and select Study Apps.'),
  daily('Daily screen time limits', 'Set a daily goal and choose exclusions.');

  const Guide(this.title, this.purpose, [this.disclosure]);
  final String title, purpose;
  final String? disclosure;
  bool get system => index <= autostart.index;
}
