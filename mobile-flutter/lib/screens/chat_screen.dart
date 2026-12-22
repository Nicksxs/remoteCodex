import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/bridge_models.dart';
import '../services/bridge_client.dart';
import '../widgets/question_card.dart';

class ChatScreen extends StatefulWidget {
  final BridgeClient client;
  const ChatScreen({super.key, required this.client});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _promptCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.client.addListener(_onUpdate);
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
  }

  void _onUpdate() {
    if (!mounted) return;
    final nearBottom = !_scrollCtrl.hasClients ||
        (_scrollCtrl.position.maxScrollExtent - _scrollCtrl.offset) < 160;
    setState(() {});
    if (nearBottom) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }
  }

  void _scrollToBottom() {
    if (!_scrollCtrl.hasClients) return;
    _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
  }

  @override
  void dispose() {
    widget.client.removeListener(_onUpdate);
    _promptCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _send([String? overrideText]) async {
    final text = (overrideText ?? _promptCtrl.text).trim();
    if (text.isEmpty) return;
    if (overrideText == null) _promptCtrl.clear();
    try {
      await widget.client.sendMessage(text);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  bool _isAwaitingAnswer(int index) {
    final order = widget.client.itemOrder;
    for (var i = index + 1; i < order.length; i++) {
      if (widget.client.items[order[i]]?.type == 'userMessage') return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final client = widget.client;
    final thread = client.currentThread;
    final isAntigravity = thread?.provider == 'antigravity';
    final canSend = !client.sending && !(isAntigravity && client.busy);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(thread?.displayTitle ?? '会话', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15)),
            Text(
              client.busy
                  ? '${isAntigravity ? 'Antigravity' : 'Codex'} 工作中'
                  : (client.writerLocked ? '电脑端正占用，发送将自动分叉继续' : '${isAntigravity ? 'Antigravity' : 'Codex'} 已连接'),
              style: TextStyle(
                fontSize: 11,
                color: client.busy ? const Color(0xFFFFD078) : const Color(0xFF98A395),
              ),
            ),
          ],
        ),
        actions: [
          if (client.busy)
            IconButton(
              icon: const Icon(Icons.stop_circle_outlined, color: Color(0xFFFF9185)),
              tooltip: '停止任务',
              onPressed: client.stopTurn,
            ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: client.itemOrder.isEmpty
                ? const Center(child: Text('还没有消息，在下方输入任务开始对话', style: TextStyle(color: Color(0xFF98A395))))
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                    itemCount: client.itemOrder.length,
                    itemBuilder: (context, index) {
                      final id = client.itemOrder[index];
                      final item = client.items[id];
                      if (item == null) return const SizedBox.shrink();
                      return Padding(
                        key: ValueKey(id),
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _buildItem(item, index),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: Color(0xFF0C0F0B),
                border: Border(top: BorderSide(color: Color(0x1FEBF4E5))),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _promptCtrl,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) { if (canSend) _send(); },
                      decoration: InputDecoration(
                        hintText: '给 ${isAntigravity ? 'Antigravity' : 'Codex'} 一个任务…',
                        filled: true,
                        fillColor: const Color(0xFF151914),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                          borderSide: const BorderSide(color: Color(0x28EBF4E5)),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: canSend ? () => _send() : null,
                    icon: const Icon(Icons.arrow_upward),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItem(ChatItem item, int index) {
    if (item.type == 'userMessage') {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.84),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: const BoxDecoration(
            color: Color(0xFF282E26),
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(5),
            ),
          ),
          child: SelectableText(item.text, style: const TextStyle(height: 1.5)),
        ),
      );
    }

    if (item.type == 'agentMessage') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.provider.toUpperCase(),
            style: const TextStyle(
              color: Color(0xFFC9F56F),
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 6),
          MarkdownBody(
            data: item.text,
            selectable: true,
            onTapLink: (_, href, __) {
              if (href == null) return;
              final uri = Uri.tryParse(href);
              if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
                launchUrl(uri, mode: LaunchMode.externalApplication);
              }
            },
            styleSheet: MarkdownStyleSheet(
              p: const TextStyle(color: Color(0xFFEAF0E6), fontSize: 15, height: 1.6),
              code: const TextStyle(
                color: Color(0xFFDDF7A7),
                backgroundColor: Color(0x18C9F56F),
                fontFamily: 'monospace',
                fontSize: 13,
              ),
              codeblockDecoration: BoxDecoration(
                color: const Color(0xFF080A08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0x1FEBF4E5)),
              ),
            ),
          ),
        ],
      );
    }

    if (item.type == 'askQuestion' && item.questions.isNotEmpty) {
      if (_isAwaitingAnswer(index)) {
        return QuestionCard(
          questions: item.questions,
          disabled: widget.client.sending || widget.client.busy,
          onSubmit: (answer) => _send(answer),
        );
      }
      return _activityTile('问题 · 已回答（${item.questions.length} 题）',
          item.questions.asMap().entries.map((e) => '${e.key + 1}. ${e.value.question}').join('\n'), false);
    }

    return _activityTile(item.title.isNotEmpty ? item.title : item.type, item.text, item.failed);
  }

  Widget _activityTile(String title, String body, bool failed) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF151914),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: failed ? const Color(0x59FF9185) : const Color(0x1FEBF4E5)),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        title: Text(title, style: const TextStyle(fontSize: 13, color: Color(0xFFCBD4C7))),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SelectableText(
              body.isEmpty ? '进行中…' : body,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Color(0xFF98A395), height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
