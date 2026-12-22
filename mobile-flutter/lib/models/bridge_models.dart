import 'dart:convert';

class HostProfile {
  final String id;
  final String name;
  final String baseUrl;
  final String token;

  const HostProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.token,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'baseUrl': baseUrl,
        'token': token,
      };

  factory HostProfile.fromJson(Map<String, dynamic> json) => HostProfile(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? 'My Mac',
        baseUrl: _normalizeBaseUrl(json['baseUrl'] as String? ?? ''),
        token: json['token'] as String? ?? '',
      );

  /// Parses a pairing URL such as `http://100.64.0.2:4173/#token=abc`
  /// or `https://xxx.trycloudflare.com/#token=abc`.
  static HostProfile? fromPairingUrl(String raw, {String? name}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    String token = '';
    if (uri.fragment.isNotEmpty) {
      final fragParams = Uri.splitQueryString(uri.fragment);
      token = fragParams['token'] ?? '';
    }
    if (token.isEmpty) {
      token = uri.queryParameters['token'] ?? '';
    }
    if (token.isEmpty) return null;
    final portSuffix = (uri.hasPort &&
            !((uri.scheme == 'http' && uri.port == 80) ||
                (uri.scheme == 'https' && uri.port == 443)))
        ? ':${uri.port}'
        : '';
    final baseUrl = '${uri.scheme}://${uri.host}$portSuffix';
    return HostProfile(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: (name != null && name.trim().isNotEmpty) ? name.trim() : uri.host,
      baseUrl: baseUrl,
      token: token,
    );
  }

  static String _normalizeBaseUrl(String raw) {
    final trimmed = raw.trim();
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }
}

class ProviderInfo {
  final String name;
  final String label;
  final bool enabled;
  final bool ready;
  final String? error;

  const ProviderInfo({
    required this.name,
    required this.label,
    required this.enabled,
    required this.ready,
    this.error,
  });

  factory ProviderInfo.fromJson(String name, Map<String, dynamic> json) => ProviderInfo(
        name: name,
        label: json['label'] as String? ?? (name == 'antigravity' ? 'Antigravity' : 'Codex'),
        enabled: json['enabled'] == true,
        ready: json['ready'] == true,
        error: json['error'] as String?,
      );
}

class BridgeStatus {
  final bool ready;
  final String cwd;
  final String eventTransport;
  final int eventCursor;
  final String eventSession;
  final Map<String, ProviderInfo> providers;

  const BridgeStatus({
    required this.ready,
    required this.cwd,
    required this.eventTransport,
    required this.eventCursor,
    required this.eventSession,
    required this.providers,
  });

  factory BridgeStatus.fromJson(Map<String, dynamic> json) {
    final rawProviders = json['providers'] as Map<String, dynamic>?;
    final providers = <String, ProviderInfo>{};
    if (rawProviders != null) {
      rawProviders.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          providers[key] = ProviderInfo.fromJson(key, value);
        }
      });
    } else {
      final single = json['provider'] == 'antigravity' ? 'antigravity' : 'codex';
      providers[single] = ProviderInfo(
        name: single,
        label: single == 'antigravity' ? 'Antigravity' : 'Codex',
        enabled: true,
        ready: json['codexReady'] == true,
        error: json['error'] as String?,
      );
    }
    return BridgeStatus(
      ready: json['codexReady'] == true,
      cwd: json['cwd'] as String? ?? '',
      eventTransport: json['eventTransport'] as String? ?? 'sse',
      eventCursor: (json['eventCursor'] as num?)?.toInt() ?? 0,
      eventSession: json['eventSession'] as String? ?? '',
      providers: providers,
    );
  }
}

class ThreadSummary {
  final String id;
  final String provider;
  final String cwd;
  final String? name;
  final String preview;
  final double updatedAt;
  final bool active;

  const ThreadSummary({
    required this.id,
    required this.provider,
    required this.cwd,
    required this.name,
    required this.preview,
    required this.updatedAt,
    required this.active,
  });

  String get displayTitle {
    if (name != null && name!.trim().isNotEmpty) return name!.trim();
    if (preview.trim().isNotEmpty) return preview.trim();
    return '未命名会话';
  }

  factory ThreadSummary.fromJson(String provider, Map<String, dynamic> json) {
    final status = json['status'];
    final isActive = status is Map && status['type'] == 'active';
    return ThreadSummary(
      id: json['id'] as String? ?? '',
      provider: provider,
      cwd: json['cwd'] as String? ?? '',
      name: json['name'] as String?,
      preview: json['preview'] as String? ?? '',
      updatedAt: (json['updatedAt'] as num?)?.toDouble() ?? 0,
      active: isActive,
    );
  }
}

class AskQuestionItem {
  final String question;
  final List<String> options;
  final bool isMultiSelect;

  const AskQuestionItem({
    required this.question,
    required this.options,
    required this.isMultiSelect,
  });

