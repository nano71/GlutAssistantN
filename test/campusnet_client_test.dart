import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:glutassistantn/common/campusNet.dart';

/// 构造一个返回指定状态码与 JSON 体的 MockClient。
/// 注意：http.Response(String) 默认按 latin1 编码，含中文的 JSON 必须走 Response.bytes(utf8)。
CampusNetClient clientWith({
  required int statusCode,
  Object? json,
  String? rawBody,
  Duration delay = Duration.zero,
  String? token,
}) {
  final mock = MockClient((request) async {
    if (delay > Duration.zero) await Future.delayed(delay);
    final body = rawBody ?? jsonEncode(json);
    return http.Response.bytes(
      utf8.encode(body),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
  return CampusNetClient(token: token, client: mock);
}

void main() {
  kickTests();
  group('loadLoginEnv', () {
    test('正常解析 login_nonce / 验证码开关 / 组织列表', () async {
      final client = clientWith(statusCode: 200, json: {
        'code': 0,
        'data': {
          'login_code': 1,
          'login_nonce': 'abc123',
          'org_select': true,
          'org_id': 0,
          'org_list': [
            {'name': '默认组织', 'id': 0},
            {'name': '第二组织', 'id': 5},
          ],
          'system_title': 'RAAS认证计费',
          'form': {'acct_label': '学号', 'pass_label': '密码'},
        },
      });
      final env = await client.loadLoginEnv();
      expect(env.loginNonce, 'abc123');
      expect(env.needCaptcha, isTrue);
      expect(env.needOrgSelect, isTrue);
      expect(env.orgList.length, 2);
      expect(env.acctLabel, '学号');
      client.dispose();
    });

    test('字段类型异常（org_id 为字符串、org_list 元素非 Map）不抛 TypeError', () async {
      final client = clientWith(statusCode: 200, json: {
        'code': 0,
        'data': {
          'login_code': '1',
          'org_id': '7',
          'org_list': [
            'not-a-map',
            {'name': 'ok', 'id': 1},
          ],
        },
      });
      final env = await client.loadLoginEnv();
      expect(env.needCaptcha, isFalse); // 字符串 "1" 不等于 int 1，视为关闭
      expect(env.orgId, 7);
      expect(env.orgList.length, 1);
      client.dispose();
    });

    test('业务 code != 0 抛出携带服务端 msg 的异常', () async {
      final client = clientWith(statusCode: 200, json: {'code': 500, 'msg': '系统维护中'});
      await expectLater(
        client.loadLoginEnv(),
        throwsA(isA<CampusNetException>().having((e) => e.message, 'message', '系统维护中')),
      );
      client.dispose();
    });

    test('非 JSON 响应抛出"无法识别"异常', () async {
      final client = clientWith(statusCode: 200, rawBody: '<html>oops</html>');
      await expectLater(
        client.loadLoginEnv(),
        throwsA(isA<CampusNetException>().having((e) => e.message, 'message', contains('无法识别'))),
      );
      client.dispose();
    });
  });

  group('认证过期判定', () {
    test('HTTP 403 → isAuthExpired', () async {
      final client = clientWith(statusCode: 403, json: {'code': 1, 'msg': 'forbidden'});
      await expectLater(
        client.fetchOverview(),
        throwsA(isA<CampusNetException>().having((e) => e.isAuthExpired, 'isAuthExpired', isTrue)),
      );
      client.dispose();
    });

    test('业务 code 403 → isAuthExpired', () async {
      final client = clientWith(statusCode: 200, json: {'code': 403, 'msg': 'expired'});
      await expectLater(
        client.fetchOnlineDevices(),
        throwsA(isA<CampusNetException>().having((e) => e.isAuthExpired, 'isAuthExpired', isTrue)),
      );
      client.dispose();
    });

    test('网络/服务器错误不被判定为过期（避免误清 token）', () async {
      final client = clientWith(statusCode: 500, json: {'code': 0});
      await expectLater(
        client.fetchAuthLogs(),
        throwsA(isA<CampusNetException>().having((e) => e.isAuthExpired, 'isAuthExpired', isFalse)),
      );
      client.dispose();
    });

    test('fetchOverview 中 info 接口的会话失效必须上抛', () async {
      // acct 成功、info 返回 403 → 整体应抛出 isAuthExpired
      final mock = MockClient((request) async {
        if (request.url.path.endsWith('/acct/get')) {
          return http.Response(jsonEncode({'code': 0, 'data': {'acct': 'u', 'name': 'n'}}), 200);
        }
        return http.Response('{}', 403);
      });
      final client = CampusNetClient(token: 't', client: mock);
      await expectLater(
        client.fetchOverview(),
        throwsA(isA<CampusNetException>().having((e) => e.isAuthExpired, 'isAuthExpired', isTrue)),
      );
      client.dispose();
    });

    test('fetchOverview 中 info 接口非会话错误则降级容忍', () async {
      final mock = MockClient((request) async {
        if (request.url.path.endsWith('/acct/get')) {
          return http.Response(jsonEncode({'code': 0, 'data': {'acct': 'u'}}), 200);
        }
        return http.Response('not json', 200);
      });
      final client = CampusNetClient(token: 't', client: mock);
      final overview = await client.fetchOverview();
      expect((overview['account'] as Map)['acct'], 'u');
      expect(overview['info'], isEmpty);
      client.dispose();
    });
  });

  group('login', () {
    test('成功返回 token 与用户名', () async {
      String? sentBody;
      final mock = MockClient((request) async {
        sentBody = request.body;
        return http.Response(jsonEncode({'code': 0, 'data': {'token': 'T0KEN', 'username': 'u1'}}), 200);
      });
      final client = CampusNetClient(client: mock);
      final result = await client.login(username: 'u1', password: 'p', loginCode: '1234', orgId: 0, loginNonce: 'n');
      expect(result.token, 'T0KEN');
      expect(result.username, 'u1');
      // 提交体里账号/密码都必须是 v2 加密串，绝不能出现明文
      expect(sentBody, isNotNull);
      expect(sentBody!.contains('username=v2%3A'), isTrue);
      expect(sentBody!.contains('password=v2%3A'), isTrue);
      expect(sentBody!.contains('password=p&'), isFalse);
      client.dispose();
    });

    test('成功响应缺 token → 抛出凭据错误', () async {
      final client = clientWith(statusCode: 200, json: {'code': 0, 'data': <String, dynamic>{}});
      await expectLater(
        client.login(username: 'u', password: 'p', loginCode: '', orgId: 0, loginNonce: 'n'),
        throwsA(isA<CampusNetException>()),
      );
      client.dispose();
    });
  });

  group('网络异常', () {
    test('MockClient 抛网络异常 → "网络错误"', () async {
      final mock = MockClient((request) async {
        throw http.ClientException('connection refused');
      });
      final client = CampusNetClient(client: mock);
      await expectLater(
        client.loadLoginEnv(),
        throwsA(isA<CampusNetException>().having((e) => e.message, 'message', '网络错误!')),
      );
      client.dispose();
    });
  });
}

/// 下线设备接口测试（追加）
void kickTests() {
  group('kickDevice', () {
    test('携带 session_id 调用 /online/kick 并返回 true', () async {
      Uri? captured;
      final mock = MockClient((request) async {
        captured = request.url;
        return http.Response.bytes(utf8.encode(jsonEncode({'code': 0, 'data': {}})), 200);
      });
      final client = CampusNetClient(token: 't', client: mock);
      final ok = await client.kickDevice('sess-123');
      expect(ok, isTrue);
      expect(captured!.path, '/api/ucenter/online/kick');
      expect(captured!.queryParameters['session_id'], 'sess-123');
      client.dispose();
    });

    test('空 session_id 直接抛异常且不发请求', () async {
      var called = false;
      final mock = MockClient((request) async {
        called = true;
        return http.Response('{}', 200);
      });
      final client = CampusNetClient(token: 't', client: mock);
      await expectLater(client.kickDevice(''), throwsA(isA<CampusNetException>()));
      expect(called, isFalse);
      client.dispose();
    });

    test('会话失效时抛 isAuthExpired（调用方据此清 token）', () async {
      final mock = MockClient((request) async =>
          http.Response.bytes(utf8.encode(jsonEncode({'code': 403, 'msg': 'error_unauthorized'})), 200));
      final client = CampusNetClient(token: 't', client: mock);
      await expectLater(
        client.kickDevice('sess-1'),
        throwsA(isA<CampusNetException>().having((e) => e.isAuthExpired, 'isAuthExpired', isTrue)),
      );
      client.dispose();
    });
  });
}
