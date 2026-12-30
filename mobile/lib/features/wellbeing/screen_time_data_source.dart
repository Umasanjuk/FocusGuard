import 'package:flutter/foundation.dart';
import '../../core/database/app_database.dart';

abstract interface class ScreenTimeDataSource {
  bool get localReports;
  Future<bool> refresh();
}

class AndroidScreenTimeDataSource implements ScreenTimeDataSource {
  const AndroidScreenTimeDataSource(this.app);
  final AppDatabase app;
  @override
  bool get localReports => true;
  @override
  Future<bool> refresh() => app.bridge.refreshWellbeing();
}

/// Step 3.4 will render DeviceActivityReport in its native sandbox.
class IOSScreenTimeDataSource implements ScreenTimeDataSource {
  @override
  bool get localReports => false;
  @override
  Future<bool> refresh() async => false;
}

ScreenTimeDataSource sourceFor(AppDatabase app) =>
    defaultTargetPlatform == TargetPlatform.iOS
    ? IOSScreenTimeDataSource()
    : AndroidScreenTimeDataSource(app);
