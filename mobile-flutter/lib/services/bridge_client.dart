import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/bridge_models.dart';

class BridgeClient extends ChangeNotifier {
  final HostProfile host;
  final http.Client _http = http.Client();

  BridgeStatus? status;
  bool connected = false;
  String? errorMessage;

  final Map<String, List<ThreadSummary>> threadsByProvider = {
    'codex': [],
    'antigravity': [],
  };
  final Map<String, String?> nextCursorByProvider = {
    'codex': null,
    'antigravity': null,
  };

  ThreadSummary? currentThread;
  bool writerLocked = false;
  String? _subscribedCodexThreadId;
  String? activeTurnId;
  bool busy = false;
  bool sending = false;

  final List<String> itemOrder = [];
  final Map<String, ChatItem> items = {};
  final Map<String, ApprovalRequest> pendingApprovals = {};

  int _eventCursor = 0;
  String _eventSession = '';
  bool _disposed = false;
  bool _loopRunning = false;
  http.Client? _streamClient;

  BridgeClient(this.host);

  List<String> get enabledProviders {
    final s = status;
    if (s == null) return const ['codex'];
    return ['codex', 'antigravity']
        .where((p) => s.providers[p]?.enabled == true)
        .toList();
  }

  List<ThreadSummary> threadsFor(String filter) {
    if (filter != 'all') return List.unmodifiable(threadsByProvider[filter] ?? const []);
    final merged = enabledProviders.expand((p) => threadsByProvider[p] ?? const <ThreadSummary>[]).toList();
    merged.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return merged;
  }

  Future<void> connect() async {
    errorMessage = null;
    try {
      final raw = await _getJson('/api/status');
      status = BridgeStatus.fromJson(raw);
      connected = true;
      if (_eventSession != status!.eventSession) {
        _eventSession = status!.eventSession;
        _eventCursor = status!.eventCursor;
      }
      notifyListeners();
      await Future.wait([refreshThreads(), loadPending()]);
      _startEventLoop();
    } catch (e) {
      connected = false;
      errorMessage = e.toString().replaceFirst('Exception: ', '');
      notifyListeners();
      rethrow;
    }
  }

  Future<void> refreshAll() async {
    await Future.wait([
      refreshThreads(),
      loadPending(),
      if (currentThread != null) refreshCurrentThread(),
    ]);
  }

  Future<void> refreshThreads() async {
    await Future.wait(enabledProviders.map((p) => loadProviderThreads(p)));
  }

