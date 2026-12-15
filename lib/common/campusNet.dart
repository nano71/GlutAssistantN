import 'dart:async';
import 'dart:convert';
import 'dart:io' show InternetAddressType, NetworkInterface;
import 'dart:math';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/services.dart' show MethodChannel, PlatformException, MissingPluginException;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

/// 校园网认证中心（rz.glutnn.cn，RAAS 认证计费系统）客户端。
///
/// 协议要点（从门户前端 bundle 逆向确认，并用真实服务端校验过）：
/// - GET  /api/ucenter/public/load_login_env      拉取 login_nonce、是否需要验证码/组织
/// - GET  /api/ucenter/public/get_logincode       图形验证码（PNG，无会话 Cookie 绑定）
/// - POST /api/ucenter/public/local_login         form-urlencoded 登录
/// - GET  /api/ucenter/acct/get|info/get          账户概览（需 Authorization: <token>）
/// - GET  /api/ucenter/online/list                在线设备
/// - GET  /api/ucenter/auth_log/list              认证日志
///
/// 账号/密码必须提交为 v2 加密串：AES-128-CBC + 每次随机 IV + ZeroPadding，
/// 编码为 "v2:<iv hex>:<ciphertext hex>"。该加密只是门户协议的前端混淆、而非传输安全，
/// 所以本 App 的凭据只落在 Android Keystore 加密存储中，不进入任何日志或错误上报。
class CampusNetException implements Exception {
  final String message;

  /// 会话令牌已失效（HTTP 401/403 或业务 code 401/403）。
  /// 调用方据此前置决定是否清除已保存的 token；网络/服务器错误不应误清。
  final bool isAuthExpired;

  CampusNetException(this.message, {this.isAuthExpired = false});

  @override
  String toString() => message;
}

class CampusNetConfig {
  static const String host = 'rz.glutnn.cn';
  static const int timeoutSeconds = 12;

  /// 连通性探测端点：公共网络的标准 captive-portal 检测地址。
  /// 未认证时会被校园网网关劫持（3xx 跳认证页或返回门户页面），用于判断本机是否在线。
  static const String probeHost = 'connect.rom.miui.com';
  static const String probePath = '/generate_204';
  static const int probeTimeoutSeconds = 4;

  static Uri _uri(String path, [Map<String, String>? query]) => Uri.http(host, path, query);

  static Uri get probeUri => Uri.http(probeHost, probePath);
  static Uri get loginEnvUri => _uri('/api/ucenter/public/load_login_env');
  static Uri get captchaUri => _uri('/api/ucenter/public/get_logincode', {'ts': DateTime.now().millisecondsSinceEpoch.toString()});
  static Uri get localLoginUri => _uri('/api/ucenter/public/local_login');
  static Uri get infoUri => _uri('/api/ucenter/info/get');
  static Uri get acctUri => _uri('/api/ucenter/acct/get');
  static Uri get onlineListUri => _uri('/api/ucenter/online/list');
  static Uri get onlineKickUri => _uri('/api/ucenter/online/kick');
  static Uri get authLogListUri => _uri('/api/ucenter/auth_log/list');

  // ---- 网关认证（让本机真正进入在线设备列表的那一步） ----
  /// 网关认证门户（RAAS）的登录接口。与 ucenter 自助门户的 local_login 是两套系统：
  /// ucenter 登录只拿到账户 token（能看账户信息），网关认证才会为本机建立上网会话。
  static Uri get gatewayConfUri => _uri('/api/public/index/conf');
  static Uri get gatewayLoginUri => _uri('/api/public/auth/login');
  static Uri get gatewayInfoUri => _uri('/api/public/auth/info');
}

/// 登录环境：决定表单是否需要验证码输入框、组织下拉框。
class CampusNetLoginEnv {
  final String loginNonce;
  final bool needCaptcha;
  final bool needOrgSelect;
  final int orgId;
  final List<Map<String, dynamic>> orgList;
  final String systemTitle;
  final String acctLabel;
  final String passLabel;
  final String acctPlaceholder;
  final String passPlaceholder;

  CampusNetLoginEnv({
    required this.loginNonce,
    required this.needCaptcha,
    required this.needOrgSelect,
    required this.orgId,
    required this.orgList,
    required this.systemTitle,
    required this.acctLabel,
    required this.passLabel,
    required this.acctPlaceholder,
    required this.passPlaceholder,
  });
}

class CampusNetLoginResult {
  final String token;
  final String username;
  CampusNetLoginResult(this.token, this.username);
}

/// Panabit 门户的 v2 加密：AES-128-CBC / ZeroPadding / 随机 IV。
///
/// 与门户 CryptoJS 实现逐字节对齐的关键点：
/// - ZeroPadding 按 **UTF-8 字节数** 补 0x00 到 16 的倍数（CryptoJS 的 WordArray 是字节视图），
///   而不是按 Dart 字符数——含中文的密码必须按字节补，否则服务端解出的明文会带多余字节。
/// - 不依赖 encrypt 包某个版本的 padding 参数签名：统一用默认 PKCS7 加密，
///   再从密文尾部去掉 PKCS7 追加的整块（16 字节），CBC 下前 N 块密文与纯 ZeroPadding 完全一致。
class CampusNetCrypto {
  static const String _key = 'Panabit@1024_key';
  static const int _blockSize = 16;

