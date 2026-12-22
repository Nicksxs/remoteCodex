import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/bridge_models.dart';
import 'threads_screen.dart';

class HostsScreen extends StatefulWidget {
  const HostsScreen({super.key});

  @override
  State<HostsScreen> createState() => _HostsScreenState();
}

class _HostsScreenState extends State<HostsScreen> {
  static const _storageKey = 'remote_codex_hosts_v1';
  List<HostProfile> _hosts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadHosts();
  }

  Future<void> _loadHosts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as List;
      _hosts = decoded
          .whereType<Map<String, dynamic>>()
          .map(HostProfile.fromJson)
          .toList();
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveHosts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(_hosts.map((h) => h.toJson()).toList()));
  }

  Future<void> _openHost(HostProfile host) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ThreadsScreen(host: host)),
    );
  }

  Future<void> _showAddHostDialog() async {
    final urlCtrl = TextEditingController();
    final nameCtrl = TextEditingController();
    final tokenCtrl = TextEditingController();
    String? error;

    final created = await showDialog<HostProfile>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('添加电脑主机'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '备注名称（可选）',
                    hintText: '例如：家里 MacBook (Headscale)',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlCtrl,
                  decoration: const InputDecoration(
                    labelText: '配对链接或主机地址',
                    hintText: 'http://100.64.x.x:4173/#token=...',
                  ),
                  keyboardType: TextInputType.url,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: tokenCtrl,
                  decoration: const InputDecoration(
                    labelText: '配对令牌（链接自带 #token 可留空）',
                  ),
                  obscureText: true,
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(error!, style: const TextStyle(color: Color(0xFFFF9185), fontSize: 12)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                final parsed = HostProfile.fromPairingUrl(urlCtrl.text, name: nameCtrl.text);
                if (parsed != null) {
                  Navigator.pop(ctx, parsed);
                  return;
                }
                final rawUrl = urlCtrl.text.trim();
                final rawToken = tokenCtrl.text.trim();
                final uri = Uri.tryParse(rawUrl);
                if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
                  setLocal(() => error = '请输入有效的 http:// 或 https:// 地址');
                  return;
                }
                if (rawToken.isEmpty) {
                  setLocal(() => error = '请粘贴包含 #token= 的完整配对链接，或填写配对令牌');
                  return;
                }
                Navigator.pop(
                  ctx,
                  HostProfile(
                    id: DateTime.now().microsecondsSinceEpoch.toString(),
                    name: nameCtrl.text.trim().isEmpty ? uri.host : nameCtrl.text.trim(),
                    baseUrl: rawUrl.endsWith('/') ? rawUrl.substring(0, rawUrl.length - 1) : rawUrl,
                    token: rawToken,
                  ),
                );
              },
              child: const Text('保存并连接'),
            ),
          ],
        ),
      ),
    );

    if (created != null) {
      setState(() => _hosts.insert(0, created));
      await _saveHosts();
      if (mounted) await _openHost(created);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Remote Codex')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddHostDialog,
        icon: const Icon(Icons.add),
        label: const Text('添加电脑'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _hosts.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.computer, size: 52, color: Color(0xFFC9F56F)),
                        const SizedBox(height: 16),
                        const Text('还没有添加电脑主机', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 8),
                        const Text(
                          '在 Mac 菜单栏点击“复制配对地址”，然后点右下角“添加电脑”粘贴即可永久保存，随时直连 Codex 与 Antigravity。',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Color(0xFF98A395), height: 1.5),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: _hosts.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final host = _hosts[index];
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.laptop_mac, color: Color(0xFFC9F56F)),
                        title: Text(host.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(host.baseUrl, style: const TextStyle(color: Color(0xFF98A395), fontSize: 12)),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, color: Color(0xFFFF9185)),
                          onPressed: () async {
                            setState(() => _hosts.removeAt(index));
                            await _saveHosts();
                          },
                        ),
                        onTap: () => _openHost(host),
                      ),
                    );
                  },
                ),
    );
  }
}