  static List<AskQuestionItem> parseList(dynamic raw) {
    dynamic list = raw;
    if (list is String) {
      try {
        list = jsonDecode(list);
      } catch (_) {
        return const [];
      }
    }
    if (list is! List) return const [];
    final out = <AskQuestionItem>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final q = entry['question']?.toString() ?? '';
      if (q.isEmpty) continue;
      final rawOpts = entry['options'] is List ? entry['options'] as List : const [];
      final opts = rawOpts.map((e) => e is Map ? (e['label']?.toString() ?? e.toString()) : e.toString()).toList();
      out.add(AskQuestionItem(
        question: q,
        options: opts,
        isMultiSelect: entry['is_multi_select'] == true,
      ));
    }
    return out;
  }
}

class ChatItem {
  final String id;
  final String type;
  final String provider;
  String text;
  String title;
  String status;
  bool failed;
  List<AskQuestionItem> questions;

  ChatItem({
    required this.id,
    required this.type,
    required this.provider,
    this.text = '',
    this.title = '',
    this.status = '',
    this.failed = false,
    this.questions = const [],
  });

  factory ChatItem.fromJson(String provider, Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final type = json['type']?.toString() ?? '';

    if (type == 'userMessage') {
      final content = json['content'] as List? ?? const [];
      final text = content
          .map((part) {
            if (part is Map) {
              if (part['text'] is String) return part['text'] as String;
              if (part['type'] == 'image') return '[图片]';
            }
            return '';
          })
          .where((s) => s.isNotEmpty)
          .join('\n');
      return ChatItem(id: id, type: type, provider: provider, text: text);
    }

    if (type == 'agentMessage') {
      return ChatItem(
        id: id,
        type: type,
        provider: provider,
        text: json['text']?.toString() ?? '',
      );
    }

    if (type == 'reasoning') {
      final parts = <String>[
        ...(json['summary'] as List? ?? const []).map((e) => e.toString()),
        ...(json['content'] as List? ?? const []).map((e) => e.toString()),
      ];
      return ChatItem(id: id, type: type, provider: provider, title: '思考过程', text: parts.join('\n'));
    }

    if (type == 'plan') {
      return ChatItem(id: id, type: type, provider: provider, title: '执行计划', text: json['text']?.toString() ?? '');
    }

    if (type == 'commandExecution') {
      final status = json['status']?.toString() ?? '';
      final cmd = json['command']?.toString() ?? '';
      final out = json['aggregatedOutput']?.toString() ?? '';
      return ChatItem(
        id: id,
        type: type,
        provider: provider,
        title: '命令 · ${_statusLabel(status)}',
        text: out.isNotEmpty ? '$cmd\n\n$out' : cmd,
        status: status,
        failed: status == 'failed',
      );
    }

    if (type == 'fileChange') {
      final status = json['status']?.toString() ?? '';
      final changes = (json['changes'] as List? ?? const [])
          .map((c) => c is Map ? '${c['type'] ?? '修改'}  ${c['path'] ?? ''}' : c.toString())
          .join('\n');
      return ChatItem(
        id: id,
        type: type,
        provider: provider,
        title: '文件修改 · ${_statusLabel(status)}',
        text: changes,
        status: status,
      );
    }

    if (type == 'antigravityTool') {
      final details = json['details'] as Map<String, dynamic>? ?? const {};
      final name = details['name']?.toString() ?? '';
      final title = details['title']?.toString() ?? name;
      final status = json['status']?.toString() ?? '';
      final rawInput = details['rawInput'];
      final isAsk = name == 'ask_question' || title == 'Run ask_question' || title == 'ask_question';
      final questions = isAsk && rawInput is Map ? AskQuestionItem.parseList(rawInput['questions']) : const <AskQuestionItem>[];
      return ChatItem(
        id: id,
        type: questions.isNotEmpty ? 'askQuestion' : type,
        provider: provider,
        title: '工具 · ${title.isNotEmpty ? title : 'Antigravity'} · ${_statusLabel(status)}',
        text: const JsonEncoder.withIndent('  ').convert(details),
        status: status,
        failed: status == 'failed',
        questions: questions,
      );
    }

    return ChatItem(
      id: id,
      type: type.isNotEmpty ? type : 'activity',
      provider: provider,
      title: type.isNotEmpty ? type : '活动',
      text: const JsonEncoder.withIndent('  ').convert(json),
    );
  }

  static String _statusLabel(String status) {
    switch (status) {
      case 'pending':
        return '等待中';
      case 'in_progress':
      case 'inProgress':
        return '进行中';
      case 'completed':
        return '完成';
      case 'failed':
        return '失败';
      case 'declined':
        return '已拒绝';
      case 'interrupted':
        return '已停止';
      default:
        return status.isEmpty ? '进行中' : status;
    }
  }
}

class ApprovalRequest {
  final String id;
  final String provider;
  final String method;
  final Map<String, dynamic> params;

  const ApprovalRequest({
    required this.id,
    required this.provider,
    required this.method,
    required this.params,
  });

  factory ApprovalRequest.fromJson(Map<String, dynamic> json) => ApprovalRequest(
        id: json['id']?.toString() ?? '',
        provider: json['provider']?.toString() ??
            (json['method'] == 'session/request_permission' ? 'antigravity' : 'codex'),
        method: json['method']?.toString() ?? '',
        params: (json['params'] as Map<String, dynamic>?) ?? const {},
      );
}
