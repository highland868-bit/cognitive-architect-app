import 'dart:convert';
import 'package:cognitive_architect/services/sync_chunker.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> entry(int month, int i, [String? text]) => {
      'timestamp': '2026-${month.toString().padLeft(2, '0')}-01T10:00:00.${i.toString().padLeft(6, '0')}',
      'role': i.isEven ? 'user' : 'assistant',
      // Emoji and accents take more than one byte each.
      'text': text ?? 'message $i 🙂 é ' * 20,
    };

List<dynamic> unpack(Map<String, String> chunks) =>
    chunks.values.expand((v) => jsonDecode(v) as List<dynamic>).toList();

void main() {
  test('empty history makes no records', () {
    expect(splitIntoChunks([]), isEmpty);
  });

  test('keeps every message exactly once and respects the size limit', () {
    final entries = [for (var i = 0; i < 500; i++) entry(10 + i % 2, i)];
    final chunks = splitIntoChunks(entries, maxBytes: 5000);
    expect(chunks.length, greaterThan(2));
    for (final value in chunks.values) {
      expect(utf8.encode(value).length, lessThanOrEqualTo(5000));
    }
    expect(unpack(chunks).map(jsonEncode).toList()..sort(),
        entries.map(jsonEncode).toList()..sort());
  });

  test('large history stays under the Firestore limit with the default size', () {
    final entries = [for (var i = 0; i < 3000; i++) entry(11, i)];
    final chunks = splitIntoChunks(entries);
    expect(utf8.encode(jsonEncode(entries)).length, greaterThan(1048576));
    for (final value in chunks.values) {
      expect(utf8.encode(value).length, lessThanOrEqualTo(defaultMaxChunkBytes));
    }
    expect(unpack(chunks).length, 3000);
  });

  test('input order does not matter', () {
    final entries = [for (var i = 0; i < 100; i++) entry(11, i)];
    expect(splitIntoChunks(entries.reversed.toList(), maxBytes: 3000),
        splitIntoChunks(entries, maxBytes: 3000));
  });

  test('a new month leaves older records unchanged', () {
    final old = [for (var i = 0; i < 100; i++) entry(10, i)];
    final before = splitIntoChunks(old, maxBytes: 3000);
    final after = splitIntoChunks([...old, entry(11, 1)], maxBytes: 3000);
    for (final key in before.keys) {
      expect(after[key], before[key]);
    }
    expect(after.length, before.length + 1);
  });

  test('merging in older messages never drops a record name', () {
    final all = [for (var i = 0; i < 200; i++) entry(11, i, 'x' * (20 + (i * 37) % 400))];
    final some = [for (var i = 0; i < 200; i += 3) all[i]];
    final before = splitIntoChunks(some, maxBytes: 2000);
    final after = splitIntoChunks(all, maxBytes: 2000);
    expect(after.keys.toSet().containsAll(before.keys), isTrue);
  });
}
