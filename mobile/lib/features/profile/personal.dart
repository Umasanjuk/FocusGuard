import 'dart:convert';
import 'package:flutter/services.dart';
import '../../shared/widgets/ui.dart';
import '../wellbeing/progress.dart';

const profileChannel = MethodChannel('com.focusguard.app/native.v1');

final personal = FutureProvider.autoDispose<Personal?>((ref) async {
  final app = ref.watch(api);
  if (app is! AppDatabase) return null;
  final row = (await (await app.database).query(
    'user_profile',
    columns: ['id', 'created_at', 'sync_status'],
  )).single;
  final id = row['id'] as String;
  final raw = await profileChannel.invokeMethod<String>('displayProfile', {
    'id': id,
  });
  final fields = raw == null
      ? <String, String>{}
      : Map<String, String>.from(jsonDecode(raw) as Map);
  final photo = fields.remove('portrait');
  final linked =
      row['sync_status'] == 'SYNCED' || await app.bridge.session() != null;
  if (linked) fields.remove('Email Address');
  return Personal(
    id,
    fields,
    linked,
    _memberSince(row['created_at'] as String),
    photo == null ? null : base64Decode(photo),
  );
});

// SQLite datetime('now') is UTC without an offset. Imported timestamps
// may already specify their offset.
DateTime _memberSince(String raw) {
  final date = DateTime.parse(raw);
  return (date.isUtc ? date : DateTime.parse('${raw}Z')).toLocal();
}

class Personal {
  final String id;
  final Map<String, String> fields;
  final bool linked;
  final DateTime since;
  final Uint8List? photo;
  const Personal(this.id, this.fields, this.linked, this.since, this.photo);
  String name(Person p) {
    for (final value in [
      fields['Preferred Name'],
      fields['Full Name'],
      p.fullName,
    ]) {
      final candidate = value?.trim() ?? '';
      if (candidate.isNotEmpty) return candidate;
    }
    return '';
  }

  Future<void> save(Map<String, String> draft, Uint8List? image) async {
    if (draft.values.any((v) => v.trim() == ProfileContacts.reserved)) {
      throw const FormatException('Reserved value');
    }
    final data = <String, String>{
      for (final e in draft.entries)
        // An explicit empty override clears the display value. An absent key
        // still inherits the original signup contact on older profiles.
        if ((e.value.trim().isNotEmpty ||
                e.key == 'Email Address' ||
                e.key == 'Phone') &&
            !(linked && e.key == 'Email Address'))
          e.key: e.value.trim(),
      if (image != null) 'portrait': base64Encode(image),
    };
    await profileChannel.invokeMethod<void>('displayProfile', {
      'id': id,
      'data': jsonEncode(data),
    });
  }
}

String initials(String name) => name
    .trim()
    .split(RegExp(r'\s+'))
    .where((s) => s.isNotEmpty)
    .take(2)
    .map((s) => s.characters.first)
    .join()
    .toUpperCase();

int? savedTime(Progress progress, int now) {
  int? saved;
  final days =
      progress.days.values
          .where((d) => validDay(d) && (d['day_end_ms'] as int) <= now)
          .toList()
        ..sort(
          (a, b) =>
              (a['day_start_ms'] as int).compareTo(b['day_start_ms'] as int),
        );
  for (var i = 1; i < days.length; i++) {
    final a = days[i - 1], b = days[i];
    if (a['day_end_ms'] != b['day_start_ms'] ||
        a['timezone'] != b['timezone'] ||
        a['covered_ms'] != b['covered_ms']) {
      continue;
    }
    final delta = (a['total_ms'] as int) - (b['total_ms'] as int);
    saved = (saved ?? 0) + (delta > 0 ? delta : 0);
  }
  return saved;
}
