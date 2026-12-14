import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:glutassistantn/common/campusNet.dart';

/// 探测判定矩阵：直接构造 MockClient 注入 CampusNetProbe.probe。
Future<CampusNetProbeResult> probeWith(Future<http.Response> Function() responder) async {
  final mock = MockClient((request) => responder());
  return CampusNetProbe.probe(client: mock);
}

http.Response jsonResponse(Object json, [int status = 200]) => http.Response.bytes(
      utf8.encode(jsonEncode(json)),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    CampusNetAutoConnect.resetForTest();
    CampusNetWifiBinder.resetForTest();
    // 单测环境不绑定真实网络（也未注册 MethodChannel）。
    CampusNetWifiBinder.bindOverride = () async => '测试环境不绑定';
    // 网关认证默认 stub 成功（避免测试连真实网关）。
    CampusNetAutoConnect.gatewayFactory = () => CampusNetGateway(
          client: MockClient((req) async => jsonResponse({'code': 0, 'msg': '认证成功', 'data': {}})),
        );
  });

  group('CampusNetProbe 判定', () {
    test('204 → 在线', () async {
      final r = await probeWith(() async => http.Response('', 204));
      expect(r, CampusNetProbeResult.online);
    });

    test('302 跳转到门户 → 离线', () async {
      final r = await probeWith(() async => http.Response('', 302, headers: {
            'location': 'http://rz.glutnn.cn/ucenter/?auth_type=local',
          }));
      expect(r, CampusNetProbeResult.offline);
    });

    test('302 跳转到其他站点 → 在线', () async {
      final r = await probeWith(() async => http.Response('', 302, headers: {
            'location': 'https://example.com/somewhere',
          }));
      expect(r, CampusNetProbeResult.online);
    });

    test('200 但正文是门户页面（透明代理）→ 离线', () async {
      final r = await probeWith(() async => http.Response.bytes(
            utf8.encode('<html><title>RAAS认证计费 - 校园网认证</title><script>location.href="rz.glutnn.cn"</script></html>'),
            200,
          ));
      expect(r, CampusNetProbeResult.offline);
    });

    test('200 正常页面 → 在线', () async {
      final r = await probeWith(() async => http.Response('<html>hello world</html>', 200));
      expect(r, CampusNetProbeResult.online);
    });

    test('网络异常 → 不确定', () async {
      final r = await probeWith(() async => throw http.ClientException('offline'));
      expect(r, CampusNetProbeResult.unknown);
    });

    test('意外状态码 → 不确定', () async {
      final r = await probeWith(() async => http.Response('err', 500));
      expect(r, CampusNetProbeResult.unknown);
    });
  });

  group('CampusNetAutoConnect 决策矩阵', () {
    CampusNetClient Function({String? token}) clientFor(MockClient mock) =>
        ({String? token}) => CampusNetClient(token: token, client: mock);

    test('探测在线 → alreadyOnline，不碰门户接口', () async {
      var portalCalled = false;
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.online;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        portalCalled = true;
        return jsonResponse({'code': 0, 'data': {}});
      }));
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.alreadyOnline);
      expect(portalCalled, isFalse);
    });

    test('探测不确定 → inconclusive，不登录', () async {
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.unknown;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        fail('不应请求门户');
      }));
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.inconclusive);
      expect(CampusNetAutoConnect.isCoolingDown, isFalse);
    });

    test('离线 + 开关关闭 → disabled', () async {
      await CampusNetCredentials.writeAutoConnect(false);
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.disabled);
    });

    test('离线 + 无凭据 → noCredentials', () async {
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.noCredentials);
    });

    test('离线 + 门户要验证码 → needCaptcha，不设冷却', () async {
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        if (req.url.path.endsWith('/load_login_env')) {
          return jsonResponse({'code': 0, 'data': {'login_code': 1, 'login_nonce': 'n'}});
        }
        fail('需验证码时不应提交登录');
      }));
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.needCaptcha);
      expect(CampusNetAutoConnect.isCoolingDown, isFalse);
    });

    test('离线 + 免验证码 + 登录成功 → connected，写入 token', () async {
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        if (req.url.path.endsWith('/load_login_env')) {
          return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
        }
        if (req.url.path.endsWith('/local_login')) {
          return jsonResponse({'code': 0, 'data': {'token': 'T-OK', 'username': 'u'}});
        }
        return jsonResponse({'code': 500, 'msg': 'unexpected'});
      }));
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.connected);
      expect(await CampusNetCredentials.readToken(), 'T-OK');
    });

    test('离线 + 登录失败 → failed，设置冷却；冷却期间 → coolingDown', () async {
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        if (req.url.path.endsWith('/load_login_env')) {
          return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
        }
        return jsonResponse({'code': 1, 'msg': '密码错误'});
      }));
      final first = await CampusNetAutoConnect.tryConnect();
      expect(first, CampusNetAutoConnectResult.failed);
      expect(CampusNetAutoConnect.isCoolingDown, isTrue);

      // 冷却中：即使仍离线也不应再调用门户。
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        fail('冷却期间不应请求门户');
      }));
      final second = await CampusNetAutoConnect.tryConnect();
      expect(second, CampusNetAutoConnectResult.coolingDown);
    });

    test('failed 后整轮丢弃 nonce：下次成功会重新 loadLoginEnv', () async {
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      var envCalls = 0;
      var loginCalls = 0;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        if (req.url.path.endsWith('/load_login_env')) {
          envCalls++;
          return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'nonce-$envCalls'}});
        }
        loginCalls++;
        // 首次失败、第二次成功。
        if (loginCalls == 1) return jsonResponse({'code': 1, 'msg': 'fail'});
        return jsonResponse({'code': 0, 'data': {'token': 'T2', 'username': 'u'}});
      }));

      final first = await CampusNetAutoConnect.tryConnect();
      expect(first, CampusNetAutoConnectResult.failed);
      // 模拟冷却结束（重置内部状态，但使用同一组 mock 计数）。
      CampusNetAutoConnect.resetForTest();
      final second = await CampusNetAutoConnect.tryConnect();
      expect(second, CampusNetAutoConnectResult.connected);
      // 两轮各拉一次 env（保证不使用旧 nonce）。
      expect(envCalls, 2);
      expect(loginCalls, 2);
    });

    test('forceLogin=true：探测在线也照常走 local_login 建立会话', () async {
      await CampusNetCredentials.save('u', 'p', true);
      var loginCalled = false;
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.online;
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        if (req.url.path.endsWith('/load_login_env')) {
          return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
        }
        if (req.url.path.endsWith('/local_login')) {
          loginCalled = true;
          return jsonResponse({'code': 0, 'data': {'token': 'T-FORCE', 'username': 'u'}});
        }
        return jsonResponse({'code': 500, 'msg': 'unexpected'});
      }));
      final r = await CampusNetAutoConnect.tryConnect(forceLogin: true, knownProbe: CampusNetProbeResult.online);
      expect(r, CampusNetAutoConnectResult.connected);
      expect(loginCalled, isTrue);
      expect(await CampusNetCredentials.readToken(), 'T-FORCE');
    });

    test('forceLogin=false（默认）：探测在线直接 alreadyOnline，不碰门户', () async {
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        fail('探测在线且非显式上线时不应请求门户');
      }));
      final r = await CampusNetAutoConnect.tryConnect(knownProbe: CampusNetProbeResult.online);
      expect(r, CampusNetAutoConnectResult.alreadyOnline);
    });

    test('forceLogin=true：探测未知也仍尝试登录', () async {
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.clientFactory = clientFor(MockClient((req) async {
        if (req.url.path.endsWith('/load_login_env')) {
          return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
        }
        return jsonResponse({'code': 0, 'data': {'token': 'T-UNKNOWN', 'username': 'u'}});
      }));
      final r = await CampusNetAutoConnect.tryConnect(forceLogin: true, knownProbe: CampusNetProbeResult.unknown);
      expect(r, CampusNetAutoConnectResult.connected);
    });
  });

  group('自动联网开关持久化', () {
    test('默认开启（未写入时读取为 true）', () async {
      expect(await CampusNetCredentials.readAutoConnect(), isTrue);
    });

    test('写入关闭后读取为 false，再写开为 true', () async {
      await CampusNetCredentials.writeAutoConnect(false);
      expect(await CampusNetCredentials.readAutoConnect(), isFalse);
      await CampusNetCredentials.writeAutoConnect(true);
      expect(await CampusNetCredentials.readAutoConnect(), isTrue);
    });
  });

  group('WiFi 网络绑定（上线请求不走移动网络）', () {
    test('tryConnect 期间绑定 WiFi，结束后解绑', () async {
      var binds = 0;
      var unbinds = 0;
      CampusNetWifiBinder.resetForTest();
      CampusNetWifiBinder.bindOverride = () async {
        binds++;
        return null;
      };
      CampusNetWifiBinder.unbindOverride = () async {
        unbinds++;
        return null;
      };
      await CampusNetCredentials.save('u', 'p', true);
      CampusNetAutoConnect.probe = () async => CampusNetProbeResult.offline;
      CampusNetAutoConnect.clientFactory = ({String? token}) => CampusNetClient(
            token: token,
            client: MockClient((req) async {
              if (req.url.path.endsWith('/load_login_env')) {
                return jsonResponse({'code': 0, 'data': {'login_code': 0, 'login_nonce': 'n'}});
              }
              return jsonResponse({'code': 0, 'data': {'token': 'T', 'username': 'u'}});
            }),
          );
      final r = await CampusNetAutoConnect.tryConnect();
      expect(r, CampusNetAutoConnectResult.connected);
      expect(binds, 1);
      expect(unbinds, 1);
      // 结束后引用计数归零，后续可再次正常绑定。
      binds = 0;
      unbinds = 0;
      await CampusNetAutoConnect.tryConnect(knownProbe: CampusNetProbeResult.online);
      expect(binds, 1);
      expect(unbinds, 1);
    });

    test('嵌套绑定引用计数：内层解绑不解除外层绑定', () async {
      var binds = 0;
      var unbinds = 0;
      CampusNetWifiBinder.resetForTest();
      CampusNetWifiBinder.bindOverride = () async {
        binds++;
        return null;
      };
      CampusNetWifiBinder.unbindOverride = () async {
        unbinds++;
        return null;
      };
      expect(await CampusNetWifiBinder.bindToWifi(), isNull);
      expect(await CampusNetWifiBinder.bindToWifi(), isNull); // 内层
      expect(binds, 1); // 只真正绑一次
      await CampusNetWifiBinder.unbindWifi(); // 内层解绑
      expect(unbinds, 0); // 外层还持有
      await CampusNetWifiBinder.unbindWifi(); // 外层解绑
      expect(unbinds, 1);
      // 多余的解绑不出错、不重复调用平台层。
      await CampusNetWifiBinder.unbindWifi();
      expect(unbinds, 1);
    });

    test('绑定失败（不在 WiFi）时仍执行动作且不解绑', () async {
      var unbinds = 0;
      CampusNetWifiBinder.resetForTest();
      CampusNetWifiBinder.bindOverride = () async => 'No WiFi network';
      CampusNetWifiBinder.unbindOverride = () async {
        unbinds++;
        return null;
      };
      final r = await CampusNetWifiBinder.runOnWifi(() async => 42);
      expect(r, 42);
      expect(unbinds, 0);
    });
  });
}