  /// 仅使用 encrypt 包跨版本稳定的字符串重载 `Encrypter.encrypt(String)`。
  /// 注意：包内部对明文做 UTF-8 编码后再 PKCS7 填充，而门户要求 ZeroPadding，
  /// 所以这里先把明文按 UTF-8 字节数补足到 16 的倍数（'\u0000' 编码为单个 0x00 字节），
  /// 再借用 PKCS7 加密并剪掉其固定追加的尾块，得到与 CryptoJS ZeroPadding 一致的密文。
  static String encrypt(String plain) {
    final iv = _randomIv();
    final zeroPadded = _zeroPadUtf8(plain);
    final encrypter = enc.Encrypter(enc.AES(enc.Key.fromUtf8(_key), mode: enc.AESMode.cbc));
    final encrypted = encrypter.encrypt(zeroPadded, iv: enc.IV(iv));
    final padded = encrypted.bytes;
    final ct = Uint8List.sublistView(padded, 0, padded.length - _blockSize);
    return 'v2:${_hexEncode(iv)}:${_hexEncode(ct)}';
  }

  /// 按 UTF-8 字节数补 '\u0000'，使总字节数为 16 的倍数（已整除则原样返回）。
  static String _zeroPadUtf8(String s) {
    final byteLength = utf8.encode(s).length;
    final mod = byteLength % _blockSize;
    if (mod == 0) return s;
    return s + '\u0000' * (_blockSize - mod);
  }

  static Uint8List _randomIv() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(_blockSize, (_) => rng.nextInt(256)));
  }
}

