import 'package:flutter/material.dart';
import '../models/bridge_models.dart';
import '../services/bridge_client.dart';
import '../widgets/approval_sheet.dart';
import 'chat_screen.dart';

class ThreadsScreen extends StatefulWidget {
  final HostProfile host;
  const ThreadsScreen({super.key, required this.host});

  @override
  State<ThreadsScreen> createState() => _ThreadsScreenState();
}

class _ThreadsScreenState extends State<ThreadsScreen> with WidgetsBindingObserver {
  late final BridgeClient _client;
  String _filter = 'all';
  bool _connecting = true;
  bool _approvalDialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _client = BridgeClient(widget.host)..addListener(_onClientChange);
    _connect();
  }

  Future<void> _connect() async {
    setState(() => _connecting = true);
    try {
      await _client.connect();
    } catch (_) {
      // Error surfaced via _client.errorMessage
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  void _onClientChange() {
    if (!mounted) return;
    setState(() {});
    _maybeShowApproval();
  }

  void _maybeShowApproval() {
    if (_approvalDialogOpen || _client.pendingApprovals.isEmpty) return;
    final req = _client.pendingApprovals.values.first;
    _approvalDialogOpen = true;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF181D17),
      builder: (_) => ApprovalSheet(
        request: req,
        onAnswer: (result) async {
          Navigator.of(context).pop();
          await _client.respondApproval(req, result);
        },
      ),
    ).whenComplete(() {
      _approvalDialogOpen = false;
      if (mounted && _client.pendingApprovals.isNotEmpty) _maybeShowApproval();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _client.connected) {
      _client.refreshAll();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _client.removeListener(_onClientChange);
    _client.dispose();
    super.dispose();
  }

  Future<void> _openNewThreadSheet() async {
    final enabled = _client.enabledProviders;
    var selectedProvider = _filter != 'all' && enabled.contains(_filter) ? _filter : enabled.first;
    final cwdCtrl = TextEditingController(text: _client.status?.cwd ?? '');

    final created = await showModalBottomSheet<ThreadSummary>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF151914),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('新建会话', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 16),
              if (enabled.length > 1) ...[
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'codex', label: Text('Codex')),
                    ButtonSegment(value: 'antigravity', label: Text('Antigravity')),
                  ],
                  selected: {selectedProvider},
                  onSelectionChanged: (s) => setLocal(() => selectedProvider = s.first),
                ),
                const SizedBox(height: 16),
              ],
              TextField(
                controller: cwdCtrl,
                decoration: const InputDecoration(
                  labelText: '电脑上的绝对工作目录',
                  hintText: '/Users/you/project',
                ),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: () async {
                  final cwd = cwdCtrl.text.trim();
                  if (cwd.isEmpty) return;
                  try {
                    final thread = await _client.createThread(provider: selectedProvider, cwd: cwd);
                    if (ctx.mounted) Navigator.pop(ctx, thread);
                  } catch (e) {
                    if (ctx.mounted) {
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
                      );
                    }
                  }
                },
                child: const Text('创建会话'),
              ),
            ],
          ),
        ),
      ),
    );

    if (created != null && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ChatScreen(client: _client)),
      );
    }
  }

  Future<void> _openThread(ThreadSummary thread) async {
    try {
      await _client.openThread(thread);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => ChatScreen(client: _client)),
      );
      await _client.leaveThread();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final threads = _client.threadsFor(_filter);
    final dual = _client.enabledProviders.length > 1;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.host.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            Text(
              _client.connected ? '已连接' : (_connecting ? '正在连接…' : '已断线'),
              style: TextStyle(
                fontSize: 11,
                color: _client.connected ? const Color(0xFFC9F56F) : const Color(0xFF98A395),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(icon: const Icon(Icons.refresh), onPressed: _connect),
        ],
      ),
      floatingActionButton: _client.connected
          ? FloatingActionButton(
              onPressed: _openNewThreadSheet,
              child: const Icon(Icons.add),
            )
          : null,
      body: _connecting && _client.status == null
          ? const Center(child: CircularProgressIndicator())
          : _client.errorMessage != null && !_client.connected
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_client.errorMessage!, style: const TextStyle(color: Color(0xFFFF9185))),
                        const SizedBox(height: 16),
                        FilledButton(onPressed: _connect, child: const Text('重试连接')),
                      ],
                    ),
                  ),
                )
              : Column(
                  children: [
                    if (dual)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'all', label: Text('全部')),
                            ButtonSegment(value: 'codex', label: Text('Codex')),
                            ButtonSegment(value: 'antigravity', label: Text('Antigravity')),
                          ],
                          selected: {_filter},
                          onSelectionChanged: (s) => setState(() => _filter = s.first),
                        ),
                      ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: _client.refreshThreads,
                        child: threads.isEmpty
                            ? ListView(
                                children: const [
                                  SizedBox(height: 120),
                                  Center(child: Text('还没有会话，点右下角新建一个吧', style: TextStyle(color: Color(0xFF98A395)))),
                                ],
                              )
                            : ListView.separated(
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                itemCount: threads.length,
                                separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0x1FEBF4E5)),
                                itemBuilder: (context, index) {
                                  final t = threads[index];
                                  final folder = t.cwd.split('/').where((s) => s.isNotEmpty).lastOrNull ?? '—';
                                  return ListTile(
                                    title: Text(t.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                                    subtitle: Row(
                                      children: [
                                        if (dual) ...[
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: t.provider == 'antigravity'
                                                  ? const Color(0x20C9F56F)
                                                  : const Color(0xFF282E26),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              t.provider == 'antigravity' ? 'Antigravity' : 'Codex',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                                color: t.provider == 'antigravity'
                                                    ? const Color(0xFFC9F56F)
                                                    : const Color(0xFFD5E2CE),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                        ],
                                        Expanded(
                                          child: Text(
                                            folder,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Color(0xFF98A395), fontSize: 12),
                                          ),
                                        ),
                                      ],
                                    ),
                                    trailing: const Icon(Icons.chevron_right, color: Color(0xFF677063)),
                                    onTap: () => _openThread(t),
                                  );
                                },
                              ),
                      ),
                    ),
                  ],
                ),
    );
  }
}
