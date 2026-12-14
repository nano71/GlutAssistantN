import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:glutassistantn/common/campusNet.dart';
import 'package:glutassistantn/pages/campusNetLogin.dart';

/// 用固定响应构造一个可注入的客户端。
CampusNetClient Function(String?) builderFrom(MockClient mock) => (token) => CampusNetClient(token: token, client: mock);

/// 与生产一致：使用 material_ui 的 MaterialApp（项目对 Material 库做了独立封装）。
Widget app(CampusNetClient Function(String?) builder) => MaterialApp(
      home: CampusNetLoginPage(clientBuilder: builder),
    );

Widget appWithMode(CampusNetClient Function(String?) builder, CampusNetLoginMode mode) => MaterialApp(
      home: CampusNetLoginPage(clientBuilder: builder, mode: mode),
    );

/// 构造 JSON 响应：必须走 Response.bytes(utf8)，否则中文按 latin1 编码会抛错。
http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetWifiBinder.bindOverride = () async => '测试环境不绑定';
  });

  testWidgets('环境加载失败 → 显示重试卡片而非空白页', (tester) async {
    final mock = MockClient((request) async => jsonResponse({'code': 500, 'msg': '维护中'}));
    await tester.pumpWidget(app(builderFrom(mock)));
    await tester.pumpAndSettle();

    expect(find.text('无法连接校园网认证中心'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
    expect(find.text('校园网账号'), findsNothing);
  });

  testWidgets('环境加载成功 + 需验证码 → 渲染账号/密码/验证码字段', (tester) async {
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/load_login_env')) {
        return jsonResponse({
          'code': 0,
          'data': {'login_code': 1, 'login_nonce': 'n1', 'org_id': 0, 'org_list': [{'name': '默认', 'id': 0}]},
        });
      }
      // 返回一个合法的 1x1 PNG（否则 Image.memory 解码报错）。
      return http.Response.bytes(
        base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
        200,
        headers: {'content-type': 'image/png'},
      );
    });
    await tester.pumpWidget(app(builderFrom(mock)));
    await tester.pumpAndSettle();

    expect(find.text('校园网账号'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
    expect(find.text('请输入验证码'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);
    // 记住密码勾选框存在
    expect(find.byType(Checkbox), findsOneWidget);
  });

  testWidgets('空账号密码提交 → 提示不能为空，不发请求', (tester) async {
    var loginCalled = false;
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/local_login')) loginCalled = true;
      if (request.url.path.endsWith('/load_login_env')) {
        return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
      }
      return http.Response('', 200);
    });
    await tester.pumpWidget(app(builderFrom(mock)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(find.text('账号和密码不能为空'), findsOneWidget);
    expect(loginCalled, isFalse);
  });

  // ---------- 多账号选择（切换不再清除） ----------

  testWidgets('已存凭据 → 显示「已保存 N 个账号」与「选择账号」入口', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    CampusNetCredentials.resetForTest();
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/load_login_env')) {
        // 需要验证码可避免自动登录直接跳走，页面停留在表单。
        return jsonResponse({'code': 0, 'data': {'login_code': 1, 'login_nonce': 'n'}});
      }
      return http.Response.bytes(
        base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
        200,
        headers: {'content-type': 'image/png'},
      );
    });
    await tester.pumpWidget(app(builderFrom(mock)));
    await tester.pumpAndSettle();

    expect(find.text('已保存 1 个账号'), findsOneWidget);
    expect(find.text('选择账号'), findsOneWidget);
  });

  testWidgets('点「选择账号」→ 弹出账号列表（含当前标记与密码状态），切换不清除数据', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    await CampusNetCredentials.save('2023000002', '', false);
    CampusNetCredentials.resetForTest();
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/load_login_env')) {
        return jsonResponse({'code': 0, 'data': {'login_code': 1, 'login_nonce': 'n'}});
      }
      return http.Response.bytes(
        base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
        200,
        headers: {'content-type': 'image/png'},
      );
    });
    await tester.pumpWidget(app(builderFrom(mock)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('选择账号'));
    await tester.pumpAndSettle();

    // 选择器弹出：两个账号、当前标记、密码状态、删除入口。
    // （2023000002 同时出现在表单预填与选择器中，所以用 findsWidgets）
    expect(find.text('选择账号'), findsWidgets);
    expect(find.text('2023000001'), findsOneWidget);
    expect(find.text('2023000002'), findsWidgets);
    expect(find.text('当前'), findsOneWidget);
    expect(find.text('已保存密码'), findsOneWidget);
    expect(find.text('需输入密码'), findsOneWidget);
    expect(find.text('登录新账号'), findsOneWidget);

    // 选中有密码的账号 → 回填表单，凭据仍然保留（切换不再清除）。
    await tester.tap(find.text('2023000001'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已填入账号 2023000001'), findsOneWidget);
    expect((await CampusNetCredentials.accounts()).length, 2);
    expect(await CampusNetCredentials.read(), isNotNull);
  });

  testWidgets('自动登录在途时换号 → 在途结果被丢弃，不写 token 不跳转', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    CampusNetCredentials.resetForTest();
    // 登录请求挂起，模拟"自动登录在途"。
    final loginCompleter = Completer<http.Response>();
    var loginRequested = false;
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/load_login_env')) {
        return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
      }
      if (request.url.path.endsWith('/local_login')) {
        loginRequested = true;
        return loginCompleter.future;
      }
      return jsonResponse({'code': 0, 'data': {}});
    });
    await tester.pumpWidget(appWithMode(builderFrom(mock), CampusNetLoginMode.autoConnect));
    // 让 _init 走到 _autoLogin（登录请求挂起中）。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(loginRequested, isTrue);

    // 在途时打开选择器并选「登录新账号」（清空表单路径）。
    await tester.tap(find.text('选择账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录新账号'));
    await tester.pump(const Duration(milliseconds: 50));

    // 在途登录此时才返回成功——必须被 epoch 丢弃。
    loginCompleter.complete(jsonResponse({'code': 0, 'data': {'token': 'STALE', 'username': '2023000001'}}));
    await tester.pumpAndSettle();

    // token 未被写入、仍停留在登录页（未跳转到概览）。
    expect(await CampusNetCredentials.readToken(), '');
    expect(find.text('请输入校园网账号与密码'), findsOneWidget);
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('校园网'), findsNothing); // 概览页标题未出现
  });
}