String _hexEncode(Uint8List bytes) {
  final buffer = StringBuffer();
  for (final b in bytes) {
    buffer.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

// ---------- JSON 安全取值：服务端字段类型异常时不抛 TypeError ----------

String _asString(dynamic v) {
  if (v == null) return '';
  if (v is String) return v;
  return v.toString();
}

int _asInt(dynamic v) {
  if (v is num) return v.toInt();
  return int.tryParse(_asString(v)) ?? 0;
}

Map<String, dynamic> _asMap(dynamic v) {
  if (v is Map) return Map<String, dynamic>.from(v);
  return {};
}

List<Map<String, dynamic>> _asMapList(dynamic v) {
  if (v is! List) return [];
  final result = <Map<String, dynamic>>[];
  for (final item in v) {
    if (item is Map) result.add(Map<String, dynamic>.from(item));
  }
  return result;
}

/// 一个已保存的校园网账号。
/// [password] 为空表示"未记住密码"；[token] 为空表示"无有效门户会话"。
class CampusNetAccount {
  String username;
  String password;
  String token;
  int lastUsed;

  CampusNetAccount({required this.username, this.password = '', this.token = '', this.lastUsed = 0});

  bool get hasPassword => password.isNotEmpty;

  Map<String, dynamic> toJson() => {'u': username, 'p': password, 't': token, 'ts': lastUsed};

  factory CampusNetAccount.fromJson(Map<String, dynamic> json) => CampusNetAccount(
        username: _asString(json['u']),
        password: _asString(json['p']),
        token: _asString(json['t']),
        lastUsed: _asInt(json['ts']),
      );
}

/// 本地加密凭据存储（多账号）：所有账号、密码、令牌只存放在 Android Keystore 保护的空间中。
///
/// 存储结构（均可被 Keystore 加密）：
/// - [campus_net_accounts]：JSON 数组 `[{"u":账号,"p":密码或空,"t":令牌或空,"ts":最近使用}]`
/// - [campus_net_current]：当前账号名
/// - [campus_net_auto_connect]：自动联网开关（全局，与账号无关）
///
/// 兼容层：read()/save()/readToken()/writeToken()/clearToken() 均作用于「当前账号」，
/// 调用方无需感知多账号结构。旧版单槽键（campus_net_username/password/token/saved_account）
/// 在首次读取时被懒迁移进新结构，迁移失败时降级读旧键，绝不丢数据。
///
/// 容错设计：读写一律 try/catch。系统备份恢复或 Keystore 主密钥损坏时，
/// EncryptedSharedPreferences 可能抛 PlatformException；此时视为"未保存/未写入"，
/// 绝不让存储层异常打断登录页的 UI 状态机。
class CampusNetCredentials {
  static const _storage = FlutterSecureStorage(
    // resetOnError：检测到无法解密的旧数据时自动重置，避免备份恢复后永久抛异常。
    aOptions: AndroidOptions(encryptedSharedPreferences: true, resetOnError: true),
  );

  static const _accountsKey = 'campus_net_accounts';
  static const _currentKey = 'campus_net_current';
  static const _autoConnectKey = 'campus_net_auto_connect';

  // 旧版单槽键：只读，迁移成功后删除。
  static const _legacyUsernameKey = 'campus_net_username';
  static const _legacyPasswordKey = 'campus_net_password';
  static const _legacyTokenKey = 'campus_net_token';
  static const _legacySavedAccountKey = 'campus_net_saved_account';

  static bool _migrated = false;
  static Future<void>? _migrating;

  /// 仅供测试重置迁移状态（配合 FlutterSecureStorage.setMockInitialValues）。
  static void resetForTest() {
    _migrated = false;
    _migrating = null;
  }

  static int _now() => DateTime.now().millisecondsSinceEpoch;

  /// 懒迁移：新键存在则跳过；旧键存在则转入列表；任何失败保留旧键并降级读取。
  static Future<void> _ensureMigrated() {
    if (_migrated) return Future.value();
    return _migrating ??= _doMigrate().whenComplete(() => _migrating = null);
  }

  static Future<void> _doMigrate() async {
    String? existing;
    try {
      existing = await _storage.read(key: _accountsKey);
    } catch (_) {
      existing = null;
    }
    if (existing != null) {
      _migrated = true;
      return;
    }
    String username = '';
    String password = '';
    String token = '';
    try {
      username = await _storage.read(key: _legacyUsernameKey) ?? '';
      password = await _storage.read(key: _legacyPasswordKey) ?? '';
      token = await _storage.read(key: _legacyTokenKey) ?? '';
    } catch (_) {
      _migrated = true;
      return;
    }
    if (username.isEmpty) {
      await _writeAccountsRaw(const []);
      _migrated = true;
      return;
    }
    final account = CampusNetAccount(username: username, password: password, token: token, lastUsed: _now());
    final written = await _writeAccountsRaw([account]);
    if (!written) {
      // 写入失败：旧键原样保留，读取走降级路径。
      _migrated = true;
      return;
    }
    await _writeCurrentRaw(username);
    // 回读验证成功后，才允许删除旧键。
    final verify = await _loadAccounts();
    if (verify.any((a) => a.username == username)) {
      for (final key in [_legacyUsernameKey, _legacyPasswordKey, _legacyTokenKey, _legacySavedAccountKey]) {
        try {
          await _storage.delete(key: key);
        } catch (_) {}
      }
    }
    _migrated = true;
  }

  static Future<bool> _writeAccountsRaw(List<CampusNetAccount> accounts) async {
    try {
      await _storage.write(
        key: _accountsKey,
        value: jsonEncode(accounts.map((a) => a.toJson()).toList()),
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _writeCurrentRaw(String username) async {
    try {
      await _storage.write(key: _currentKey, value: username);
    } catch (_) {}
  }

  /// 读取账号列表；新键缺失/损坏时降级读旧单槽键。
  static Future<List<CampusNetAccount>> _loadAccounts() async {
    try {
      final raw = await _storage.read(key: _accountsKey);
      if (raw != null) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final list = <CampusNetAccount>[];
          for (final item in decoded) {
            if (item is Map) list.add(CampusNetAccount.fromJson(Map<String, dynamic>.from(item)));
          }
          return list;
        }
        return [];
      }
    } catch (_) {}
    // 降级：旧单槽键
    try {
      final username = await _storage.read(key: _legacyUsernameKey);
      if (username == null || username.isEmpty) return [];
      return [
        CampusNetAccount(
          username: username,
          password: await _storage.read(key: _legacyPasswordKey) ?? '',
          token: await _storage.read(key: _legacyTokenKey) ?? '',
          lastUsed: 0,
        ),
      ];
    } catch (_) {
      return [];
    }
  }

  static Future<String?> _loadCurrent() async {
    try {
      final v = await _storage.read(key: _currentKey);
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    try {
      final legacy = await _storage.read(key: _legacySavedAccountKey);
      if (legacy != null && legacy.isNotEmpty) return legacy;
    } catch (_) {}
    return null;
  }

  /// 全部已保存账号，按最近使用时间降序。
  static Future<List<CampusNetAccount>> accounts() async {
    await _ensureMigrated();
    final list = await _loadAccounts();
    list.sort((a, b) => b.lastUsed.compareTo(a.lastUsed));
    return list;
  }

  /// 当前账号；current 指针失效时回退到最近使用的账号。
  static Future<CampusNetAccount?> currentAccount() async {
    await _ensureMigrated();
    final list = await _loadAccounts();
    if (list.isEmpty) return null;
    final cur = await _loadCurrent();
    if (cur != null) {
      for (final a in list) {
        if (a.username == cur) return a;
      }
    }
    return list.reduce((a, b) => a.lastUsed >= b.lastUsed ? a : b);
  }

  static Future<CampusNetAccount?> findAccount(String username) async {
    final list = await accounts();
    for (final a in list) {
      if (a.username == username) return a;
    }
    return null;
  }

  /// 设置当前账号，并刷新其最近使用时间。
  static Future<void> setCurrent(String username) async {
    await _ensureMigrated();
    final list = await _loadAccounts();
    final idx = list.indexWhere((a) => a.username == username);
    if (idx >= 0) {
      list[idx].lastUsed = _now();
      await _writeAccountsRaw(list);
    }
    await _writeCurrentRaw(username);
  }

  /// 新增/更新账号。remember=false 时保留账号但清空其密码（令牌保留）。
  static Future<void> save(String username, String password, bool remember) async {
    await _ensureMigrated();
    final list = await _loadAccounts();
    final idx = list.indexWhere((a) => a.username == username);
    if (idx >= 0) {
      list[idx].password = remember ? password : '';
      list[idx].lastUsed = _now();
    } else {
      list.add(CampusNetAccount(
        username: username,
        password: remember ? password : '',
        lastUsed: _now(),
      ));
    }
    await _writeAccountsRaw(list);
    await _writeCurrentRaw(username);
  }

  /// 更新指定账号的令牌（令牌按账号隔离）。
  static Future<void> writeTokenFor(String username, String token) async {
    await _ensureMigrated();
    final list = await _loadAccounts();
    final idx = list.indexWhere((a) => a.username == username);
    if (idx < 0) return;
    list[idx].token = token;
    await _writeAccountsRaw(list);
  }

  /// 删除一个账号；若删的是当前账号，current 指针转移到剩余最近使用的账号。
  static Future<void> removeAccount(String username) async {
    await _ensureMigrated();
    final list = await _loadAccounts();
    list.removeWhere((a) => a.username == username);
    await _writeAccountsRaw(list);
    final cur = await _loadCurrent();
    if (cur == username) {
      if (list.isEmpty) {
        try {
          await _storage.delete(key: _currentKey);
        } catch (_) {}
      } else {
        final next = list.reduce((a, b) => a.lastUsed >= b.lastUsed ? a : b);
        await _writeCurrentRaw(next.username);
      }
    }
  }

  /// 兼容层：当前账号的 [账号, 密码]；未记住密码或未保存时返回 null。
  static Future<List<String>?> read() async {
    final account = await currentAccount();
    if (account == null || !account.hasPassword) return null;
    return [account.username, account.password];
  }

  /// 兼容层：清除当前账号的会话令牌，保留其余账号与密码（令牌过期时用）。
  static Future<void> clearToken() => writeToken('');

  /// 兼容层：删除全部账号（仅"删除所有账号"场景使用）。
  static Future<void> clearAll() async {
    try {
      await _storage.delete(key: _accountsKey);
    } catch (_) {}
    try {
      await _storage.delete(key: _currentKey);
    } catch (_) {}
  }

  /// 「自动联网」开关：默认开启；读取失败也按开启处理。
  static Future<bool> readAutoConnect() async {
    try {
      final v = await _storage.read(key: _autoConnectKey);
      return v != '0';
    } catch (_) {
      return true;
    }
  }

  static Future<void> writeAutoConnect(bool enabled) async {
    try {
      await _storage.write(key: _autoConnectKey, value: enabled ? '1' : '0');
    } catch (_) {}
  }

  /// 兼容层：当前账号的令牌；无当前账号或无令牌时返回空串。
  static Future<String> readToken() async {
    final account = await currentAccount();
    return account?.token ?? '';
  }

  /// 兼容层：写当前账号的令牌；无当前账号时忽略。
  static Future<void> writeToken(String token) async {
    final account = await currentAccount();
    if (account == null) return;
    await writeTokenFor(account.username, token);
  }
}

class CampusNetClient {
  final String? token;
  final http.Client _client;

  /// [client] 仅用于测试注入（如 MockClient），生产代码无需传入。
  CampusNetClient({this.token, http.Client? client}) : _client = client ?? http.Client();

  void dispose() => _client.close();

  Map<String, String> get _headers => {
        if (token != null && token!.isNotEmpty) 'Authorization': token!,
      };

  CampusNetException _authExpired() => CampusNetException('登录状态已失效,请重新登录!', isAuthExpired: true);

  Future<dynamic> _request(Future<http.Response> future, {bool jsonBody = true}) async {
    http.Response response;
    try {
      response = await future.timeout(Duration(seconds: CampusNetConfig.timeoutSeconds));
    } on TimeoutException {
      throw CampusNetException('校园网认证中心无响应!');
    } on Exception {
      throw CampusNetException('网络错误!');
    }
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw _authExpired();
    }
    if (response.statusCode != 200) {
      throw CampusNetException('服务器错误 (${response.statusCode})');
    }
    if (!jsonBody) return response;
    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw CampusNetException('服务器返回了无法识别的数据!');
    }
    if (decoded is! Map) {
      throw CampusNetException('服务器返回了无法识别的数据!');
    }
    final map = Map<String, dynamic>.from(decoded);
    final code = map['code'];
    if (code == 401 || code == 403) {
      throw _authExpired();
    }
    if (code != 0) {
      final msg = _asString(map['msg']);
      throw CampusNetException(msg.isEmpty ? '校园网认证中心返回未知错误!' : msg);
    }
    return map;
  }

  Future<CampusNetLoginEnv> loadLoginEnv() async {
    final decoded = await _request(_client.get(CampusNetConfig.loginEnvUri));
    final env = _asMap(decoded['data']);
    final form = _asMap(env['form']);
    return CampusNetLoginEnv(
      loginNonce: _asString(env['login_nonce']),
      needCaptcha: env['login_code'] == 1,
      needOrgSelect: env['org_select'] == true,
      orgId: _asInt(env['org_id']),
      orgList: _asMapList(env['org_list']),
      systemTitle: _asString(env['system_title']).isEmpty ? '校园网认证' : _asString(env['system_title']),
      acctLabel: _asString(form['acct_label']),
      passLabel: _asString(form['pass_label']),
      acctPlaceholder: _asString(form['acct_placeholder']),
      passPlaceholder: _asString(form['pass_placeholder']),
    );
  }

  /// 验证码是 PNG 字节流，无会话 Cookie；参数 ts 用于绕过浏览器缓存。
  Future<Uint8List> loadCaptcha() async {
    final response = await _request(
      _client.get(CampusNetConfig.captchaUri),
      jsonBody: false,
    ) as http.Response;
    if (response.bodyBytes.isEmpty) throw CampusNetException('验证码加载失败!');
    return response.bodyBytes;
  }

  Future<CampusNetLoginResult> login({
    required String username,
    required String password,
    required String loginCode,
    required int orgId,
    required String loginNonce,
  }) async {
    // 注意：加密串含 '+'，form 编码必须按 query 规则转义，否则服务端解密失败。
    String field(String k, String v) => '${Uri.encodeQueryComponent(k)}=${Uri.encodeQueryComponent(v)}';
    final body = [
      field('username', CampusNetCrypto.encrypt(username)),
      field('password', CampusNetCrypto.encrypt(password)),
      field('login_code', loginCode),
      field('org_id', orgId.toString()),
      field('login_nonce', loginNonce),
    ].join('&');
    final decoded = await _request(_client.post(
      CampusNetConfig.localLoginUri,
      headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      body: body,
    ));
    final data = _asMap(decoded['data']);
    final token = data['token'];
    if (token is! String || token.isEmpty) {
      throw CampusNetException('登录失败,凭据可能不正确!');
    }
    final name = _asString(data['username']);
    return CampusNetLoginResult(token, name.isEmpty ? username : name);
  }

  /// 账户资料与在线统计：{account: {acct, gname, name, enable, ...}, info: {...}}
  Future<Map<String, dynamic>> fetchOverview() async {
    final acct = await _request(_client.get(CampusNetConfig.acctUri, headers: _headers));
    Map<String, dynamic> info = {};
    try {
      final decoded = await _request(_client.get(CampusNetConfig.infoUri, headers: _headers));
      info = _asMap(decoded['data']);
    } on CampusNetException catch (e) {
      // 会话失效必须上抛；其余（部分部署未开放 info）降级容忍。
      if (e.isAuthExpired) rethrow;
    }
    return {
      'account': _asMap(acct['data']),
      'info': info,
    };
  }

  /// 在线设备列表：/online/list 返回 {data: {list: [...], total: n}}。
  Future<List<Map<String, dynamic>>> fetchOnlineDevices() async {
    final decoded = await _request(_client.get(
      CampusNetConfig.onlineListUri,
      headers: _headers,
    ));
    return _asMapList(_asMap(decoded['data'])['list']);
  }

  /// 认证日志：/auth_log/list 返回 {data: {list: [...], total: n}}。
  /// 接口参数原样透传（page/limit），不做 days 过滤——与门户前端一致。
  Future<List<Map<String, dynamic>>> fetchAuthLogs({int limit = 20}) async {
    final uri = CampusNetConfig.authLogListUri.replace(queryParameters: {
      'page': '1',
      'limit': limit.toString(),
    });
    final decoded = await _request(_client.get(uri, headers: _headers));
    return _asMapList(_asMap(decoded['data'])['list']);
  }

  /// 强制下线一台在线设备：GET /online/kick?session_id=...（与门户前端一致）。
  /// 成功返回 true；会话失效会抛 isAuthExpired 异常。
  Future<bool> kickDevice(String sessionId) async {
    if (sessionId.isEmpty) throw CampusNetException('缺少会话标识,无法下线!');
    final uri = CampusNetConfig.onlineKickUri.replace(queryParameters: {'session_id': sessionId});
    await _request(_client.get(uri, headers: _headers));
    return true;
  }
}

// ---------- 网关认证门户（RAAS 认证系统）：真正的「上线」步骤 ----------

/// 网关认证门户（rz.glutnn.cn 根路径的 RAAS 认证系统）客户端。
///
/// 与 [CampusNetClient]（ucenter 自助服务门户）是两套系统：
/// - ucenter 的 local_login 只是「登录自助中心」，返回 token 用于看账户/在线设备列表；
/// - **真正的上线（让本机进入在线设备列表、能上网）是网关认证**：
///   GET /api/public/auth/login 提交 AES-128-ECB + ZeroPadding + hex 编码的账号密码，
///   网关按请求来源 IP 为本机建立上网会话。
///
/// 网关 JS 的 pa_aes_encode（/assets/lib/crypto.js）与 ucenter 的 v2 加密不同：
/// - 同一密钥 `Panabit@1024_key`；
/// - 但模式是 ECB、无 IV、ZeroPadding，输出纯 hex（无 "v2:" 前缀）。
class CampusNetGatewayCrypto {
  static const String _key = 'Panabit@1024_key';
  static const int _blockSize = 16;

  /// pa_aes_encode：AES-128-ECB / ZeroPadding / 输出 hex。
  static String encode(String plain) {
    final padded = _zeroPadUtf8(plain);
    if (padded.isEmpty) return '';
    // padding: null 关闭包内置的 PKCS7，输入需已是 16 字节整数倍。
    final encrypter = enc.Encrypter(enc.AES(enc.Key.fromUtf8(_key), mode: enc.AESMode.ecb, padding: null));
    final encrypted = encrypter.encrypt(padded);
    return _hexEncode(Uint8List.fromList(encrypted.bytes));
  }

  static String _zeroPadUtf8(String s) {
    final byteLength = utf8.encode(s).length;
    final mod = byteLength % _blockSize;
    if (mod == 0) return s;
    return s + '\u0000' * (_blockSize - mod);
  }
}

/// 网关认证结果。
class CampusNetGatewayLoginResult {
  /// 网关返回的 code（0=成功；1=失败/密码错误；4=被锁定等）。
  final int code;
  final String message;
  final String username;
  final String ip;

  const CampusNetGatewayLoginResult({
    required this.code,
    required this.message,
    this.username = '',
    this.ip = '',
  });

  bool get success => code == 0;
}

/// 网关当前会话状态（/api/public/auth/info，按请求来源 IP 判定）。
class CampusNetGatewayStatus {
  final bool online;
  final String username;
  final String ip;

  const CampusNetGatewayStatus({required this.online, this.username = '', this.ip = ''});
}

class CampusNetGateway {
  final http.Client _client;

  /// [client] 仅用于测试注入（如 MockClient），生产代码无需传入。
  CampusNetGateway({http.Client? client}) : _client = client ?? http.Client();

  void dispose() => _client.close();

  Map<String, dynamic> _decode(http.Response response) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw CampusNetException('网关返回了无法识别的数据!');
    }
    if (decoded is! Map) throw CampusNetException('网关返回了无法识别的数据!');
    return Map<String, dynamic>.from(decoded);
  }

  /// 网关认证（上线）：GET /api/public/auth/login（与门户前端一致，参数走 query）。
  ///
  /// 注意：不能用 Uri.replace(queryParameters:)，Dart 会把空值序列化成不带 `=` 的
  /// 裸参数（`...&mac&...`），网关据此认为「提供了 mac」并校验其格式 → 报
  /// 「MAC地址格式不正确」。门户前端发的是 `mac=`（空值），网关视为未提供跳过。
  Future<CampusNetGatewayLoginResult> login({
    required String username,
    required String password,
    String code = '',
    String ip = '',
    String mac = '',
    String domain = '',
  }) async {
    String part(String k, String v) => '$k=${Uri.encodeQueryComponent(v)}';
    final query = [
      part('username', CampusNetGatewayCrypto.encode(username)),
      part('password', CampusNetGatewayCrypto.encode(password)),
      part('code', code),
      part('ip', ip),
      part('mac', mac),
      part('domain', domain),
    ].join('&');
    final uri = Uri.parse('${CampusNetConfig.gatewayLoginUri}?$query');
    http.Response response;
    try {
      response = await _client.get(uri).timeout(Duration(seconds: CampusNetConfig.timeoutSeconds));
    } on TimeoutException {
      throw CampusNetException('校园网网关无响应!');
    } on Exception {
      throw CampusNetException('网络错误!');
    }
    if (response.statusCode != 200) {
      throw CampusNetException('网关返回错误 (${response.statusCode})');
    }
    final map = _decode(response);
    final data = _asMap(map['data']);
    return CampusNetGatewayLoginResult(
      code: _asInt(map['code']),
      message: _asString(map['msg']),
      username: _asString(data['username']),
      ip: _asString(data['ip']),
    );
  }

  /// 网关当前是否已为「本机」（请求源 IP）建立会话。
  Future<CampusNetGatewayStatus> fetchStatus() async {
    http.Response response;
    try {
      response = await _client.get(CampusNetConfig.gatewayInfoUri).timeout(Duration(seconds: CampusNetConfig.timeoutSeconds));
    } on TimeoutException {
      throw CampusNetException('校园网网关无响应!');
    } on Exception {
      throw CampusNetException('网络错误!');
    }
    if (response.statusCode != 200) {
      throw CampusNetException('网关返回错误 (${response.statusCode})');
    }
    final map = _decode(response);
    final data = _asMap(map['data']);
    return CampusNetGatewayStatus(
      online: data['online'] == true,
      username: _asString(data['username']),
      ip: _asString(data['ip']),
    );
  }
}

