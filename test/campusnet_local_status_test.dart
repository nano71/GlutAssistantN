import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:glutassistantn/common/campusNet.dart';

http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

/// 「上线本机」状态判定器测试。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetCredentials.resetForTest();
    CampusNetAutoConnect.resetForTest();
    CampusNetWifiBinder.resetForTest();
    // 单测环境不绑定真实网络（也未注册 MethodChannel）。
    CampusNetWifiBinder.bindOverride = () async => '测试环境不绑定';
  });

  tearDown(() {
    // 恢复默认注入，避免影响其他测试文件
    CampusNetLocalStatusChecker.probe = () => CampusNetProbe.probe();
    CampusNetLocalStatusChecker.localIpProvider = () async => {};
    CampusNetLocalStatusChecker.clientFactory = ({String? token}) => CampusNetClient(token: token);
  });

  void stub(CampusNetProbeResult probe, {Set<String>? ips, MockClient? client}) {
    CampusNetLocalStatusChecker.probe = () async => probe;
    CampusNetLocalStatusChecker.localIpProvider = () async => ips ?? {};
    if (client != null) {
      CampusNetLocalStatusChecker.clientFactory = ({String? token}) => CampusNetClient(token: token, client: client);
    }
  }

  group('CampusNetLocalStatusChecker 判定矩阵', () {
    test('探测被劫持（offline）→ 已连校园网未上线', () async {
      stub(CampusNetProbeResult.offline);
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.campusUnverified);
    });

    test('探测未知 → unknown', () async {
      stub(CampusNetProbeResult.unknown);
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.unknown);
    });

    test('探测直通 + 本机 IP 命中在线列表 → 已上线', () async {
      await CampusNetCredentials.save('u', 'p', true);
      await CampusNetCredentials.writeToken('T');
      stub(CampusNetProbeResult.online, ips: {'10.2.3.4'}, client: MockClient((req) async {
        if (req.url.path.endsWith('/online/list')) {
          return jsonResponse({
            'code': 0,
            'data': {
              'list': [
                {'user_ip': '10.9.9.9', 'mac': 'aa'},
                {'user_ip': '10.2.3.4', 'mac': 'bb'},
              ]
            }
          });
        }
        return jsonResponse({'code': 0, 'data': {}});
      }));
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.online);
    });

    test('探测直通 + 本机 IP 未命中 → 未连接校园网', () async {
      await CampusNetCredentials.save('u', 'p', true);
      await CampusNetCredentials.writeToken('T');
      stub(CampusNetProbeResult.online, ips: {'10.2.3.4'}, client: MockClient((req) async {
        if (req.url.path.endsWith('/online/list')) {
          return jsonResponse({
            'code': 0,
            'data': {
              'list': [
                {'user_ip': '10.9.9.9'}
              ]
            }
          });
        }
        return jsonResponse({'code': 0, 'data': {}});
      }));
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.unconnected);
    });

    test('探测直通 + 无 token → 未连接校园网（无从确认在线列表）', () async {
      stub(CampusNetProbeResult.online, ips: {'10.2.3.4'});
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.unconnected);
    });

    test('探测直通 + 取不到本机 IP → unknown', () async {
      await CampusNetCredentials.save('u', 'p', true);
      await CampusNetCredentials.writeToken('T');
      stub(CampusNetProbeResult.online, ips: <String>{});
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.unknown);
    });

    test('在线列表查询失败 → unknown（不误判）', () async {
      await CampusNetCredentials.save('u', 'p', true);
      await CampusNetCredentials.writeToken('T');
      stub(CampusNetProbeResult.online, ips: {'10.2.3.4'}, client: MockClient((req) async {
        return jsonResponse({'code': 403, 'msg': 'expired'});
      }));
      expect(await CampusNetLocalStatusChecker.check(), CampusNetLocalStatus.unknown);
    });

    test('knownProbe 传入时不重复探测', () async {
      var probeCalls = 0;
      CampusNetLocalStatusChecker.probe = () async {
        probeCalls++;
        return CampusNetProbeResult.online;
      };
      stub(CampusNetProbeResult.offline);
      CampusNetLocalStatusChecker.probe = () async {
        probeCalls++;
        return CampusNetProbeResult.online;
      };
      await CampusNetLocalStatusChecker.check(knownProbe: CampusNetProbeResult.offline);
      expect(probeCalls, 0);
    });
  });

  group('tryConnect 参数扩展', () {
    test('ignoreCooldown=true 时冷却中仍尝试登录', () async {
      await CampusNetCredentials.save('u', 'p', true);
      // 先制造一次失败以进入冷却。
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      CampusNetAutoConnect.clientFactory = ({String? token}) => CampusNetClient(
            token: token,
            client: MockClient((req) async {
              if (req.url.path.endsWith('/load_login_env')) {
                return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
              }
              return jsonResponse({'code': 1, 'msg': 'bad'});
            }),
          );
      expect(await CampusNetAutoConnect.tryConnect(), CampusNetAutoConnectResult.failed);
      expect(CampusNetAutoConnect.isCoolingDown, isTrue);

      // 冷却中：默认调用被拒；ignoreCooldown=true 则继续尝试。
      var attempted = false;
      CampusNetAutoConnect.clientFactory = ({String? token}) => CampusNetClient(
            token: token,
            client: MockClient((req) async {
              attempted = true;
              if (req.url.path.endsWith('/load_login_env')) {
                return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
              }
              return jsonResponse({'code': 0, 'data': {'token': 'T', 'username': 'u'}});
            }),
          );
      expect(await CampusNetAutoConnect.tryConnect(), CampusNetAutoConnectResult.coolingDown);
      expect(attempted, isFalse);
      expect(await CampusNetAutoConnect.tryConnect(ignoreCooldown: true), CampusNetAutoConnectResult.connected);
      expect(attempted, isTrue);
    });

    test('knownProbe 传入时不重复探测', () async {
      await CampusNetCredentials.save('u', 'p', true);
      var probeCalls = 0;
      CampusNetAutoConnect.probe = () async {
        probeCalls++;
        return CampusNetProbeResult.online;
      };
      final r = await CampusNetAutoConnect.tryConnect(knownProbe: CampusNetProbeResult.offline);
      expect(probeCalls, 0);
      expect(r, isA<CampusNetAutoConnectResult>());
    });
  });
}
