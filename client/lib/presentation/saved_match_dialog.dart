import 'package:flutter/material.dart';
import '../domain/saved_match.dart';
import 'online_widgets.dart';

class SavedMatchDialog extends StatefulWidget {
  const SavedMatchDialog({
    required this.repository,
    required this.id,
    required this.attemptId,
    required this.offline,
    super.key,
  });
  final SavedMatches repository;
  final String id, attemptId;
  final bool offline;

  @override
  State<SavedMatchDialog> createState() => _SavedMatchDialogState();
}

class _SavedMatchDialogState extends State<SavedMatchDialog> {
  late Future<SavedMatch> _result = _read();
  Future<SavedMatch> _read() {
    final future = widget.repository.match(widget.id, widget.attemptId);
    future.ignore();
    return future;
  }

  void _refresh() => setState(() {
    _result = _read();
  });

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.offline ? '虚构案号匹配' : '案号匹配记录'),
    content: SizedBox(
      width: 520,
      height: 320,
      child: SingleChildScrollView(
        key: ObjectKey(_result),
        child: OnlineResult(future: _result, retry: _refresh, render: _content),
      ),
    ),
    actions: [
      TextButton(onPressed: _refresh, child: const Text('刷新匹配')),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回记录'),
      ),
    ],
  );

  Widget _content(SavedMatch value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(switch (value.outcome) {
        MatchOutcome.notRecorded => '旧版未保存这次匹配。可返回材料页重新提取。',
        MatchOutcome.notAvailable => '这次提取尚无可用的匹配结果。',
        MatchOutcome.changed => '候选案件已变化，原列表已隐藏。请返回材料页重新提取并核对。',
        MatchOutcome.noNumber => '正文中没有识别到完整案号。',
        MatchOutcome.noMatch => '没有找到本人主办的同案号案件。',
        MatchOutcome.single => '找到 1 个候选案件，请核对案号和法院。',
        MatchOutcome.multiple => '找到 ${value.candidates.length} 个候选案件，请逐一核对。',
        MatchOutcome.numberLimit => '案号超过 10 个，请手动查找案件。',
        MatchOutcome.caseLimit => '候选案件超过 20 个，请手动查找案件。',
      }, style: Theme.of(context).textTheme.titleMedium),
      for (final candidate in value.candidates) ...[
        const Divider(),
        Text(candidate.caseNo),
        Text(candidate.court),
      ],
      const SizedBox(height: 12),
      const Text('查看和刷新不会归档。归档前仍需手动选案、核对分类并确认。'),
      if (widget.offline) const Text('仅使用本次虚构体验中的案件，关闭应用后清除。'),
    ],
  );
}