// ---------- 主动联网（A″）：连通性探测 + 自动登录 ----------

/// 本机联网探测结果。
enum CampusNetProbeResult {
  /// 能正常访问外网（204 或正常 200 页面）。
  online,

  /// 被校园网网关劫持到认证页（3xx 跳门户，或返回门户页面）。
  offline,

  /// 网络异常/超时/无法判断——此状态绝不触发自动登录。
  unknown,
}

/// 无 token 的轻量连通性探测：判断"这台设备现在能不能上网"。
/// 判定依据是公共 captive-portal 检测端点（generate_204）的响应形态。
class CampusNetProbe {
  /// 门户页面特征：认证页标题或门户主机名出现在响应正文时视为被劫持。
  static const List<String> _portalMarkers = ['rz.glutnn.cn', 'RAAS', '校园网认证'];

  /// [client] 仅供测试注入。
  static Future<CampusNetProbeResult> probe({http.Client? client}) async {
    final c = client ?? http.Client();
    // 探测也走 WiFi 网卡：未认证 WiFi 上系统会把流量切到移动网络，
    // 用默认路由探测会得到"在线"（4G 确实通）而误判为已连校园网。
    final bindError = client == null ? await CampusNetWifiBinder.bindToWifi() : null;
    try {
      final response = await c
          .get(CampusNetConfig.probeUri)
          .timeout(Duration(seconds: CampusNetConfig.probeTimeoutSeconds));
      // 标准 captive portal 检测端点：在线时返回 204 无正文。
      if (response.statusCode == 204) return CampusNetProbeResult.online;
      // 被劫持：网关用 3xx 把请求重定向到认证页。
      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = (response.headers['location'] ?? '').toLowerCase();
        if (location.contains('rz.glutnn.cn') || location.contains('login') || location.isEmpty) {
          return CampusNetProbeResult.offline;
        }
        // 跳转到其他外网站点：按在线处理（正常网络也可能有 3xx）。
        return CampusNetProbeResult.online;
      }
      if (response.statusCode == 200) {
        // 透明代理场景：返回 200 但正文是门户页面。
        final body = _decodeBody(response);
        for (final marker in _portalMarkers) {
          if (body.contains(marker)) return CampusNetProbeResult.offline;
        }
        return CampusNetProbeResult.online;
      }
      return CampusNetProbeResult.unknown;
    } catch (_) {
      return CampusNetProbeResult.unknown;
    } finally {
      if (bindError == null && client == null) {
        await CampusNetWifiBinder.unbindWifi();
      }
      if (client == null) c.close();
    }
  }

  static String _decodeBody(http.Response response) {
    try {
      return utf8.decode(response.bodyBytes, allowMalformed: true);
    } catch (_) {
      return '';
    }
  }
}

