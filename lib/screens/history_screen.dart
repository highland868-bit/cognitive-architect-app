import 'package:flutter/material.dart';
import '../services/conversation_log_service.dart';
import '../services/file_saver.dart';
import '../services/history_export.dart';
import '../services/user_profile_service.dart';
import '../widgets/agent_drawer.dart';
import '../widgets/conversation_turn_tile.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key});

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  final _log = ConversationLogService();
  late final Future<List<ConversationEntry>> _entries = _log.readAll();
  bool _exporting = false;

  /// Saves this device's chats and current profile notes as a text file.
  /// Reads only local storage: iPhone allows the share sheet only right
  /// after a tap, so nothing slow (like a sync) can go in between.
  Future<void> _export() async {
    if (_exporting) return;
    setState(() => _exporting = true);
    String message;
    try {
      final entries = await _log.readAll();
      final profile = await UserProfileService().read();
      if (entries.isEmpty && profile.core.isEmpty && profile.notes.isEmpty) {
        message = 'Nothing to export yet.';
      } else {
        final now = DateTime.now();
        final result = await saveTextFile(
          exportFileName(now),
          buildHistoryExport(
            [for (final e in entries) e.toJson()],
            profile.toJson(),
            exportedAt: now,
          ),
        );
        message = switch (result) {
          'downloaded' => 'Download started. Check Downloads, and keep the file private.',
          'shared' => 'Export finished. Keep the file private.',
          'cancelled' => 'Export cancelled.',
          'unsupported' =>
            "This device can't save the file from the app. Try exporting on your computer.",
          _ => 'Export failed ($result)',
        };
      }
    } catch (e) {
      message = 'Export failed: $e';
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Groups turns by drawer topic, ordered by which topic was most
  /// recently active.
  List<MapEntry<String?, List<ConversationTurn>>> _groupByAgent(List<ConversationTurn> turns) {
    final groups = <String?, List<ConversationTurn>>{};
    for (final turn in turns) {
      groups.putIfAbsent(turn.agent, () => []).add(turn);
    }
    final result = groups.entries.toList()
      ..sort((a, b) {
        final aLatest = a.value.map((t) => t.timestamp).reduce((x, y) => x.isAfter(y) ? x : y);
        final bLatest = b.value.map((t) => t.timestamp).reduce((x, y) => x.isAfter(y) ? x : y);
        return bLatest.compareTo(aLatest);
      });
    return result;
  }

  String _groupLabel(String? agent) {
    if (agent == null) return 'Unsent / other';
    if (agent == 'SENTINEL') return 'Safety check-in';
    final match = agentOptions.where((a) => a.id == agent);
    return match.isNotEmpty ? match.first.label : agent;
  }

  IconData _groupIcon(String? agent) {
    if (agent == null) return Icons.help_outline;
    if (agent == 'SENTINEL') return Icons.shield_outlined;
    final match = agentOptions.where((a) => a.id == agent);
    return match.isNotEmpty ? match.first.icon : Icons.chat_bubble_outline;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('History'),
        actions: [
          TextButton.icon(
            onPressed: _exporting ? null : _export,
            icon: const Icon(Icons.download),
            label: const Text('Export'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: FutureBuilder<List<ConversationEntry>>(
        future: _entries,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final entries = snapshot.data!;
          if (entries.isEmpty) {
            return const Center(child: Text('No conversations yet.'));
          }
          final groups = _groupByAgent(_log.pairTurns(entries));
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: groups.length,
            itemBuilder: (context, i) {
              final group = groups[i];
              return ExpansionTile(
                initiallyExpanded: i == 0,
                leading: Icon(_groupIcon(group.key)),
                title: Text(_groupLabel(group.key)),
                subtitle: Text(
                  '${group.value.length} exchange${group.value.length == 1 ? '' : 's'}',
                ),
                children: [
                  for (final turn in group.value.reversed) ConversationTurnTile(turn: turn),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

