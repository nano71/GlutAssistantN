import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:glutassistantn/common/campusNet.dart';
import 'package:glutassistantn/pages/campusNetAccounts.dart';

http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// 切换执行器（switchToCampusNetAccount）的三级回退测试。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetCredentials.resetForTest();
    CampusNetWifiBinder.bindOverride = () async => '测试环境不绑定';
  });

  Widget host(CampusNetClient Function({String? token}) factory, CampusNetAccount account) {
    return MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => switchToCampusNetAccount(context, account, clientFactory: factory),
              child: Text('go'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('第一级：账号有有效令牌 → 直达概览（不调用密码登录）', (tester) async {
    await CampusNetCredentials.save('A', 'pa', true);
    await CampusNetCredentials.writeTokenFor('A', 'VALID');
    CampusNetCredentials.resetForTest();
    var loginCalled = false;
    final factory = ({String? token}) => CampusNetClient(token: token, client: MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/local_login')) loginCalled = true;
          if (path.endsWith('/acct/get')) return jsonResponse({'code': 0, 'data': {'acct': 'A', 'name': 'A'}});
          if (path.endsWith('/online/list') || path.endsWith('/auth_log/list')) {
            return jsonResponse({'code': 0, 'data': {'list': <dynamic>[]}});
          }
          if (path.endsWith('/info/get')) return jsonResponse({'code': 0, 'data': <String, dynamic>{}});
          return jsonResponse({'code': 0, 'data': {}});
        }));
    final account = (await CampusNetCredentials.findAccount('A'))!;

    await tester.pumpWidget(host(factory, account));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.text('校园网'), findsOneWidget); // 概览页
    expect(loginCalled, isFalse);
  });

  testWidgets('第二级：令牌失效 + 有密码 → 自动登录并直达概览', (tester) async {
    await CampusNetCredentials.save('A', 'pa', true);
    await CampusNetCredentials.writeTokenFor('A', 'EXPIRED');
    CampusNetCredentials.resetForTest();
    var loginCalls = 0;
    final factory = ({String? token}) => CampusNetClient(token: token, client: MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/acct/get') && token == 'EXPIRED') {
            return jsonResponse({'code': 403, 'msg': 'error_unauthorized'});
          }
          if (path.endsWith('/load_login_env')) {
            return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
          }
          if (path.endsWith('/local_login')) {
            loginCalls++;
            return jsonResponse({'code': 0, 'data': {'token': 'FRESH', 'username': 'A'}});
          }
          if (path.endsWith('/acct/get')) return jsonResponse({'code': 0, 'data': {'acct': 'A', 'name': 'A'}});
          if (path.endsWith('/online/list') || path.endsWith('/auth_log/list')) {
            return jsonResponse({'code': 0, 'data': {'list': <dynamic>[]}});
          }
          if (path.endsWith('/info/get')) return jsonResponse({'code': 0, 'data': <String, dynamic>{}});
          return jsonResponse({'code': 0, 'data': {}});
        }));
    final account = (await CampusNetCredentials.findAccount('A'))!;

    await tester.pumpWidget(host(factory, account));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(loginCalls, 1);
    expect(await CampusNetCredentials.readToken(), 'FRESH'); // 新令牌写回该账号
    expect((await CampusNetCredentials.currentAccount())!.username, 'A');
    expect(find.text('校园网'), findsOneWidget);
  });

  testWidgets('第二级降级：需要验证码 → 跳登录页并预填账号（不清除数据）', (tester) async {
    await CampusNetCredentials.save('A', 'pa', true);
    CampusNetCredentials.resetForTest();
    final factory = ({String? token}) => CampusNetClient(token: token, client: MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/load_login_env')) {
            return jsonResponse({'code': 0, 'data': {'login_code': 1, 'login_nonce': 'n'}});
          }
          return http.Response.bytes(
            base64Decode(
                'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
            200,
            headers: {'content-type': 'image/png'},
          );
        }));
    final account = (await CampusNetCredentials.findAccount('A'))!;

    await tester.pumpWidget(host(factory, account));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.text('校园网登录'), findsOneWidget); // 登录页
    expect((await CampusNetCredentials.accounts()).length, 1); // 数据保留
    expect(await CampusNetCredentials.read(), isNotNull);
  });

  testWidgets('第三级：无密码账号 → 跳登录页并预填账号名，不自动提交', (tester) async {
    await CampusNetCredentials.save('B', 'pb', true);
    await CampusNetCredentials.save('A', '', false); // A 无密码（最后保存 → current）
    CampusNetCredentials.resetForTest();
    var loginCalled = false;
    final factory = ({String? token}) => CampusNetClient(token: token, client: MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/local_login')) loginCalled = true;
          if (path.endsWith('/load_login_env')) {
            return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
          }
          return jsonResponse({'code': 0, 'data': {}});
        }));
    final account = (await CampusNetCredentials.findAccount('A'))!;
    expect(account.hasPassword, isFalse);

    await tester.pumpWidget(host(factory, account));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.text('校园网登录'), findsOneWidget);
    expect(find.textContaining('A'), findsWidgets); // 账号名已预填
    expect(loginCalled, isFalse); // 未自动提交
  });
}
