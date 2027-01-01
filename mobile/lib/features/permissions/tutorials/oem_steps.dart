import 'package:flutter/services.dart';
import 'tutorial_catalog.dart';

enum Oem {
  vivo(
    'Vivo',
    'Shortcuts & accessibility',
    'More settings',
    'Background power consumption management',
    'iManager → App manager → Autostart',
  ),
  samsung(
    'Samsung',
    'Accessibility',
    'Installed apps',
    'Battery → Unrestricted',
    'Battery → Background usage limits → Never auto sleeping apps',
  ),
  xiaomi(
    'Xiaomi / Redmi / POCO',
    'Additional settings → Accessibility',
    'Downloaded apps',
    'Battery saver → No restrictions',
    'Apps → Permissions → Background autostart',
  ),
  onePlus(
    'OnePlus',
    'Accessibility & convenience',
    'Downloaded apps',
    'Battery usage → Allow background activity',
    'Apps → Auto launch',
  ),
  oppo(
    'Oppo / Realme',
    'Additional settings → Accessibility',
    'Downloaded apps',
    'Battery usage → Allow background activity',
    'Apps → Auto launch',
  ),
  stock(
    'Stock Android',
    'Accessibility',
    'Downloaded apps',
    'App battery usage → Unrestricted',
    'App battery usage → Allow background usage',
  );

  const Oem(
    this.label,
    this.access,
    this.services,
    this.battery,
    this.background,
  );
  final String label, access, services, battery, background;
  static Oem identify(String value) => switch (value.trim().toLowerCase()) {
    'vivo' || 'iqoo' => vivo,
    'samsung' => samsung,
    'xiaomi' || 'redmi' || 'poco' => xiaomi,
    'oneplus' => onePlus,
    'oppo' || 'realme' => oppo,
    _ => stock,
  };
  static Future<Oem> device() async {
    try {
      return identify(
        await const MethodChannel(
              'com.focusguard.app/native.v1',
            ).invokeMethod<String>('manufacturer') ??
            '',
      );
    } on Exception {
      return stock;
    }
  }

  List<String> steps(Guide guide) {
    final special = this == samsung
        ? 'Apps → Special access'
        : 'Apps → Special app access';
    return switch (guide) {
      Guide.usage => [
        special,
        'Usage access',
        'FocusGuard',
        'Permit usage access',
      ],
      Guide.access => [
        access,
        services,
        'FocusGuard',
        'Review the system prompt and enable the service',
      ],
      Guide.overlay => [
        special,
        this == samsung ? 'Appear on top' : 'Display over other apps',
        'FocusGuard',
        'Allow display over other apps',
      ],
      Guide.notifications => [
        'FocusGuard app info',
        'Notifications',
        'Allow notifications',
        'Check the protection channel',
      ],
      Guide.battery => [
        'FocusGuard app info',
        battery,
        this == vivo
            ? 'Don’t restrict background power usage'
            : 'Review power use before allowing it',
        'Return to Protection setup',
      ],
      Guide.autostart => [
        background,
        this == stock
            ? 'No separate autostart switch on most devices'
            : 'Choose FocusGuard',
        'Review background access if available',
        'Return and review Recent Apps',
      ],
      Guide.blocking => [
        'Limits → Choose an app',
        'Select a distracting app',
        'Set daily minutes and save',
        'Review Protection Health',
      ],
      Guide.study => [
        'Focus → Choose scene',
        'Choose minutes and subject',
        'Select up to five Study Apps',
        'Begin focus and review blocking',
      ],
      Guide.daily => [
        'Today → Daily goal ring',
        'Enter your target in minutes',
        'Review excluded apps',
        'Save and check when it applies',
      ],
    };
  }
}
