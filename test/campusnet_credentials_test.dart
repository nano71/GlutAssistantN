import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glutassistantn/common/campusNet.dart';

/// 凭据存储层测试（多账号模型）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetCredentials.resetForTest();
  });

  group('基础兼容层语义', () {
    test('未保存时 read() 返回 null、currentAccount 为 null', () async {
      expect(await CampusNetCredentials.read(), isNull);
      expect(await CampusNetCredentials.currentAccount(), isNull);
      expect(await CampusNetCredentials.readToken(), '');
    });

    test('保存后可读回账号密码，并自动成为当前账号', () async {
      await CampusNetCredentials.save('2023000001', 'secret', true);
      final creds = await CampusNetCredentials.read();
      expect(creds, isNotNull);
      expect(creds![0], '2023000001');
      expect(creds[1], 'secret');
      expect((await CampusNetCredentials.currentAccount())!.username, '2023000001');
    });

    test('remember=false 时保留账号名、不保存密码', () async {
      await CampusNetCredentials.save('u1', 'p1', false);
      expect(await CampusNetCredentials.read(), isNull); // read=无密码→null
      final accounts = await CampusNetCredentials.accounts();
      expect(accounts.length, 1);
      expect(accounts.first.username, 'u1');
      expect(accounts.first.hasPassword, isFalse);
    });

    test('remember=false 的 save 不清除已存在的 token', () async {
      await CampusNetCredentials.save('u1', 'old', true);
      await CampusNetCredentials.writeToken('KEEP');
      await CampusNetCredentials.save('u1', 'new', false);
      expect(await CampusNetCredentials.readToken(), 'KEEP');
      expect(await CampusNetCredentials.read(), isNull);
    });

    test('clearToken 只清当前账号令牌，保留密码', () async {
      await CampusNetCredentials.save('u1', 'p1', true);
      await CampusNetCredentials.writeToken('T');
      expect(await CampusNetCredentials.readToken(), 'T');
      await CampusNetCredentials.clearToken();
      expect(await CampusNetCredentials.readToken(), '');
      expect(await CampusNetCredentials.read(), isNotNull);
    });

    test('clearAll 删除全部账号，但不动自动联网开关', () async {
      await CampusNetCredentials.writeAutoConnect(false);
      await CampusNetCredentials.save('u1', 'p1', true);
      await CampusNetCredentials.writeToken('T');
      await CampusNetCredentials.clearAll();
      expect(await CampusNetCredentials.read(), isNull);
      expect(await CampusNetCredentials.readToken(), '');
      expect(await CampusNetCredentials.accounts(), isEmpty);
      expect(await CampusNetCredentials.readAutoConnect(), isFalse);
    });
  });

  group('多账号与 current 指针', () {
    test('保存多个账号，current 为最近保存者', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await CampusNetCredentials.save('B', 'pb', true);
      expect((await CampusNetCredentials.currentAccount())!.username, 'B');
      final list = await CampusNetCredentials.accounts();
      expect(list.map((a) => a.username).toSet(), {'A', 'B'});
    });

    test('setCurrent 切换当前账号，令牌按账号隔离', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await CampusNetCredentials.writeTokenFor('A', 'TOKEN-A');
      await CampusNetCredentials.save('B', 'pb', true);
      await CampusNetCredentials.writeTokenFor('B', 'TOKEN-B');

      await CampusNetCredentials.setCurrent('A');
      expect(await CampusNetCredentials.readToken(), 'TOKEN-A');
      expect((await CampusNetCredentials.read())![0], 'A');

      await CampusNetCredentials.setCurrent('B');
      expect(await CampusNetCredentials.readToken(), 'TOKEN-B');
      expect((await CampusNetCredentials.read())![1], 'pb');
    });

    test('writeToken 只写当前账号，不会串到其他账号', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await CampusNetCredentials.save('B', 'pb', true); // B 为 current
      await CampusNetCredentials.writeToken('B-TOKEN');
      final a = await CampusNetCredentials.findAccount('A');
      final b = await CampusNetCredentials.findAccount('B');
      expect(a!.token, '');
      expect(b!.token, 'B-TOKEN');
    });

    test('accounts 按最近使用时间降序', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await Future.delayed(Duration(milliseconds: 5));
      await CampusNetCredentials.save('B', 'pb', true);
      await Future.delayed(Duration(milliseconds: 5));
      await CampusNetCredentials.setCurrent('A');
      final list = await CampusNetCredentials.accounts();
      expect(list.first.username, 'A');
    });
  });

  group('账号增删', () {
    test('removeAccount 删除指定账号，不影响其他账号', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await CampusNetCredentials.save('B', 'pb', true);
      await CampusNetCredentials.removeAccount('A');
      final list = await CampusNetCredentials.accounts();
      expect(list.map((a) => a.username), ['B']);
      expect((await CampusNetCredentials.currentAccount())!.username, 'B');
    });

    test('删除当前账号后 current 转移到剩余最近使用的账号', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await Future.delayed(Duration(milliseconds: 5));
      await CampusNetCredentials.save('B', 'pb', true); // B=current
      await CampusNetCredentials.removeAccount('B');
      expect((await CampusNetCredentials.currentAccount())!.username, 'A');
    });

    test('删除最后一个账号后 currentAccount 为 null', () async {
      await CampusNetCredentials.save('A', 'pa', true);
      await CampusNetCredentials.removeAccount('A');
      expect(await CampusNetCredentials.currentAccount(), isNull);
      expect(await CampusNetCredentials.readToken(), '');
    });

    test('重复保存同一账号不会产生重复条目，并更新密码记忆状态', () async {
      await CampusNetCredentials.save('A', 'old', true);
      await CampusNetCredentials.save('A', 'new', true);
      final list = await CampusNetCredentials.accounts();
      expect(list.length, 1);
      expect(list.first.password, 'new');
    });
  });

  group('旧单槽数据迁移', () {
    test('迁移四件套：旧数据完整迁入列表（账号/密码/令牌/当前指针）', () async {
      FlutterSecureStorage.setMockInitialValues({
        'campus_net_username': 'legacy-user',
        'campus_net_password': 'legacy-pass',
        'campus_net_token': 'LEGACY-TOKEN',
        'campus_net_saved_account': 'legacy-user',
      });
      CampusNetCredentials.resetForTest();

      final current = await CampusNetCredentials.currentAccount();
      expect(current, isNotNull);
      expect(current!.username, 'legacy-user');
      expect(current.password, 'legacy-pass');
      expect(current.token, 'LEGACY-TOKEN');
      expect(await CampusNetCredentials.readToken(), 'LEGACY-TOKEN');
      // 迁移幂等：再读一次结果一致，不重复添加。
      expect((await CampusNetCredentials.accounts()).length, 1);
    });

    test('已有新键时不触碰旧键', () async {
      FlutterSecureStorage.setMockInitialValues({
        'campus_net_accounts': '[{"u":"new-user","p":"np","t":"","ts":1}]',
        'campus_net_current': 'new-user',
        'campus_net_username': 'legacy-user',
      });
      CampusNetCredentials.resetForTest();
      final current = await CampusNetCredentials.currentAccount();
      expect(current!.username, 'new-user');
      expect((await CampusNetCredentials.accounts()).length, 1);
    });

    test('新键缺失且无旧账号时初始化为空列表', () async {
      expect(await CampusNetCredentials.accounts(), isEmpty);
      expect(await CampusNetCredentials.currentAccount(), isNull);
    });

    test('新键 JSON 损坏时降级读旧键，不丢数据', () async {
      FlutterSecureStorage.setMockInitialValues({
        'campus_net_accounts': '{{{bad json',
        'campus_net_username': 'legacy-user',
        'campus_net_password': 'legacy-pass',
        'campus_net_token': 'T',
      });
      CampusNetCredentials.resetForTest();
      final current = await CampusNetCredentials.currentAccount();
      expect(current, isNotNull);
      expect(current!.username, 'legacy-user');
      expect(current.password, 'legacy-pass');
    });
  });

  group('自动联网开关', () {
    test('默认开启，写入关闭后读取为 false', () async {
      expect(await CampusNetCredentials.readAutoConnect(), isTrue);
      await CampusNetCredentials.writeAutoConnect(false);
      expect(await CampusNetCredentials.readAutoConnect(), isFalse);
      await CampusNetCredentials.writeAutoConnect(true);
      expect(await CampusNetCredentials.readAutoConnect(), isTrue);
    });
  });
}
