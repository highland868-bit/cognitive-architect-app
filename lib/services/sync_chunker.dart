import 'dart:convert';

/// Largest cloud record this app will build. Firestore's hard limit is
/// 1,048,576 bytes per record, so this leaves a wide margin.
const int defaultMaxChunkBytes = 400000;

/// Splits chat entries (as JSON maps) into cloud records, keyed by month and
/// part number, e.g. "2026-11_001". Each value is a JSON array.
///
/// The same entries always produce the same records, so unchanged ones don't
/// need uploading again. Adding entries never reduces the number of parts in
/// a month, so no old record is ever left behind.
///
/// Pure Dart (no dart:html) so it can be tested with `flutter test`.
Map<String, String> splitIntoChunks(
  List<Map<String, dynamic>> entries, {
  int maxBytes = defaultMaxChunkBytes,
}) {
  String sortKey(Map<String, dynamic> e) => '${e['timestamp']}|${e['role']}|${e['text']}';
  final sorted = [...entries]..sort((a, b) => sortKey(a).compareTo(sortKey(b)));

  final byMonth = <String, List<String>>{};
  for (final e in sorted) {
    final month = (e['timestamp'] as String).substring(0, 7);
    byMonth.putIfAbsent(month, () => []).add(jsonEncode(e));
  }

  final chunks = <String, String>{};
  byMonth.forEach((month, items) {
    var part = 1;
    var current = <String>[];
    var size = 2; // the surrounding [ ]

    void flush() {
      chunks['${month}_${part.toString().padLeft(3, '0')}'] = '[${current.join(',')}]';
      part++;
      current = <String>[];
      size = 2;
    }

    for (final item in items) {
      final itemBytes = utf8.encode(item).length + 1; // plus a comma
      if (current.isNotEmpty && size + itemBytes > maxBytes) flush();
      current.add(item);
      size += itemBytes;
    }
    if (current.isNotEmpty) flush();
  });
  return chunks;
}
