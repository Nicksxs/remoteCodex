import 'package:flutter/material.dart';
import '../models/bridge_models.dart';

class QuestionCard extends StatefulWidget {
  final List<AskQuestionItem> questions;
  final bool disabled;
  final Future<void> Function(String formattedAnswer) onSubmit;

  const QuestionCard({
    super.key,
    required this.questions,
    required this.disabled,
    required this.onSubmit,
  });

  @override
  State<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<QuestionCard> {
  final Map<int, Set<String>> _selected = {};
  final Map<int, TextEditingController> _customCtrls = {};

  @override
  void dispose() {
    for (final ctrl in _customCtrls.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  TextEditingController _ctrlFor(int idx) => _customCtrls.putIfAbsent(idx, TextEditingController.new);

  Future<void> _submit() async {
    final lines = <String>[];
    for (var i = 0; i < widget.questions.length; i++) {
      final q = widget.questions[i];
      final picks = <String>[...(_selected[i] ?? const <String>{})];
      final extra = _ctrlFor(i).text.trim();
      if (extra.isNotEmpty) picks.add(extra);
      if (picks.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('请先选择或填写：${q.question}')));
        return;
      }
      if (widget.questions.length == 1) {
        lines.add(picks.join('；'));
      } else {
        lines.add('${i + 1}. ${q.question}\n答：${picks.join('；')}');
      }
    }
    await widget.onSubmit(lines.join('\n\n'));
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF151914),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x47C9F56F)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('ANTIGRAVITY QUESTION',
              style: TextStyle(color: Color(0xFFC9F56F), fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.3)),
          const SizedBox(height: 6),
          Text(
            widget.questions.length > 1 ? '请回答以下 ${widget.questions.length} 个问题' : '需要你的确认',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < widget.questions.length; i++) ...[
            Text(
              '${widget.questions.length > 1 ? '${i + 1}. ' : ''}${widget.questions[i].question}'
              '${widget.questions[i].isMultiSelect ? '（可多选）' : ''}',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const SizedBox(height: 6),
            for (final opt in widget.questions[i].options)
              widget.questions[i].isMultiSelect
                  ? CheckboxListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(opt, style: const TextStyle(fontSize: 13)),
                      value: (_selected[i] ?? const <String>{}).contains(opt),
                      onChanged: (checked) {
                        setState(() {
                          final set = _selected.putIfAbsent(i, () => <String>{});
                          if (checked == true) {
                            set.add(opt);
                          } else {
                            set.remove(opt);
                          }
                        });
                      },
                    )
                  : RadioListTile<String>(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(opt, style: const TextStyle(fontSize: 13)),
                      value: opt,
                      groupValue: (_selected[i] ?? const <String>{}).firstOrNull,
                      onChanged: (val) {
                        if (val == null) return;
                        setState(() => _selected[i] = {val});
                      },
                    ),
            TextField(
              controller: _ctrlFor(i),
              decoration: const InputDecoration(
                hintText: '其他补充（可选）',
                isDense: true,
              ),
            ),
            const SizedBox(height: 14),
          ],
          FilledButton(
            onPressed: widget.disabled ? null : _submit,
            child: const Text('提交回答'),
          ),
        ],
      ),
    );
  }
}
