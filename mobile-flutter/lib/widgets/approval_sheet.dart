import 'dart:convert';
import 'package:flutter/material.dart';
import '../models/bridge_models.dart';

class ApprovalSheet extends StatelessWidget {
  final ApprovalRequest request;
  final Future<void> Function(Map<String, dynamic> result) onAnswer;

  const ApprovalSheet({super.key, required this.request, required this.onAnswer});

  @override
  Widget build(BuildContext context) {
    final isAntigravity = request.method == 'session/request_permission';
    final params = request.params;
    final details = isAntigravity
        ? const JsonEncoder.withIndent('  ').convert(params['toolCall'] ?? params)
        : '${params['command'] ?? params['grantRoot'] ?? params['reason'] ?? const JsonEncoder.withIndent('  ').convert(params)}'
            '${params['cwd'] != null ? '\n\n工作目录：${params['cwd']}' : ''}';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isAntigravity ? 'Antigravity 请求权限' : 'Codex 请求审批',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            if (isAntigravity && params['cwd'] != null) ...[
              const SizedBox(height: 6),
              Text('工作目录：${params['cwd']}', style: const TextStyle(color: Color(0xFF98A395), fontSize: 12)),
            ],
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220),
              child: SingleChildScrollView(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF080A08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SelectableText(
                    details,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: Color(0xFFE2EADF)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            if (isAntigravity) ..._buildAntigravityButtons(params) else ..._buildCodexButtons(),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildAntigravityButtons(Map<String, dynamic> params) {
    final options = (params['options'] as List? ?? const []).whereType<Map>().toList();
    return [
      for (final opt in options) ...[
        if (opt['kind'] == 'allow_once')
          FilledButton(
            onPressed: () => onAnswer({'optionId': opt['optionId']}),
            child: const Text('本次允许'),
          )
        else
          OutlinedButton(
            onPressed: () => onAnswer({'optionId': opt['optionId']}),
            child: const Text('本次拒绝', style: TextStyle(color: Color(0xFFFF9185))),
          ),
        const SizedBox(height: 8),
      ],
      TextButton(
        onPressed: () => onAnswer(const {}),
        child: const Text('取消本轮'),
      ),
    ];
  }

  List<Widget> _buildCodexButtons() => [
        FilledButton(
          onPressed: () => onAnswer({'decision': 'accept'}),
          child: const Text('本次允许'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => onAnswer({'decision': 'acceptForSession'}),
          child: const Text('本会话允许'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => onAnswer({'decision': 'decline'}),
          child: const Text('拒绝', style: TextStyle(color: Color(0xFFFF9185))),
        ),
      ];
}