/// 自动联网结果。调用方（layout/home）据此更新卡片状态与提示。
enum CampusNetAutoConnectResult {
  /// 探测判定已在线，未做任何门户请求。
  alreadyOnline,

  /// 自动登录成功。
  connected,

  /// 本次探测无法判断（网络异常等），未尝试登录。
  inconclusive,

  /// 未开启自动联网开关。
  disabled,

  /// 未保存账号密码。
  noCredentials,

  /// 门户当前要求验证码，需用户手动完成。
  needCaptcha,

  /// 登录失败后的冷却期内，本次不重试。
  coolingDown,

  /// 登录失败（凭据错误/网络错误等）。
  failed,
}

/// 打开 App / 回前台时静默完成的"主动联网"。
///
/// 顺序（与用户真实网络行为对齐：只有主动下线才需要重新认证）：
/// 1. 轻量连通性探测：在线直接结束，不碰门户任何接口；
/// 2. 离线才用 Keystore 中记住的账号密码登录；
/// 3. 探测"不确定"时绝不登录（避免误判重复登录）；
/// 4. 冷却只作用于"登录失败"（默认 10 分钟），探测本身不节流。
/// nonce 为门户一次性校验值：任何失败都整轮丢弃，下轮重新 loadLoginEnv 获取。
class CampusNetAutoConnect {
  static const Duration _failureCooldown = Duration(minutes: 10);

