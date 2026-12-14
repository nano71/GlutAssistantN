import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:glutassistantn/common/campusNet.dart';
import 'package:glutassistantn/pages/campusNetLogin.dart';

http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

class _HappyMock {
  final MockClient mock;
  final ValueNotifier<int> loginCalls;
  _HappyMock(this.mock, this.loginCalls);
}

/// 登录页模式隔离测试（方案 A 的核心断言）：
/// autoConnect 模式允许自动登录；manual 模式一律只填表不提交。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetCredentials.resetForTest();
    CampusNetWifiBinder.bindOverride = () async => '测试环境不绑定';
  });

  /// 一个"免验证码 + 登录必成功"的 mock，用于检测是否发生自动提交。
  _HappyMock happyMock() {
    final calls = ValueNotifier<int>(0);
    final mock = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/load_login_env')) {
        return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
      }
      if (path.endsWith('/local_login')) {
        calls.value++;
        return jsonResponse({'code': 0, 'data': {'token': 'T', 'username': 'u'}});
      }
      // 概览页依赖
      if (path.endsWith('/acct/get')) return jsonResponse({'code': 0, 'data': {'acct': 'u', 'name': 'u'}});
      if (path.endsWith('/online/list') || path.endsWith('/auth_log/list')) {
        return jsonResponse({'code': 0, 'data': {'list': <dynamic>[]}});
      }
      if (path.endsWith('/info/get')) return jsonResponse({'code': 0, 'data': <String, dynamic>{}});
      return jsonResponse({'code': 0, 'data': {}});
    });
    return _HappyMock(mock, calls);
  }

  Widget host(MockClient mock, {required CampusNetLoginMode mode, String? initialUsername}) =>
      MaterialApp(
        home: CampusNetLoginPage(
          clientBuilder: (token) => CampusNetClient(token: token, client: mock),
          mode: mode,
          initialUsername: initialUsername,
        ),
      );

  testWidgets('manual 模式：记住密码 + 免验证码 → 绝不自动提交（本次 bug 回归测试）', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    CampusNetCredentials.resetForTest();
    final m = happyMock();

    await tester.pumpWidget(host(m.mock, mode: CampusNetLoginMode.manual));
    await tester.pumpAndSettle();

    expect(m.loginCalls.value, 0); // 未自动提交
    expect(find.text('登录'), findsOneWidget); // 停留在表单
    expect(find.text('校园网'), findsNothing); // 未跳概览
  });

  testWidgets('manual 模式：有有效令牌也绝不直达概览', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    await CampusNetCredentials.writeTokenFor('2023000001', 'VALID');
    CampusNetCredentials.resetForTest();
    var overviewCalled = false;
    final mock = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/acct/get')) {
        overviewCalled = true;
        return jsonResponse({'code': 0, 'data': {'acct': 'u'}});
      }
      if (path.endsWith('/load_login_env')) {
        return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
      }
      return jsonResponse({'code': 0, 'data': {}});
    });

    await tester.pumpWidget(host(mock, mode: CampusNetLoginMode.manual));
    await tester.pumpAndSettle();

    expect(overviewCalled, isFalse); // 未访问概览接口
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('校园网'), findsNothing);
  });

  testWidgets('autoConnect 模式：保住自动登录（同样条件 → 自动提交并进概览）', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    CampusNetCredentials.resetForTest();
    final m = happyMock();

    await tester.pumpWidget(host(m.mock, mode: CampusNetLoginMode.autoConnect));
    await tester.pumpAndSettle();

    expect(m.loginCalls.value, 1); // 自动提交了
    expect(find.text('校园网'), findsOneWidget); // 已进概览
  });

  testWidgets('「登录新账号」：manual 模式 → 不预填当前账号（空白表单）', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true); // 有当前账号
    CampusNetCredentials.resetForTest();
    final m = happyMock();

    await tester.pumpWidget(host(m.mock, mode: CampusNetLoginMode.manual));
    await tester.pumpAndSettle();

    expect(m.loginCalls.value, 0);
    // 表单应为空：提示"请输入校园网账号与密码"，且不含已填入账号的提示。
    expect(find.text('请输入校园网账号与密码'), findsOneWidget);
    expect(find.textContaining('已填入账号'), findsNothing);
    expect(find.textContaining('已自动填入'), findsNothing);
  });

  testWidgets('initialUsername 隐含手动语义：即使 autoConnect 模式也只预填不提交', (tester) async {
    await CampusNetCredentials.save('A', 'pa', true);
    CampusNetCredentials.resetForTest();
    final m = happyMock();

    await tester.pumpWidget(host(m.mock, mode: CampusNetLoginMode.autoConnect, initialUsername: 'A'));
    await tester.pumpAndSettle();

    expect(m.loginCalls.value, 0); // 不提交
    expect(find.text('登录'), findsOneWidget);
    expect(find.text('校园网'), findsNothing);
  });
}
