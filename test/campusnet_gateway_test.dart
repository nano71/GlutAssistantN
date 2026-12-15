import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:glutassistantn/common/campusNet.dart';

http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

CampusNetGateway gatewayWith(MockClient mock) => CampusNetGateway(client: mock);

void main() {
  group('CampusNetGatewayCrypto（网关 pa_aes_encode）', () {
    // 测试向量来自网关 /assets/lib/crypto.js 的 pa_aes_encode：
    // AES-128-ECB / ZeroPadding / 输出 hex，密钥 Panabit@1024_key。
    test('AES-128-ECB ZeroPadding 加密结果与网关一致', () {
      expect(CampusNetGatewayCrypto.encode('5251988411'), '26487f8927b83eab9debf09083fa8ca2');
      expect(CampusNetGatewayCrypto.encode('x'), 'a32fface7bdec6af91f64fdff420cb0d');
      expect(CampusNetGatewayCrypto.encode('abc'), 'fa317283adddc780dbb6d808df1b52a4');
      expect(CampusNetGatewayCrypto.encode('0123456789abcdef'), '4df3ecca30e3dba54e58653e1cdf71d2');
    });

    test('空串不加密（返回空串）', () {
      expect(CampusNetGatewayCrypto.encode(''), '');
    });
  });

  group('CampusNetGateway.login', () {
    test('成功：code=0 返回 success 和用户名/IP', () async {
      Uri? captured;
      final gateway = gatewayWith(MockClient((req) async {
        captured = req.url;
        return jsonResponse({'code': 0, 'msg': '认证成功', 'data': {'auth_type': 'local', 'ip': '10.0.0.5', 'username': '5251988411'}});
      }));
      final result = await gateway.login(username: '5251988411', password: 'pw');
      expect(result.success, isTrue);
      expect(result.username, '5251988411');
      expect(result.ip, '10.0.0.5');
      // 请求走 GET query（与网关门户前端一致），账号密码是加密串。
      expect(captured!.path, '/api/public/auth/login');
      expect(captured!.queryParameters['username'], CampusNetGatewayCrypto.encode('5251988411'));
      expect(captured!.queryParameters['password'], CampusNetGatewayCrypto.encode('pw'));
      gateway.dispose();
    });

    test('失败：code=1 密码错误返回 success=false 和网关的 msg', () async {
      final gateway = gatewayWith(MockClient((req) async => jsonResponse({'code': 1, 'msg': '密码错误，请重新输入'})));
      final result = await gateway.login(username: 'u', password: 'bad');
      expect(result.success, isFalse);
      expect(result.message, '密码错误，请重新输入');
      gateway.dispose();
    });

    test('空参数带等号序列化（mac=），否则网关报 MAC 格式不正确', () async {
      Uri? captured;
      final gateway = gatewayWith(MockClient((req) async {
        captured = req.url;
        return jsonResponse({'code': 0, 'msg': '认证成功', 'data': {}});
      }));
      await gateway.login(username: 'u', password: 'p');
      final rawQuery = captured!.query;
      // 回归：Dart 的 Uri.replace(queryParameters:) 会把空值序列化成裸 `mac`（无 =），
      // 网关会把它当成「提供了 mac」并按格式校验 → 「MAC地址格式不正确」。
      expect(rawQuery.contains('&mac=&'), isTrue);
      expect(rawQuery.contains('&ip=&'), isTrue);
      expect(rawQuery.contains('&code=&'), isTrue);
      expect(rawQuery.contains('&domain='), isTrue);
      gateway.dispose();
    });

    test('显式传入 mac 原样送出（可用于指定设备 MAC）', () async {
      Uri? captured;
      final gateway = gatewayWith(MockClient((req) async {
        captured = req.url;
        return jsonResponse({'code': 0, 'msg': '认证成功', 'data': {}});
      }));
      await gateway.login(username: 'u', password: 'p', mac: '8a:03:03:19:35:ed');
      expect(captured!.queryParameters['mac'], '8a:03:03:19:35:ed');
      gateway.dispose();
    });

    test('非 200 抛出 CampusNetException', () async {
      final gateway = gatewayWith(MockClient((req) async => http.Response('err', 500)));
      await expectLater(gateway.login(username: 'u', password: 'p'), throwsA(isA<CampusNetException>()));
      gateway.dispose();
    });

    test('网络异常抛出 CampusNetException', () async {
      final gateway = gatewayWith(MockClient((req) async => throw http.ClientException('offline')));
      await expectLater(gateway.login(username: 'u', password: 'p'), throwsA(isA<CampusNetException>()));
      gateway.dispose();
    });
  });

  group('CampusNetGateway.fetchStatus', () {
    test('online=true 解析用户名/IP', () async {
      final gateway = gatewayWith(MockClient((req) async => jsonResponse({
            'code': 0,
            'data': {'online': true, 'username': '5251988411', 'ip': '192.168.89.186'}
          })));
      final status = await gateway.fetchStatus();
      expect(status.online, isTrue);
      expect(status.username, '5251988411');
      expect(status.ip, '192.168.89.186');
      gateway.dispose();
    });

    test('online=false（网关对未认证设备只返回 online:false）', () async {
      final gateway = gatewayWith(MockClient((req) async => jsonResponse({'code': 0, 'data': {'online': false}})));
      final status = await gateway.fetchStatus();
      expect(status.online, isFalse);
      gateway.dispose();
    });
  });
}