  /// 登录失败冷却截止时间；null 表示无冷却（冷启动时为 null，保证启动即尝试）。
  static DateTime? _cooldownUntil;
  static bool _running = false;

  /// 仅供测试重置内部状态。
  static void resetForTest() {
    _cooldownUntil = null;
    _running = false;
    _lastGatewayError = null;
  }

  /// 最近一次网关认证的错误（null 表示成功或未尝试）。
  static String? _lastGatewayError;
  static String? get lastGatewayError => _lastGatewayError;

  static bool get isCoolingDown {
    final until = _cooldownUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  /// 连通性探测封装（测试可注入）。
  static Future<CampusNetProbeResult> Function() probe = () => CampusNetProbe.probe();

  /// 客户端工厂（测试可注入）。
  static CampusNetClient Function({String? token}) clientFactory =
      ({String? token}) => CampusNetClient(token: token);

  /// 网关认证客户端工厂（测试可注入）。
  static CampusNetGateway Function() gatewayFactory = () => CampusNetGateway();

  /// 网关认证（真正的上线步骤）：用同一组账号密码调网关 auth/login。
  /// 成功返回 null；失败返回错误信息。
  static Future<String?> _gatewayLogin(String username, String password) async {
    final gateway = gatewayFactory();
    try {
      final result = await gateway.login(username: username, password: password);
      if (result.success) return null;
      return result.message.isNotEmpty ? result.message : '网关认证失败';
    } on CampusNetException catch (e) {
      return e.message;
    } catch (_) {
      return '网关认证异常';
    } finally {
      gateway.dispose();
    }
  }

  /// [ignoreCooldown]：用户显式点击「上线本机」时传 true——主动动作不受
  /// 后台自动联网失败冷却的限制；后台静默调用保持 false。
  /// [knownProbe]：调用方已探测过则传入，避免重复探测（省一次最长 4s 的等待）。
  /// [forceLogin]：用户显式「上线本机」时传 true——即使探测判定在线
  /// （网关放行探测但本机不在在线列表）也照常走本机 local_login 建立会话。
  static Future<CampusNetAutoConnectResult> tryConnect({
    bool ignoreCooldown = false,
    CampusNetProbeResult? knownProbe,
    bool forceLogin = false,
  }) async {
    if (_running) return CampusNetAutoConnectResult.inconclusive;
    _running = true;
    // 整个上线流程（含探测与 local_login）绑定到 WiFi 网卡：
    // 未认证 WiFi 上系统会把流量切到移动网络，那样 local_login 不从本机校园网链路发出，
    // 网关不会为本机建立会话（在线设备列表里看不到本机）。
    final bindError = await CampusNetWifiBinder.bindToWifi();
    try {
      // 1) 探测：在线直接结束（不发任何门户请求）；显式上线动作除外。
      final probeResult = knownProbe ?? await probe();
      if (probeResult == CampusNetProbeResult.online && !forceLogin) {
        return CampusNetAutoConnectResult.alreadyOnline;
      }
      if (probeResult == CampusNetProbeResult.unknown && !forceLogin) {
        return CampusNetAutoConnectResult.inconclusive;
      }

      // 2) 离线：检查开关、凭据与冷却。
      if (!await CampusNetCredentials.readAutoConnect()) {
        return CampusNetAutoConnectResult.disabled;
      }
      final credentials = await CampusNetCredentials.read();
      if (credentials == null) {
        return CampusNetAutoConnectResult.noCredentials;
      }
      if (!ignoreCooldown && isCoolingDown) {
        return CampusNetAutoConnectResult.coolingDown;
      }

      final client = clientFactory();
      try {
        // 3) 拉取一次性 nonce 与验证码开关。
        final env = await client.loadLoginEnv();
        if (env.needCaptcha) {
          // 不提交、不消耗 nonce、不计入冷却。
          return CampusNetAutoConnectResult.needCaptcha;
        }
        // 4) 免验证码直接登录；nonce 一次性，失败整轮放弃。
        final result = await client.login(
          username: credentials[0],
          password: credentials[1],
          loginCode: '',
          orgId: env.orgId,
          loginNonce: env.loginNonce,
        );
        await CampusNetCredentials.writeToken(result.token);
        _cooldownUntil = null;
        // 5) 网关认证（真正的上线步骤）：ucenter 登录只拿到 token，
        //    需要再用同一组账号密码调网关 auth/login，网关才会给本机建立上网会话。
        final gatewayError = await _gatewayLogin(credentials[0], credentials[1]);
        _lastGatewayError = gatewayError;
        return CampusNetAutoConnectResult.connected;
      } on CampusNetException {
        _cooldownUntil = DateTime.now().add(_failureCooldown);
        return CampusNetAutoConnectResult.failed;
      } catch (_) {
        _cooldownUntil = DateTime.now().add(_failureCooldown);
        return CampusNetAutoConnectResult.failed;
      } finally {
        client.dispose();
      }
    } catch (_) {
      return CampusNetAutoConnectResult.inconclusive;
    } finally {
      if (bindError == null) {
        await CampusNetWifiBinder.unbindWifi();
      }
      _running = false;
    }
  }
}

// ---------- 本机上线状态（主动上线本机） ----------

/// 本机在校园网的上线状态。
///
/// 判定依据（与门户网页的行为对齐）：
/// - 在线 = 连通性探测直通 **且** /online/list 中出现本机 IP；
/// - 已连未上线 = 探测被校园网网关劫持到认证页（在校园网内、未认证）；
/// - 未连校园网 = 探测直通但本机不在在线列表（流量/其他网络），或探测失败时无法确认；
/// - 未知 = 无法判断（网络异常、无 token 查不了列表等）。
enum CampusNetLocalStatus { unconnected, campusUnverified, online, unknown }

/// 本机上线状态判定器。
///
/// 身份识别方式：用本机 IPv4 地址集合匹配 /online/list 的 user_ip。
/// 不读本机 MAC（Android 10+ 已禁止应用读取真实 Wi-Fi MAC），
/// IPv6 上线列表不返回，不参与判定。
class CampusNetLocalStatusChecker {
  /// 本机 IPv4 集合（测试可注入）。
  static Future<Set<String>> Function() localIpProvider = _defaultLocalIps;

