import 'dart:convert';
import 'package:cognitive_architect/services/history_export.dart';
import 'package:flutter_test/flutter_test.dart';

final entries = <Map<String, dynamic>>[
  {
    'timestamp': '2026-08-06T09:05:00.000',
    'role': 'user',
    'text': 'First line\nSecond line with “quotes” 🙂',
    'agent': null,
    'avatar_state': null,
    'breath_pattern': null,
  },
  {
    'timestamp': '2026-08-06T09:05:07.000',
    'role': 'assistant',
    'text': '--- RAW CHAT BACKUP ---',
    'agent': 'MARCUS',
    'avatar_state': 'SPEAKING',
    'breath_pattern': null,
  },
];

final profile = <String, dynamic>{
  'core': ['Sample core fact'],
  'notes': [
    {'text': 'Sample note', 'timestamp': '2026-08-07T10:00:00.000'},
  ],
};

String build(List<Map<String, dynamic>> e, Map<String, dynamic> p) =>
    buildHistoryExport(e, p, exportedAt: DateTime(2026, 11, 29, 23, 5));

/// The one-line JSON that follows the last occurrence of [marker].
dynamic rawAfter(String text, String marker) {
  final lines = const LineSplitter().convert(text);
  return jsonDecode(lines[lines.lastIndexOf(marker) + 1]);
}

void main() {
  test('readable copy shows dates, speakers and full text', () {
    final text = build(entries, profile);
    expect(text, contains('Messages: 2'));
    expect(text, contains('[2026-08-06 09:05] You:'));
    expect(text, contains('[2026-08-06 09:05] App (MARCUS):'));
    expect(text, contains('First line\nSecond line with “quotes” 🙂'));
    expect(text, contains('- Sample core fact'));
    expect(text, contains('- [2026-08-07] Sample note'));
  });

  test('raw backup returns every message and the profile unchanged', () {
    final text = build(entries, profile);
    expect(rawAfter(text, rawChatMarker), entries);
    expect(rawAfter(text, rawProfileMarker), profile);
  });

  test('empty history and profile still make a valid file', () {
    final text = build([], {'core': [], 'notes': []});
    expect(text, contains('Messages: 0'));
    expect(text, contains('(none)'));
    expect(rawAfter(text, rawChatMarker), isEmpty);
  });

  test('file name carries the date and time', () {
    expect(exportFileName(DateTime(2026, 1, 2, 3, 4)),
        'chat-history-backup-2026-01-02-0304.txt');
  });
}
