import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:glutassistantn/common/campusNet.dart';
import 'package:glutassistantn/pages/campusNetOverview.dart';

http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// 概览页所需的全部接口假数据。
MockClient overviewMock() => MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/acct/get')) {
        return jsonResponse({'code': 0, 'data': {'acct': 'u1', 'name': '测试用户', 'enable': '1'}});
      }
      if (path.endsWith('/info/get')) {
        return jsonResponse({'code': 0, 'data': <String, dynamic>{}});
      }
      if (path.endsWith('/online/list') || path.endsWith('/auth_log/list')) {
        return jsonResponse({'code': 0, 'data': {'list': <dynamic>[]}});
      }
      return jsonResponse({'code': 0, 'data': {}});
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetWifiBinder.bindOverride = () async => '测试环境不绑定';
  });

  testWidgets('顶栏渲染「切换账号」入口', (tester) async {
    final mock = overviewMock();
    await tester.pumpWidget(MaterialApp(
      home: CampusNetOverviewPage(
        token: 't',
        account: 'u1',
        clientBuilder: (token) => CampusNetClient(token: token, client: mock),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('切换账号'), findsOneWidget);
    expect(find.text('校园网'), findsOneWidget);
  });

  testWidgets('点「切换账号」→ 弹出账号选择器（切换不清除已保存数据）', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true);
    CampusNetCredentials.resetForTest();
    final mock = overviewMock();
    await tester.pumpWidget(MaterialApp(
      home: CampusNetOverviewPage(
        token: 't',
        account: 'u1',
        clientBuilder: (token) => CampusNetClient(token: token, client: mock),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('切换账号'));
    await tester.pumpAndSettle();

    // 选择器出现：账号、密码状态、当前标记、登录新账号、删除入口。
    expect(find.text('选择账号'), findsOneWidget);
    expect(find.text('2023000001'), findsOneWidget);
    expect(find.text('已保存密码'), findsOneWidget);
    expect(find.text('当前'), findsOneWidget);
    expect(find.text('登录新账号'), findsOneWidget);
    // 选中该账号（有 token 时会尝试直达，测试环境 token='t' 会失败并回落到登录页）——
    // 这里只验证"切换不清除数据"：取消选择器即可。
    await tester.tapAt(Offset(20, 20)); // 点击遮罩关闭
    await tester.pumpAndSettle();
    expect((await CampusNetCredentials.accounts()).length, 1);
    expect(await CampusNetCredentials.read(), isNotNull);
  });

  testWidgets('选择器「登录新账号」→ 进入手动登录页且表单为空（bug 场景端到端）', (tester) async {
    await CampusNetCredentials.save('2023000001', 'pw', true); // 存在当前账号（原 bug 触发条件）
    await CampusNetCredentials.writeTokenFor('2023000001', 'OTHER-TOKEN');
    CampusNetCredentials.resetForTest();
    // 登录页需要一个含 login_env 的 mock（登录页有自己的 clientBuilder）。
    final mock = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/load_login_env')) {
        return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
      }
      if (path.endsWith('/acct/get')) return jsonResponse({'code': 0, 'data': {'acct': 'u1'}});
      if (path.endsWith('/online/list') || path.endsWith('/auth_log/list')) {
        return jsonResponse({'code': 0, 'data': {'list': <dynamic>[]}});
      }
      return jsonResponse({'code': 0, 'data': {}});
    });
    await tester.pumpWidget(MaterialApp(
      home: CampusNetOverviewPage(
        token: 't',
        account: 'u1',
        clientBuilder: (token) => CampusNetClient(token: token, client: mock),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('切换账号'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('登录新账号'));
    await tester.pumpAndSettle();

    // 已进入登录页，且表单为空白（未被当前账号预填，也未被自动登录弹走）。
    expect(find.text('校园网登录'), findsOneWidget);
    expect(find.text('请输入校园网账号与密码'), findsOneWidget);
    expect(find.textContaining('已填入账号'), findsNothing);
    expect(find.text('登录'), findsOneWidget);
  });
}
