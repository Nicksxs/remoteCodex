import 'package:flutter_test/flutter_test.dart';
import 'package:remote_codex_mobile/models/bridge_models.dart';

void main() {
  test('HostProfile.fromPairingUrl parses Headscale and Quick Tunnel URLs', () {
    final headscale = HostProfile.fromPairingUrl('http://100.64.0.8:4173/#token=secret-123', name: 'Mac');
    expect(headscale, isNotNull);
    expect(headscale!.name, 'Mac');
    expect(headscale.baseUrl, 'http://100.64.0.8:4173');
    expect(headscale.token, 'secret-123');

    final tunnel = HostProfile.fromPairingUrl('https://demo-abc.trycloudflare.com/#token=tok_456');
    expect(tunnel, isNotNull);
    expect(tunnel!.baseUrl, 'https://demo-abc.trycloudflare.com');
    expect(tunnel.token, 'tok_456');
  });

  test('AskQuestionItem.parseList handles both JSON strings and lists', () {
    const rawJson = '[{"question":"选哪一个？","options":["A","B"],"is_multi_select":false}]';
    final parsed = AskQuestionItem.parseList(rawJson);
    expect(parsed.length, 1);
    expect(parsed.first.question, '选哪一个？');
    expect(parsed.first.options, ['A', 'B']);
    expect(parsed.first.isMultiSelect, isFalse);
  });
}