  /// 探测（测试可注入）。
  static Future<CampusNetProbeResult> Function() probe = () => CampusNetProbe.probe();

  /// 客户端工厂（测试可注入）。
  static CampusNetClient Function({String? token}) clientFactory =
      ({String? token}) => CampusNetClient(token: token);

  static Future<Set<String>> _defaultLocalIps() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLoopback: false);
      final ips = <String>{};
      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          ips.add(addr.address);
        }
      }
      return ips;
    } catch (_) {
      return {};
    }
  }

  /// 判定本机当前状态。探测结果可从调用方传入，避免重复探测。
  static Future<CampusNetLocalStatus> check({CampusNetProbeResult? knownProbe}) async {
    // 状态判定整体走 WiFi 网卡（与上线流程一致，避免移动网络干扰判断）。
    final bindError = await CampusNetWifiBinder.bindToWifi();
    try {
      final probeResult = knownProbe ?? await probe();
      if (probeResult == CampusNetProbeResult.offline) {
        // 被劫持到认证页：确定在校园网内且未认证。
        return CampusNetLocalStatus.campusUnverified;
      }
      if (probeResult == CampusNetProbeResult.unknown) {
        return CampusNetLocalStatus.unknown;
      }
      // 探测直通：若能查到在线列表且本机 IP 命中，即"已上线"；否则视为未连校园网。
      final ips = await localIpProvider();
      if (ips.isEmpty) return CampusNetLocalStatus.unknown;
      final token = await CampusNetCredentials.readToken();
      if (token.isEmpty) return CampusNetLocalStatus.unconnected;
      final client = clientFactory(token: token);
      try {
        final devices = await client.fetchOnlineDevices();
        final hit = devices.any((d) => ips.contains((d['user_ip'] ?? d['ip'] ?? '').toString()));
        return hit ? CampusNetLocalStatus.online : CampusNetLocalStatus.unconnected;
      } catch (_) {
        // 列表查询失败（会话过期/网络抖动）：无法确认本机是否在校园网在线列表中，
        // 保守返回 unknown，不影响后续按钮流程（按钮会按需发起登录）。
        return CampusNetLocalStatus.unknown;
      } finally {
        client.dispose();
      }
    } catch (_) {
      return CampusNetLocalStatus.unknown;
    } finally {
      if (bindError == null) {
        await CampusNetWifiBinder.unbindWifi();
      }
    }
  }
}

