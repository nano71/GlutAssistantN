import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:remixicon/remixicon.dart';

import '../common/campusNet.dart';
import '../config.dart';
import 'campusNetAccounts.dart';
import 'campusNetOverview.dart';
import '/widget/bars.dart';
import '/widget/cards.dart';

/// 登录页运行模式：自动联网与手动登录/新增账号在结构上隔离。
///
/// - [autoConnect]：默认模式，允许自动行为——令牌直达（_tryResume）与静默提交
///   （_autoLogin）。主页卡片、我的页、概览重登等既有入口使用。
/// - [manual]：纯手动——不预填当前账号、不自动提交、不自动跳转、
///   不清空用户已输入内容。仅「选择账号 → 登录新账号」等明确的新增/手动入口使用。
enum CampusNetLoginMode { autoConnect, manual }

/// 校园网（rz.glutnn.cn）登录页。
///
/// 安全模型：
/// - 账号密码仅保存在 Android Keystore（flutter_secure_storage），不写 config.json；
/// - 密码框恒为遮蔽显示，已存密码自动回填但不显示明文；
/// - 密码只在点击「登录」瞬间按门户协议加密提交，不打印、不进入错误上报；
/// - 本页无任何 print 语句，避免被全局 Zone 与 Sentry 捕获。
class CampusNetLoginPage extends StatefulWidget {
  /// 测试注入用：返回使用指定 token 的客户端；生产环境为 null 时自行创建。
  final CampusNetClient Function(String? token)? clientBuilder;

  /// 指定预填的账号（来自账号选择器 / 概览页切换失败的回退）。
  /// 传入时不再自动填入"当前账号"，也不触发自动登录。
  final String? initialUsername;

  /// 运行模式：
  /// - [CampusNetLoginMode.autoConnect]（默认，保持既有入口行为）：
  ///   允许令牌直达与静默提交；
  /// - [CampusNetLoginMode.manual]：纯手动——不预填当前账号、不自动提交、
  ///   不自动跳转，也不会清空用户已输入的内容。
  final CampusNetLoginMode mode;

  const CampusNetLoginPage({
    Key? key,
    this.clientBuilder,
    this.initialUsername,
    this.mode = CampusNetLoginMode.autoConnect,
  }) : super(key: key);

  @override
  State<CampusNetLoginPage> createState() => _CampusNetLoginPageState();
}

class _CampusNetLoginPageState extends State<CampusNetLoginPage> {
  final TextEditingController usernameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController captchaController = TextEditingController();

  late final CampusNetClient _client;

  CampusNetLoginEnv? _env;
  Uint8List? _captchaBytes;
  int _orgId = 0;

  bool _remember = true;
  bool _obscure = true;
  bool _loadingEnv = true;
  bool _submitting = false;
  String _message = "登录一次后即可在校园网门户使用";
  Color _messageColor = Colors.grey;

  /// 已保存的账号数（>0 时显示「选择账号」入口）。
  int _savedAccountsCount = 0;

  /// 账号纪元：换号时自增，作废换号前发起的在途登录结果。
  int _accountEpoch = 0;

  /// 仅 autoConnect 模式允许自动行为；且 initialUsername 隐含手动语义（只预填不提交）。
  bool get _allowAutoBehavior =>
      widget.mode == CampusNetLoginMode.autoConnect && (widget.initialUsername == null || widget.initialUsername!.isEmpty);

  CampusNetClient _newClient([String? token]) => widget.clientBuilder?.call(token) ?? CampusNetClient(token: token);

  @override
  void initState() {
    super.initState();
    _client = _newClient();
    _init();
  }

