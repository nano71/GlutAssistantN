import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';

import '../common/campusNet.dart';
import '../config.dart';
import 'campusNetLogin.dart';
import 'campusNetOverview.dart';

/// 多账号共享组件：账号选择器（BottomSheet）与「切换并登录」执行器。
///
/// 语义划分：
/// - 从概览页「切换账号」进入 → 选中后执行完整切换（token 验证 → 自动登录 → 预填登录页）；
/// - 从登录页「选择账号」进入 → 选中后仅回填表单，不自动提交（登录页是手动登录的地方）。

/// 打开账号选择器。返回被选中的账号（null=取消或选择了「登录新账号」）。
/// [allowDelete] 控制是否显示每项的删除按钮（两处入口都允许）。
Future<CampusNetAccount?> showCampusNetAccountPicker(
  BuildContext context, {
  bool allowDelete = true,
}) async {
  final accounts = await CampusNetCredentials.accounts();
  final current = await CampusNetCredentials.currentAccount();
  if (!context.mounted) return null;

  return showModalBottomSheet<CampusNetAccount>(
    context: context,
    backgroundColor: readCardBackgroundColor(),
    isScrollControlled: true,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        Future<void> refresh() async {
          final list = await CampusNetCredentials.accounts();
          if (ctx.mounted) {
            setSheetState(() {
              accounts
                ..clear()
                ..addAll(list);
            });
          }
        }

        Future<void> deleteAccount(CampusNetAccount account) async {
          final confirmed = await showDialog<bool>(
            context: ctx,
            builder: (d) => AlertDialog(
              backgroundColor: readCardBackgroundColor(),
              title: Text("删除账号", style: TextStyle(color: readTextColor())),
              content: Text(
                "将从本机删除「${account.username}」的账号、密码与登录状态（不影响该账号本身）。",
                style: TextStyle(color: readTextColor2()),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(d).pop(false), child: Text("取消")),
                TextButton(
                  onPressed: () => Navigator.of(d).pop(true),
                  child: Text("删除", style: TextStyle(color: Colors.red)),
                ),
              ],
            ),
          );
          if (confirmed != true) return;
          await CampusNetCredentials.removeAccount(account.username);
          await refresh();
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "选择账号",
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: readTextColor()),
                      ),
                    ),
                    Text("${accounts.length} 个已保存", style: TextStyle(fontSize: 12, color: readTextColor2())),
                  ],
                ),
              ),
              if (accounts.isEmpty)
                Padding(
                  padding: EdgeInsets.all(20),
                  child: Text("还没有保存的账号", style: TextStyle(fontSize: 13, color: readTextColor2())),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.5),
                  child: ListView(
                    shrinkWrap: true,
                    children: accounts.map((a) {
                      final isCurrent = current?.username == a.username;
                      return Container(
                        decoration: BoxDecoration(
                          border: Border(bottom: BorderSide(color: readLineColor())),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: () => Navigator.of(ctx).pop(a),
                                child: Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                                  child: Row(
                                    children: [
                                      Icon(
                                        isCurrent ? Remix.checkbox_circle_fill : Remix.user_3_line,
                                        size: 20,
                                        color: isCurrent ? readColor() : readTextColor2(),
                                      ),
                                      SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              a.username,
                                              style: TextStyle(
                                                fontSize: 15,
                                                color: readTextColor(),
                                                fontWeight: isCurrent ? FontWeight.w600 : FontWeight.normal,
                                              ),
                                            ),
                                            SizedBox(height: 2),
                                            Text(
                                              a.hasPassword ? "已保存密码" : "需输入密码",
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: a.hasPassword ? Colors.green : readTextColor2(),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isCurrent)
                                        Container(
                                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: readColor().withAlpha(28),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: Text("当前", style: TextStyle(fontSize: 11, color: readColor())),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            if (allowDelete)
                              IconButton(
                                icon: Icon(Remix.delete_bin_6_line, size: 18, color: readTextColor2()),
                                onPressed: () => deleteAccount(a),
                              ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              Container(
                decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: readLineColor())),
                ),
                child: InkWell(
                  onTap: () => Navigator.of(ctx).pop(null),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                    child: Row(
                      children: [
                        Icon(Remix.add_line, size: 20, color: readColor()),
                        SizedBox(width: 12),
                        Text("登录新账号", style: TextStyle(fontSize: 15, color: readColor())),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// 从概览页发起的「切换并登录」：三级回退。
/// 1) 账号有令牌且有效 → 直达概览；
/// 2) 令牌无效/无令牌但有密码 → 自动登录，成功后直达概览，需验证码/失败则跳登录页（预填）；
/// 3) 没有密码 → 跳登录页并预填账号名，等待手动输入密码。
///
/// 失败不会清除任何已保存数据（切换不再清空账号）。
Future<void> switchToCampusNetAccount(BuildContext context, CampusNetAccount account,
    {CampusNetClient Function({String? token})? clientFactory}) async {
  CampusNetClient newClient([String? token]) =>
      clientFactory?.call(token: token) ?? CampusNetClient(token: token);

  await CampusNetCredentials.setCurrent(account.username);
  if (!context.mounted) return;

  CampusNetOverviewPage overview(String token, String username) =>
      CampusNetOverviewPage(token: token, account: username);

  void goLogin({required String reason}) {
    if (!context.mounted) return;
    if (reason.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(reason), duration: Duration(seconds: 3)),
      );
    }
    // 透传客户端工厂（生产为 null，测试注入 mock）。
    final loginClientBuilder = clientFactory == null
        ? null
        : (String? token) => clientFactory(token: token);
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (context) => CampusNetLoginPage(
        mode: CampusNetLoginMode.manual,
        initialUsername: account.username,
        clientBuilder: loginClientBuilder,
      ),
    ));
  }

  // 1) 令牌直达。
  if (account.token.isNotEmpty) {
    final probe = newClient(account.token);
    try {
      await probe.fetchOverview();
      if (!context.mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (context) => overview(account.token, account.username),
      ));
      return;
    } on CampusNetException catch (e) {
      if (e.isAuthExpired) {
        await CampusNetCredentials.writeTokenFor(account.username, '');
      }
      // 其他错误（网络抖动等）：不清令牌，继续尝试密码登录。
    } catch (_) {
      // 网络异常继续走密码登录。
    } finally {
      probe.dispose();
    }
  }

  // 2) 有密码 → 自动登录。
  if (account.hasPassword) {
    final client = newClient();
    try {
      final env = await client.loadLoginEnv();
      if (env.needCaptcha) {
        goLogin(reason: "该账号需要验证码，请手动登录");
        return;
      }
      // 未选组织时用服务端默认组织 id（与自动联网一致）。
      final result = await client.login(
        username: account.username,
        password: account.password,
        loginCode: '',
        orgId: env.orgId,
        loginNonce: env.loginNonce,
      );
      await CampusNetCredentials.writeTokenFor(account.username, result.token);
      if (!context.mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (context) => overview(result.token, account.username),
      ));
      return;
    } on CampusNetException catch (e) {
      goLogin(reason: "自动登录未成功（${e.message}），请手动登录");
      return;
    } catch (_) {
      goLogin(reason: "自动登录未成功，请手动登录");
      return;
    } finally {
      client.dispose();
    }
  }

  // 3) 无密码 → 登录页预填账号名。
  goLogin(reason: "");
}