// ---------- WiFi 网络绑定（让上线请求走 WiFi 而不是被系统切到移动网络） ----------

/// 校园网 WiFi 网络绑定。
///
/// 背景：手机连接校园 WiFi 但未认证时，Android 会把应用的流量默认切到
/// 移动网络（因为该 WiFi "无法访问互联网"）。此时 local_login 从 4G/5G 发出，
/// 网关收不到来自本机校园网链路的认证请求，不会为该设备建立会话——
/// 表现就是登录拿到了 token、账户信息能看，但「在线设备」列表里没有本机。
/// 通过 Android ConnectivityManager.bindProcessToNetwork 把进程绑定到 WiFi 的
/// Network，进程内所有 HTTP 请求（含 Dart HttpClient）都会走 WiFi 网卡。
class CampusNetWifiBinder {
  static const MethodChannel _channel = MethodChannel("com.nano71.glutassistantn/campus_wifi");

  /// 测试可注入：返回 null 表示绑定成功，非 null 为错误消息。
  static Future<String?> Function()? bindOverride;
  static Future<String?> Function()? unbindOverride;

  /// 嵌套绑定计数：内层调用（如 tryConnect 内又调 probe）只增减计数，
  /// 只有最外层真正绑定/解绑，避免内层解绑把外层的 WiFi 绑定提前解除。
  static int _bindDepth = 0;

  /// 把进程网络绑定到 WiFi 网卡。返回 null 表示成功，否则为错误描述。
  /// 可嵌套调用（引用计数）。
  static Future<String?> bindToWifi() async {
    if (_bindDepth > 0) {
      _bindDepth++;
      return null;
    }
    if (bindOverride != null) {
      final error = await bindOverride!();
      if (error == null) _bindDepth = 1;
      return error;
    }
    try {
      final result = await _channel.invokeMethod('bindToWifi');
      final error = result as String?;
      if (error == null) _bindDepth = 1;
      return error;
    } on PlatformException catch (e) {
      return e.message ?? 'bindToWifi 失败';
    } on MissingPluginException {
      return '当前平台不支持网络绑定';
    }
  }

  /// 解除绑定，恢复系统默认路由（与 [bindToWifi] 成对调用，引用计数）。
  static Future<String?> unbindWifi() async {
    if (_bindDepth > 1) {
      _bindDepth--;
      return null;
    }
    if (_bindDepth == 0) return null;
    _bindDepth = 0;
    if (unbindOverride != null) return unbindOverride!();
    try {
      final result = await _channel.invokeMethod('unbindWifi');
      return result as String?;
    } on PlatformException catch (e) {
      return e.message ?? 'unbindWifi 失败';
    } on MissingPluginException {
      return null;
    }
  }

  /// 仅供测试：重置嵌套计数。
  static void resetForTest() {
    _bindDepth = 0;
    bindOverride = null;
    unbindOverride = null;
  }

  /// 使用回调在一个「绑定到 WiFi」的会话内执行异步操作；执行完自动解绑。
  /// 若绑定失败（不在 WiFi 下），仍直接执行回调（走系统默认网络）。
  static Future<T> runOnWifi<T>(Future<T> Function() action) async {
    final bindError = await bindToWifi();
    try {
      return await action();
    } finally {
      if (bindError == null) {
        await unbindWifi();
      }
    }
  }
}