  Future<void> loadProviderThreads(String provider, {String? cursor}) async {
    final info = status?.providers[provider];
    if (info != null && !info.ready && cursor == null) return;
    try {
      final res = await rpc('thread/list', {
        'limit': 100,
        'sortKey': 'updated_at',
        'sortDirection': 'desc',
        if (cursor != null) 'cursor': cursor,
      }, provider: provider);
      final data = (res['data'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((m) => ThreadSummary.fromJson(provider, m))
          .toList();
      if (cursor == null) {
        threadsByProvider[provider] = data;
      } else {
        final byId = {for (final t in threadsByProvider[provider]!) t.id: t};
        for (final t in data) {
          byId[t.id] = t;
        }
        threadsByProvider[provider] = byId.values.toList();
      }
      nextCursorByProvider[provider] = res['nextCursor'] as String?;
      notifyListeners();
    } catch (_) {
      // Keep existing list on transient error.
    }
  }

  Future<void> loadPending() async {
    try {
      final raw = await _getJson('/api/pending');
      pendingApprovals.clear();
      for (final entry in (raw['data'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
        final req = ApprovalRequest.fromJson(entry);
        pendingApprovals[req.id] = req;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> openThread(ThreadSummary thread) async {
    await _releaseCodexWriter(exceptThreadId: thread.provider == 'codex' ? thread.id : null);
    final loaded = await _fetchThread(thread);
    _applyThread(loaded.thread, thread.provider, writerLocked: loaded.writerLocked);
  }

  Future<void> refreshCurrentThread() async {
    final cur = currentThread;
    if (cur == null) return;
    try {
      final loaded = await _fetchThread(cur);
      if (currentThread?.id == cur.id && currentThread?.provider == cur.provider) {
        _applyThread(loaded.thread, cur.provider, writerLocked: loaded.writerLocked);
      }
    } catch (_) {}
  }

  Future<void> leaveThread() async {
    await _releaseCodexWriter();
    currentThread = null;
    writerLocked = false;
    activeTurnId = null;
    busy = false;
    itemOrder.clear();
    items.clear();
    notifyListeners();
  }

  Future<ThreadSummary> createThread({
    required String provider,
    required String cwd,
    String approvalPolicy = 'on-request',
    String sandbox = 'workspace-write',
  }) async {
    await _releaseCodexWriter();
    final params = <String, dynamic>{
      'cwd': cwd,
      if (provider == 'codex') ...{
        'approvalPolicy': approvalPolicy,
        'sandbox': sandbox,
      },
    };
    final res = await rpc('thread/start', params, provider: provider);
    final rawThread = res['thread'] as Map<String, dynamic>? ?? const {};
    final summary = ThreadSummary.fromJson(provider, rawThread);
    if (provider == 'codex') _subscribedCodexThreadId = summary.id;
    _applyThread(rawThread, provider, writerLocked: false);
    unawaited(loadProviderThreads(provider));
    return summary;
  }

  Future<void> sendMessage(String text) async {
    final cur = currentThread;
    final trimmed = text.trim();
    if (cur == null || trimmed.isEmpty || sending) return;
    sending = true;
    notifyListeners();
    try {
      var threadId = cur.id;
      final input = [
        {'type': 'text', 'text': trimmed}
      ];
      if (cur.provider == 'codex' && busy && activeTurnId != null) {
        await rpc('turn/steer', {
          'threadId': threadId,
          'input': input,
          'expectedTurnId': activeTurnId,
        }, provider: 'codex');
        return;
      }

      if (cur.provider == 'codex' && writerLocked) {
        threadId = await _ensureWritableCodex(threadId);
      }

      Map<String, dynamic> res;
      try {
        res = await rpc('turn/start', {'threadId': threadId, 'input': input}, provider: cur.provider);
      } catch (e) {
        if (cur.provider == 'codex' && _isActiveWriterError(e)) {
          threadId = await _forkCodex(threadId);
          res = await rpc('turn/start', {'threadId': threadId, 'input': input}, provider: 'codex');
        } else {
          rethrow;
        }
      }
      final turn = res['turn'] as Map<String, dynamic>?;
      if (turn?['id'] != null) {
        activeTurnId = turn!['id'].toString();
        busy = true;
      }
      notifyListeners();
    } finally {
      sending = false;
      notifyListeners();
    }
  }

  Future<void> stopTurn() async {
    final cur = currentThread;
    if (cur == null || activeTurnId == null) return;
    await rpc('turn/interrupt', {
      'threadId': cur.id,
      'turnId': activeTurnId,
    }, provider: cur.provider);
  }

  Future<void> respondApproval(ApprovalRequest req, Map<String, dynamic> result) async {
    await _postJson('/api/respond', {'id': req.id, 'result': result});
    pendingApprovals.remove(req.id);
    notifyListeners();
  }

  Future<Map<String, dynamic>> rpc(String method, Map<String, dynamic> params, {required String provider}) async {
    final raw = await _postJson('/api/rpc', {
      'provider': provider,
      'method': method,
      'params': params,
    });
    return (raw['result'] as Map<String, dynamic>?) ?? const {};
  }

  Future<({Map<String, dynamic> thread, bool writerLocked})> _fetchThread(ThreadSummary thread) async {
    if (thread.provider == 'antigravity') {
      final res = await rpc('thread/resume', {
        'threadId': thread.id,
        if (thread.cwd.isNotEmpty) 'cwd': thread.cwd,
      }, provider: 'antigravity');
      return (thread: (res['thread'] as Map<String, dynamic>?) ?? const {}, writerLocked: false);
    }

    try {
      final res = await rpc('thread/resume', {'threadId': thread.id}, provider: 'codex');
      _subscribedCodexThreadId = thread.id;
      return (thread: (res['thread'] as Map<String, dynamic>?) ?? const {}, writerLocked: false);
    } catch (e) {
      if (!_isActiveWriterError(e)) rethrow;
      final res = await rpc('thread/read', {'threadId': thread.id, 'includeTurns': true}, provider: 'codex');
      return (thread: (res['thread'] as Map<String, dynamic>?) ?? const {}, writerLocked: true);
    }
  }

  Future<String> _ensureWritableCodex(String threadId) async {
    try {
      await rpc('thread/resume', {'threadId': threadId}, provider: 'codex');
      writerLocked = false;
      _subscribedCodexThreadId = threadId;
      notifyListeners();
      return threadId;
    } catch (e) {
      if (!_isActiveWriterError(e)) rethrow;
      return _forkCodex(threadId);
    }
  }

  Future<String> _forkCodex(String threadId) async {
    final res = await rpc('thread/fork', {'threadId': threadId}, provider: 'codex');
    final raw = res['thread'] as Map<String, dynamic>? ?? const {};
    final forked = ThreadSummary.fromJson('codex', raw);
    currentThread = forked;
    writerLocked = false;
    _subscribedCodexThreadId = forked.id;
    notifyListeners();
    unawaited(loadProviderThreads('codex'));
    return forked.id;
  }

  Future<void> _releaseCodexWriter({String? exceptThreadId}) async {
    final held = _subscribedCodexThreadId;
    if (held == null || held == exceptThreadId) return;
    if (currentThread?.provider == 'codex' && currentThread?.id == held && busy) return;
    _subscribedCodexThreadId = null;
    try {
      await rpc('thread/unsubscribe', {'threadId': held}, provider: 'codex');
    } catch (_) {}
  }

  void _applyThread(Map<String, dynamic> rawThread, String provider, {required bool writerLocked}) {
    currentThread = ThreadSummary.fromJson(provider, rawThread);
    this.writerLocked = writerLocked;
    activeTurnId = null;
    itemOrder.clear();
    items.clear();
    for (final turn in (rawThread['turns'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      for (final rawItem in (turn['items'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
        final item = ChatItem.fromJson(provider, rawItem);
        if (item.id.isNotEmpty) {
          if (!items.containsKey(item.id)) itemOrder.add(item.id);
          items[item.id] = item;
        }
      }
      if (!writerLocked && turn['status'] == 'inProgress') {
        activeTurnId = turn['id']?.toString();
      }
    }
    busy = !writerLocked && (currentThread!.active || activeTurnId != null);
    notifyListeners();
  }

  void _startEventLoop() {
    if (_loopRunning || _disposed) return;
    _loopRunning = true;
    unawaited(_runEventLoop());
  }

  Future<void> _runEventLoop() async {
    while (!_disposed) {
      try {
        if (status?.eventTransport == 'poll') {
          await _pollOnce();
        } else {
          await _streamSse();
        }
      } catch (_) {
        if (_disposed) break;
        connected = false;
        notifyListeners();
        await Future.delayed(const Duration(milliseconds: 1600));
        try {
          final raw = await _getJson('/api/status');
          status = BridgeStatus.fromJson(raw);
          connected = true;
          notifyListeners();
          unawaited(refreshAll());
        } catch (_) {}
      }
    }
    _loopRunning = false;
  }

  Future<void> _pollOnce() async {
    final raw = await _getJson('/api/events/poll?after=$_eventCursor');
    connected = true;
    final truncated = raw['truncated'] == true;
    for (final ev in (raw['data'] as List? ?? const []).whereType<Map<String, dynamic>>()) {
      final seq = (ev['seq'] as num?)?.toInt() ?? 0;
      if (seq > _eventCursor) _eventCursor = seq;
      _handleBridgeEvent(ev);
    }
    final cursor = (raw['cursor'] as num?)?.toInt() ?? _eventCursor;
    if (cursor > _eventCursor) _eventCursor = cursor;
    if (truncated) unawaited(refreshAll());
  }

  Future<void> _streamSse() async {
    _streamClient?.close();
    final client = http.Client();
    _streamClient = client;
    final request = http.Request('GET', Uri.parse('${host.baseUrl}/api/events'));
    request.headers['Authorization'] = 'Bearer ${host.token}';
    request.headers['Accept'] = 'text/event-stream';
    final response = await client.send(request);
    if (response.statusCode != 200) {
      throw Exception('事件流连接失败 (${response.statusCode})');
    }
    connected = true;
    notifyListeners();
    var buffer = '';
    await for (final chunk in response.stream.transform(utf8.decoder)) {
      if (_disposed) break;
      buffer += chunk.replaceAll('\r\n', '\n');
      while (true) {
        final idx = buffer.indexOf('\n\n');
        if (idx < 0) break;
        final block = buffer.substring(0, idx);
        buffer = buffer.substring(idx + 2);
        final data = block
            .split('\n')
            .where((line) => line.startsWith('data:'))
            .map((line) => line.substring(5).trimLeft())
            .join('\n');
        if (data.isNotEmpty) {
          final parsed = jsonDecode(data);
          if (parsed is Map<String, dynamic>) _handleBridgeEvent(parsed);
        }
      }
    }
  }

  void _handleBridgeEvent(Map<String, dynamic> event) {
    final kind = event['kind']?.toString();
    final message = event['message'] as Map<String, dynamic>? ?? const {};
    if (kind == 'serverRequest') {
      final req = ApprovalRequest.fromJson(message);
      pendingApprovals[req.id] = req;
      notifyListeners();
      return;
    }
    if (kind == 'requestResolved') {
      pendingApprovals.remove(message['id']?.toString());
      notifyListeners();
      return;
    }
    if (kind == 'notification') {
      _handleNotification(message);
    }
  }

  void _handleNotification(Map<String, dynamic> message) {
    final provider = message['provider']?.toString() ?? 'codex';
    final method = message['method']?.toString() ?? '';
    final params = message['params'] as Map<String, dynamic>? ?? const {};
    final threadId = params['threadId']?.toString();
    final isCur = currentThread != null &&
        currentThread!.id == threadId &&
        currentThread!.provider == provider;

    if (method == 'turn/started' && isCur) {
      activeTurnId = (params['turn'] as Map?)?['id']?.toString() ?? activeTurnId;
      busy = true;
      notifyListeners();
    } else if (method == 'turn/completed' && isCur) {
      busy = false;
      activeTurnId = null;
      notifyListeners();
      unawaited(loadProviderThreads(provider));
    } else if ((method == 'item/started' || method == 'item/completed') && isCur) {
      final rawItem = params['item'] as Map<String, dynamic>?;
      if (rawItem != null) {
        final item = ChatItem.fromJson(provider, rawItem);
        if (item.id.isNotEmpty) {
          if (!items.containsKey(item.id)) itemOrder.add(item.id);
          items[item.id] = item;
          notifyListeners();
        }
      }
    } else if (method == 'item/agentMessage/delta' && isCur) {
      final itemId = params['itemId']?.toString() ?? '';
      final delta = params['delta']?.toString() ?? '';
      if (itemId.isNotEmpty && delta.isNotEmpty) {
        final existing = items[itemId];
        if (existing != null) {
          existing.text += delta;
        } else {
          itemOrder.add(itemId);
          items[itemId] = ChatItem(id: itemId, type: 'agentMessage', provider: provider, text: delta);
        }
        notifyListeners();
      }
    } else if (method == 'item/commandExecution/outputDelta' && isCur) {
      final itemId = params['itemId']?.toString() ?? '';
      final delta = params['delta']?.toString() ?? '';
      final existing = items[itemId];
      if (existing != null && delta.isNotEmpty) {
        existing.text += delta;
        notifyListeners();
      }
    } else if (method == 'thread/name/updated') {
      unawaited(loadProviderThreads(provider));
    }
  }

  bool _isActiveWriterError(Object e) => e.toString().toLowerCase().contains('already has an active writer');

  Future<Map<String, dynamic>> _getJson(String path) async {
    final res = await _http.get(
      Uri.parse('${host.baseUrl}$path'),
      headers: {'Authorization': 'Bearer ${host.token}'},
    );
    return _decodeResponse(res);
  }

  Future<Map<String, dynamic>> _postJson(String path, Map<String, dynamic> body) async {
    final res = await _http.post(
      Uri.parse('${host.baseUrl}$path'),
      headers: {
        'Authorization': 'Bearer ${host.token}',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(body),
    );
    return _decodeResponse(res);
  }

  Map<String, dynamic> _decodeResponse(http.Response res) {
    final decoded = res.body.isNotEmpty ? jsonDecode(res.body) : const <String, dynamic>{};
    if (res.statusCode < 200 || res.statusCode >= 300) {
      final msg = decoded is Map ? (decoded['error']?.toString() ?? '请求失败 (${res.statusCode})') : '请求失败 (${res.statusCode})';
      throw Exception(msg);
    }
    return decoded is Map<String, dynamic> ? decoded : const {};
  }

  @override
  void dispose() {
    _disposed = true;
    _streamClient?.close();
    _http.close();
    super.dispose();
  }
}