  @override
  void dispose() {
    _client.dispose();
    usernameController.dispose();
    passwordController.dispose();
    captchaController.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    setState(() {
      _loadingEnv = true;
    });
    final epoch = _accountEpoch;
    try {
      // 登录环境与验证码一律走 WiFi 网卡（未认证 WiFi 上系统会切到移动网络）。
      final results = await CampusNetWifiBinder.runOnWifi(() async {
        // 保持原有并发语义：loadLoginEnv 与本地存储读取并行，仅在网络请求期间持有绑定。
        return await Future.wait([
          _client.loadLoginEnv(),
          CampusNetCredentials.accounts(),
          CampusNetCredentials.currentAccount(),
        ]);
      });
      if (!mounted) return;
      final env = results[0] as CampusNetLoginEnv;
      final accounts = results[1] as List<CampusNetAccount>;
      final current = results[2] as CampusNetAccount?;
      // 环境加载期间用户已通过选择器换号：只设置环境，不做任何自动填入/自动登录。
      if (epoch != _accountEpoch) {
        setState(() {
          _env = env;
          _orgId = _resolveOrgId(env);
          _loadingEnv = false;
          _savedAccountsCount = accounts.length;
        });
        if (env.needCaptcha) await _refreshCaptcha();
        return;
      }
      // initialUsername：来自选择器/外部切换，只预填该账号，绝不自动提交。
      if (widget.initialUsername != null && widget.initialUsername!.isNotEmpty) {
        CampusNetAccount? target;
        for (final a in accounts) {
          if (a.username == widget.initialUsername) {
            target = a;
            break;
          }
        }
        usernameController.text = widget.initialUsername!;
        if (target != null && target.hasPassword) {
          passwordController.text = target.password;
          _remember = true;
        }
        _orgId = _resolveOrgId(env);
        setState(() {
          _env = env;
          _loadingEnv = false;
          _savedAccountsCount = accounts.length;
          _message = target != null && target.hasPassword
              ? "已填入账号 ${widget.initialUsername}，点击登录即可"
              : "请输入账号 ${widget.initialUsername} 的密码";
          _messageColor = readColor();
        });
        if (env.needCaptcha) await _refreshCaptcha();
        return;
      }
      // 常规打开：仅 autoConnect 模式预填当前账号；manual 模式保持空白表单，
      // 且绝不碰用户已输入的内容。
      final shouldPrefill = widget.mode == CampusNetLoginMode.autoConnect;
      if (shouldPrefill && current != null) {
        usernameController.text = current.username;
        if (current.hasPassword) {
          passwordController.text = current.password;
          _remember = true;
        }
      }
      _orgId = _resolveOrgId(env);
      setState(() {
        _env = env;
        _loadingEnv = false;
        _savedAccountsCount = accounts.length;
        if (!shouldPrefill) {
          _message = "请输入校园网账号与密码";
          _messageColor = Colors.grey;
        } else {
          _message = current != null
              ? (current.hasPassword ? "已自动填入保存的账号，点击登录即可" : "已填入账号 ${current.username}，请输入密码")
              : "请输入校园网账号与密码";
          _messageColor = current != null ? readColor() : Colors.grey;
        }
      });
      // —— 以下自动行为仅在 autoConnect 模式执行（manual 模式一律只填表不提交）——
      if (!_allowAutoBehavior) {
        if (env.needCaptcha) await _refreshCaptcha();
        return;
      }
      // 若当前账号有已保存的令牌，直接进入账户概览（登录状态仍有效时的一趟直达）。
      final savedToken = current?.token ?? '';
      if (savedToken.isNotEmpty) {
        final resumed = await _tryResume(savedToken, current!.username, epoch);
        if (resumed) return;
        // 令牌已失效（或被清除）：落到下面按已存凭据尝试自动重连。
      }
      if (epoch != _accountEpoch) return;
      // 打开即自动重连：当前账号已记住密码且无需验证码时，直接自动提交登录。
      if (current != null && current.hasPassword && !env.needCaptcha) {
        await _autoLogin(env, current.username, current.password);
        return;
      }
      if (env.needCaptcha) {
        await _refreshCaptcha();
      }
    } on CampusNetException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingEnv = false;
        _env = null;
        _message = e.message;
        _messageColor = Colors.red;
      });
    } catch (_) {
      // 任何非预期异常都不能让页面卡在 loading。
      if (!mounted) return;
      setState(() {
        _loadingEnv = false;
        _env = null;
        _message = "登录环境加载失败，请重试";
        _messageColor = Colors.red;
      });
    }
  }

  /// 「选择账号」：打开账号选择器。选中后只回填表单、不自动提交、不删除任何已保存数据。
  /// epoch 自增作废换号前在途的自动登录结果。
  Future<void> _openAccountPicker() async {
    final picked = await showCampusNetAccountPicker(context);
    if (!mounted) return;
    if (picked == null) {
      // 「登录新账号」或取消：清空表单进入手动登录，不动任何已保存数据。
      _accountEpoch++;
      usernameController.clear();
      passwordController.clear();
      captchaController.clear();
      setState(() {
        _submitting = false;
        _remember = true;
        _message = "请输入校园网账号与密码";
        _messageColor = readColor();
      });
      if (_env?.needCaptcha ?? false) await _refreshCaptcha();
      return;
    }
    // 选中已保存账号：只回填，不提交。
    _accountEpoch++;
    await CampusNetCredentials.setCurrent(picked.username);
    if (!mounted) return;
    usernameController.text = picked.username;
    passwordController.text = picked.hasPassword ? picked.password : '';
    captchaController.clear();
    setState(() {
      _submitting = false;
      _remember = picked.hasPassword;
      _savedAccountsCount = _savedAccountsCount < 1 ? 1 : _savedAccountsCount;
      _message = picked.hasPassword ? "已填入账号 ${picked.username}，点击登录即可" : "请输入账号 ${picked.username} 的密码";
      _messageColor = readColor();
    });
    if (_env?.needCaptcha ?? false) await _refreshCaptcha();
  }

  /// 用已保存的账号密码自动登录（"每次联网都要登录"的痛点解法）。
  /// 仅在门户当前不需要验证码时执行；任何失败都优雅降级回表单，不影响手动登录。
  /// 页面内的"打开即自动登录"：委托给统一的 [CampusNetAutoConnect.tryConnect]，
  /// 避免与静默自动联网逻辑重复维护。结果映射回页面提示；失败降级回手动表单。
  Future<void> _autoLogin(CampusNetLoginEnv env, String username, String password) async {
    if (_submitting) return;
    final epoch = _accountEpoch;
    setState(() {
      _submitting = true;
      _message = "使用已保存的账号自动登录...";
      _messageColor = Colors.grey;
    });

    // 页面已知当前环境免验证码，直接走登录部分；失败整轮丢弃 nonce。
    final client = _newClient();
    try {
      // 登录请求必须走 WiFi 网卡，网关才会为本机建立会话（上线本机）。
      final result = await CampusNetWifiBinder.runOnWifi(() => client.login(
            username: username,
            password: password,
            loginCode: '',
            orgId: _orgId,
            loginNonce: env.loginNonce,
          ));
      // 用户已切换账号：丢弃本次自动登录结果，不写 token、不跳转。
      if (epoch != _accountEpoch) return;
      await CampusNetCredentials.writeToken(result.token);
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (context) => CampusNetOverviewPage(token: result.token, account: result.username),
        ),
      );
    } on CampusNetException catch (e) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _submitting = false;
        _message = "自动登录未成功（${e.message}），请手动登录";
        _messageColor = Colors.orange;
      });
      // nonce 一次性：刷新环境与验证码，让用户可以直接手动登录。
      try {
        final fresh = await _client.loadLoginEnv();
        if (!mounted) return;
        setState(() {
          _env = fresh;
          _orgId = _resolveOrgId(fresh);
        });
      } on Exception catch (_) {}
      if (_env?.needCaptcha ?? false) await _refreshCaptcha();
    } catch (_) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _submitting = false;
        _message = "自动登录未成功，请手动登录";
        _messageColor = Colors.orange;
      });
      if (_env?.needCaptcha ?? false) await _refreshCaptcha();
    } finally {
      client.dispose();
    }
  }

  /// 组织下拉的默认值必须存在于选项列表中，否则 DropdownButton 会断言失败。
  int _resolveOrgId(CampusNetLoginEnv env) {
    final ids = env.orgList.map((e) => (e['id'] as num?)?.toInt() ?? 0).toList();
    if (ids.isEmpty) return env.orgId;
    if (ids.contains(env.orgId)) return env.orgId;
    return ids.first;
  }

  /// 用已保存的令牌直接进入概览；令牌失效返回 false 并降级，成功返回 true。
  /// [epoch] 为发起时的账号纪元，切换账号后结果作废。
  Future<bool> _tryResume(String token, String account, int epoch) async {
    final probe = _newClient(token);
    try {
      await probe.fetchOverview();
      if (!mounted || epoch != _accountEpoch) return false;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (context) => CampusNetOverviewPage(token: token, account: account)),
      );
      return true;
    } on CampusNetException catch (e) {
      if (!mounted || epoch != _accountEpoch) return false;
      if (e.isAuthExpired) {
        // 只有明确的令牌失效才清除，网络抖动不清（下次还能直达）。
        await CampusNetCredentials.clearToken();
        if (!mounted) return false;
        setState(() {
          _message = "登录状态已失效，请重新登录";
          _messageColor = Colors.orange;
        });
      } else {
        setState(() {
          _message = "暂时无法恢复登录状态（${e.message}），请重新登录";
          _messageColor = Colors.orange;
        });
      }
      if (_env?.needCaptcha ?? false) {
        await _refreshCaptcha();
      }
      return false;
    } catch (_) {
      if (!mounted || epoch != _accountEpoch) return false;
      setState(() {
        _message = "上次登录状态无法恢复，请重新登录";
        _messageColor = Colors.orange;
      });
      if (_env?.needCaptcha ?? false) {
        await _refreshCaptcha();
      }
      return false;
    } finally {
      probe.dispose();
    }
  }

  Future<void> _refreshCaptcha() async {
    try {
      final bytes = await _client.loadCaptcha();
      if (!mounted) return;
      setState(() {
        _captchaBytes = bytes;
        captchaController.clear();
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _message = "验证码加载失败，点验证码图片重试";
        _messageColor = Colors.red;
      });
    }
  }

  Future<void> _submit() async {
    if (_submitting) return;
    FocusScope.of(context).requestFocus(FocusNode());
    final env = _env;
    final username = usernameController.text.trim();
    final password = passwordController.text;
    if (env == null) {
      setState(() {
        _message = "登录环境尚未加载完成，请先重试";
        _messageColor = Colors.red;
      });
      return;
    }
    if (username.isEmpty || password.isEmpty) {
      setState(() {
        _message = "账号和密码不能为空";
        _messageColor = Colors.red;
      });
      return;
    }
    if (env.needCaptcha && captchaController.text.trim().isEmpty) {
      setState(() {
        _message = "请输入验证码";
        _messageColor = Colors.red;
      });
      return;
    }

    setState(() {
      _submitting = true;
      _message = "正在登录...";
      _messageColor = Colors.grey;
    });
    final epoch = _accountEpoch;

    try {
      // 登录请求必须走 WiFi 网卡，网关才会为本机建立会话（上线本机）。
      final result = await CampusNetWifiBinder.runOnWifi(() => _client.login(
            username: username,
            password: password,
            loginCode: captchaController.text.trim(),
            orgId: _orgId,
            loginNonce: env.loginNonce,
          ));
      // 提交期间用户切换了账号：丢弃本次结果。
      if (epoch != _accountEpoch) return;
      // remember=false 时仍保留账号记录（只是不存密码）。
      await CampusNetCredentials.save(username, password, _remember);
      await CampusNetCredentials.writeTokenFor(username, result.token);
      if (!mounted) return;
      setState(() {
        _message = "登录成功";
        _messageColor = Colors.green;
      });
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (context) => CampusNetOverviewPage(token: result.token, account: result.username),
        ),
      );
    } on CampusNetException catch (e) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _submitting = false;
        _message = e.message;
        _messageColor = Colors.red;
      });
      // nonce 是一次性的：失败后刷新环境与验证码，让用户可以直接重试。
      try {
        final fresh = await _client.loadLoginEnv();
        if (!mounted) return;
        setState(() {
          _env = fresh;
          _orgId = _resolveOrgId(fresh);
        });
      } on Exception catch (_) {}
      final needCaptcha = _env?.needCaptcha ?? env.needCaptcha;
      if (needCaptcha) await _refreshCaptcha();
    } catch (_) {
      if (!mounted || epoch != _accountEpoch) return;
      setState(() {
        _submitting = false;
        _message = "登录过程发生异常，请重试";
        _messageColor = Colors.red;
      });
      final needCaptcha = _env?.needCaptcha ?? env.needCaptcha;
      if (needCaptcha) await _refreshCaptcha();
    }
  }

  InputDecoration _decoration({required String hint, required IconData icon, Widget? suffix}) {
    return InputDecoration(
      prefixIcon: Icon(icon, color: readTextColor2()),
      suffixIcon: suffix,
      hintText: hint,
      hintStyle: TextStyle(color: readTextColor2()),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: readLineColor()),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: readLineColor()),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: readColor(), width: 1.5),
      ),
    );
  }

  Widget _buildCaptchaField() {
    return Container(
      margin: EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: captchaController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 6,
              style: TextStyle(color: readTextColor()),
              cursorColor: readColor(),
              decoration: _decoration(hint: "请输入验证码", icon: Remix.magic_line).copyWith(counterText: ""),
            ),
          ),
          SizedBox(width: 12),
          InkWell(
            // 提交中禁用刷新：否则图片会被换掉，用户新输的验证码与新图对不上。
            onTap: _submitting ? null : _refreshCaptcha,
            child: Container(
              height: 52,
              width: 96,
              decoration: BoxDecoration(
                border: Border.all(color: readLineColor()),
                borderRadius: BorderRadius.circular(12),
              ),
              clipBehavior: Clip.antiAlias,
              child: _captchaBytes == null
                  ? Icon(Remix.refresh_line, color: readTextColor2())
                  : Image.memory(_captchaBytes!, fit: BoxFit.cover, gaplessPlayback: true),
            ),
          ),
        ],
      ),
    );
  }

  /// 环境加载失败时的兜底卡片，提供重试入口而不是空白页。
  Widget _buildRetryCard() {
    return OptionsCard(
      child: Padding(
        padding: EdgeInsets.fromLTRB(4, 16, 4, 16),
        child: Column(
          children: [
            Icon(Remix.wifi_off_line, size: 40, color: readTextColor2()),
            SizedBox(height: 12),
            Text("无法连接校园网认证中心", style: TextStyle(fontSize: 14, color: readTextColor())),
            SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: _init,
                style: OutlinedButton.styleFrom(foregroundColor: readColor()),
                child: Text("重试"),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final env = _env;
    final acctLabel = (env?.acctLabel.isNotEmpty ?? false) ? env!.acctLabel : "校园网账号";
    final passLabel = (env?.passLabel.isNotEmpty ?? false) ? env!.passLabel : "密码";
    return Scaffold(
      backgroundColor: readBackgroundColor(),
      body: CustomScrollView(
        physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          TopNavigationBar(
            "校园网登录",
            InkWell(
              child: Icon(Remix.close_line, size: 24, color: readTextColor()),
              onTap: () => Navigator.of(context).pop(),
            ),
            readBackgroundColor(),
            readTextColor(),
          ),
          SliverToBoxAdapter(
            child: Container(
              margin: EdgeInsets.fromLTRB(16, 0, 16, 0),
              child: Text(_message, style: TextStyle(color: _messageColor)),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: _loadingEnv
                  ? Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: CircularProgressIndicator(color: readColor())),
                    )
                  : env == null
                      ? _buildRetryCard()
                      : _buildForm(env, acctLabel, passLabel),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildForm(CampusNetLoginEnv env, String acctLabel, String passLabel) {
    return OptionsCard(
      child: Padding(
        padding: EdgeInsets.fromLTRB(4, 8, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(acctLabel, style: TextStyle(fontSize: 13, color: readTextColor2())),
            TextField(
              controller: usernameController,
              style: TextStyle(color: readTextColor()),
              cursorColor: readColor(),
              decoration: _decoration(hint: "请输入${acctLabel}", icon: Remix.user_3_line),
            ),
            if (_savedAccountsCount > 0)
              Padding(
                padding: EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "已保存 $_savedAccountsCount 个账号",
                        style: TextStyle(fontSize: 12, color: readTextColor2()),
                      ),
                    ),
                    InkWell(
                      // 自动登录在途时也允许换号（epoch 机制会作废在途结果）。
                      onTap: _openAccountPicker,
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        child: Text(
                          "选择账号",
                          style: TextStyle(fontSize: 12, color: readColor(), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            SizedBox(height: 16),
            Text(passLabel, style: TextStyle(fontSize: 13, color: readTextColor2())),
            TextField(
              controller: passwordController,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              style: TextStyle(color: readTextColor()),
              cursorColor: readColor(),
              decoration: _decoration(
                hint: "请输入密码",
                icon: Remix.key_line,
                suffix: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(_obscure ? Remix.eye_off_line : Remix.eye_line, color: readTextColor2()),
                ),
              ),
            ),
            if (env.needOrgSelect) _buildOrgSelector(env),
            if (env.needCaptcha) _buildCaptchaField(),
            SizedBox(height: 16),
            Row(
              children: [
                SizedBox(
                  height: 24,
                  width: 24,
                  child: Checkbox(
                    value: _remember,
                    activeColor: readColor(),
                    onChanged: (v) => setState(() => _remember = v ?? false),
                  ),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    "记住密码（加密存储，自动填充）",
                    style: TextStyle(fontSize: 13, color: readTextColor2()),
                  ),
                ),
              ],
            ),
            SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: TextButton(
                style: ButtonStyle(
                  overlayColor: WidgetStateProperty.all(Colors.yellow),
                  backgroundColor: WidgetStateProperty.resolveWith((states) {
                    return _submitting ? const Color(0x99FFFFFF) : readColor();
                  }),
                  shape: WidgetStateProperty.all(
                    RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                  ),
                ),
                onPressed: _submitting ? null : _submit,
                child: _submitting
                    ? SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        "登录",
                        style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 15),
                      ),
              ),
            ),
            SizedBox(height: 8),
            Center(
              child: Text(
                "凭据使用 Android Keystore 加密保存，不会以明文写入文件或日志",
                style: TextStyle(fontSize: 11, color: readTextColor2()),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrgSelector(CampusNetLoginEnv env) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: 16),
        Text("所属组织", style: TextStyle(fontSize: 13, color: readTextColor2())),
        Container(
          margin: EdgeInsets.only(top: 4),
          padding: EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            border: Border.all(color: readLineColor()),
            borderRadius: BorderRadius.circular(12),
          ),
          child: DropdownButton<int>(
            value: _orgId,
            isExpanded: true,
            underline: SizedBox(),
            dropdownColor: readCardBackgroundColor(),
            icon: Icon(Remix.arrow_down_s_line, color: readTextColor2()),
            items: env.orgList.map((e) {
              final id = (e['id'] as num?)?.toInt() ?? 0;
              return DropdownMenuItem<int>(
                value: id,
                child: Text(e['name']?.toString() ?? '组织$id', style: TextStyle(color: readTextColor())),
              );
            }).toList(),
            onChanged: (v) => setState(() {
              _orgId = v ?? 0;
            }),
          ),
        ),
      ],
    );
  }
}
