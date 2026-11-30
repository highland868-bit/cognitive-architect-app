import 'dart:convert';

/// Builds the text of a history export. Pure Dart so it can be unit tested.
///
/// The readable copy comes first. The raw JSON sections come last, each on
/// one line, so a future restore feature can read them even if a chat
/// message happens to contain a section title. Takes only the current
/// profile, never the change records (those hold deleted notes).
const rawProfileMarker = '--- RAW PROFILE BACKUP ---';
const rawChatMarker = '--- RAW CHAT BACKUP ---';

String _two(int n) => n.toString().padLeft(2, '0');

String _date(DateTime t) => '${t.year}-${_two(t.month)}-${_two(t.day)}';

String _dateTime(DateTime t) => '${_date(t)} ${_two(t.hour)}:${_two(t.minute)}';

String exportFileName(DateTime t) =>
    'chat-history-backup-${_date(t)}-${_two(t.hour)}${_two(t.minute)}.txt';

/// [entries] and [profile] are in the same shape the app stores them.
String buildHistoryExport(
  List<Map<String, dynamic>> entries,
  Map<String, dynamic> profile, {
  required DateTime exportedAt,
}) {
  final out = StringBuffer()
    ..writeln('Cognitive Architect - history export')
    ..writeln('Exported: ${_dateTime(exportedAt)}')
    ..writeln('Messages: ${entries.length}')
    ..writeln('PRIVATE: this file contains your chats and profile notes.')
    ..writeln()
    ..writeln('--- CHAT HISTORY ---');

  for (final e in entries) {
    final agent = e['agent'] as String?;
    final speaker = e['role'] == 'user'
        ? 'You'
        : agent == null
            ? 'App'
            : 'App ($agent)';
    out
      ..writeln()
      ..writeln('[${_dateTime(DateTime.parse(e['timestamp'] as String))}] $speaker:')
      ..writeln(e['text']);
  }

  final core = profile['core'] as List<dynamic>? ?? const [];
  final notes = profile['notes'] as List<dynamic>? ?? const [];
  out
    ..writeln()
    ..writeln('--- PROFILE ---')
    ..writeln()
    ..writeln('Core facts:');
  if (core.isEmpty) out.writeln('(none)');
  for (final fact in core) {
    out.writeln('- $fact');
  }
  out
    ..writeln()
    ..writeln('Notes:');
  if (notes.isEmpty) out.writeln('(none)');
  for (final note in notes) {
    out.writeln('- [${_date(DateTime.parse(note['timestamp'] as String))}] ${note['text']}');
  }

  out
    ..writeln()
    ..writeln(rawProfileMarker)
    ..writeln(jsonEncode(profile))
    ..writeln()
    ..writeln(rawChatMarker)
    ..writeln(jsonEncode(entries));
  return out.toString();
}
