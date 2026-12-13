import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';

import '../common/campusNet.dart';
import '../config.dart';
import 'campusNetAccounts.dart';
import 'campusNetLogin.dart';
import '/widget/bars.dart';

/// 校园网账户概览：登录后展示账号资料、在线设备、认证日志。
class CampusNetOverviewPage extends StatefulWidget {
  final String token;
  final String account;

  /// 测试注入用：返回使用指定 token 的客户端；生产环境为 null 时自行创建。
  final CampusNetClient Function(String token)? clientBuilder;

  const CampusNetOverviewPage({Key? key, required this.token, required this.account, this.clientBuilder})
      : super(key: key);

  @override
  State<CampusNetOverviewPage> createState() => _CampusNetOverviewPageState();
}

class _CampusNetOverviewPageState extends State<CampusNetOverviewPage> {
  bool _loading = true;
  String? _error;

  Map<String, dynamic> _account = {};
  List<Map<String, dynamic>> _devices = [];
  List<Map<String, dynamic>> _logs = [];
  final Set<String> _kickingSessions = {};

  /// 本机 IPv4 地址集合，用于在设备列表中标注「本机」。
  Set<String> _localIps = {};

  @override
  void initState() {
    super.initState();
    _loadLocalIps();
    _refresh();
  }

  Future<void> _loadLocalIps() async {
    try {
      final ips = await CampusNetLocalStatusChecker.localIpProvider();
      if (mounted) setState(() => _localIps = ips);
    } catch (_) {
      // 取不到（权限/平台差异）就不标注，不影响主功能。
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // token 由 widget 参数给出；客户端每次请求显式带上它，避免依赖可变的 field 时序。
    final client = widget.clientBuilder?.call(widget.token) ?? CampusNetClient(token: widget.token);
    try {
      final overview = await client.fetchOverview();
      final devices = await client.fetchOnlineDevices();
      final logs = await client.fetchAuthLogs(limit: 20);
      if (!mounted) return;
      setState(() {
        _account = (overview['account'] as Map<String, dynamic>?) ?? {};
        _devices = devices;
        _logs = logs;
        _loading = false;
      });
    } on CampusNetException catch (e) {
      if (!mounted) return;
      // 只有明确的令牌失效才清 token，保留已记住的账号密码以便自动填充。
      if (e.isAuthExpired) {
        await CampusNetCredentials.clearToken();
        if (!mounted) return;
      }
      setState(() {
        _loading = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = "加载失败，请重试";
      });
    } finally {
      client.dispose();
    }
  }

  Future<void> _relogin() async {
    // 重新登录：沿用 autoConnect 模式（有令牌/记住密码时自动完成重登）。
    final loginClientBuilder = widget.clientBuilder == null
        ? null
        : (String? token) => widget.clientBuilder!(token ?? '');
    Navigator.of(context).pushReplacement(MaterialPageRoute(
      builder: (context) => CampusNetLoginPage(
        mode: CampusNetLoginMode.autoConnect,
        clientBuilder: loginClientBuilder,
      ),
    ));
  }

  /// 「切换账号」：打开账号选择器（切换本身不清除任何已保存数据）。
  /// 选中后按三级回退执行切换；取消/登录新账号则跳手动登录页。
  Future<void> _switchAccount() async {
    final picked = await showCampusNetAccountPicker(context);
    if (!mounted) return;
    if (picked == null) {
      // 取消或「登录新账号」：manual 模式（不预填当前账号，已保存数据原样保留）。
      final loginClientBuilder = widget.clientBuilder == null
          ? null
          : (String? token) => widget.clientBuilder!(token ?? '');
      Navigator.of(context).pushReplacement(MaterialPageRoute(
        builder: (context) => CampusNetLoginPage(
          mode: CampusNetLoginMode.manual,
          clientBuilder: loginClientBuilder,
        ),
      ));
      return;
    }
    await switchToCampusNetAccount(context, picked,
        clientFactory: widget.clientBuilder == null
            ? null
            : ({String? token}) => widget.clientBuilder!(token ?? ''));
  }

  String _value(String key, [String fallback = '-']) {
    final v = _account[key];
    if (v == null || v.toString().isEmpty) return fallback;
    return v.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: readBackgroundColor(),
      body: CustomScrollView(
        physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          TopNavigationBar(
            "校园网",
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: _switchAccount,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Text(
                      "切换账号",
                      style: TextStyle(fontSize: 13, color: readColor(), fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
                SizedBox(width: 4),
                InkWell(
                  child: Icon(Remix.close_line, size: 24, color: readTextColor()),
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            readBackgroundColor(),
            readTextColor(),
          ),
          SliverToBoxAdapter(
            child: _buildHeader(),
          ),
          if (_loading)
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(child: CircularProgressIndicator(color: readColor())),
              ),
            )
          else if (_error != null)
            SliverToBoxAdapter(child: _buildError())
          else ...[
            SliverToBoxAdapter(child: _buildAccountCard()),
            SliverToBoxAdapter(child: _buildDevicesCard()),
            SliverToBoxAdapter(child: _buildLogsCard()),
            SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      margin: EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: readCardBackgroundColor(),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("已登录校园网认证", style: TextStyle(fontSize: 13, color: readTextColor2())),
                SizedBox(height: 4),
                Text(_value('name', widget.account),
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: readTextColor())),
                SizedBox(height: 2),
                Text(_value('acct', widget.account), style: TextStyle(fontSize: 13, color: readTextColor2())),
              ],
            ),
          ),
          if (_value('enable') == '1')
            _statusChip("正常", Colors.green)
          else
            _statusChip("已停用", Colors.red),
        ],
      ),
    );
  }

  Widget _statusChip(String text, Color color) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withAlpha(28),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }

  Widget _buildError() {
    return Container(
      margin: EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: readCardBackgroundColor(),
      ),
      child: Column(
        children: [
          Text(_error ?? '', style: TextStyle(color: Colors.red), textAlign: TextAlign.center),
          SizedBox(height: 16),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton(onPressed: _refresh, child: Text("重试")),
              OutlinedButton(
                onPressed: _relogin,
                style: OutlinedButton.styleFrom(foregroundColor: readColor()),
                child: Text("重新登录"),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 92, child: Text(label, style: TextStyle(fontSize: 13, color: readTextColor2()))),
          Expanded(child: Text(value, style: TextStyle(fontSize: 14, color: readTextColor()))),
        ],
      ),
    );
  }

  Widget _sectionCard({required String title, required IconData icon, required Widget child, Widget? action}) {
    return Container(
      margin: EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: readCardBackgroundColor(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: readColor()),
              SizedBox(width: 8),
              Expanded(
                child: Text(title, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: readTextColor())),
              ),
              if (action != null) action,
            ],
          ),
          SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  Widget _buildAccountCard() {
    final hasOnline = _value('online', '') != '';
    return _sectionCard(
      title: "账户信息",
      icon: Remix.user_3_line,
      child: Column(
        children: [
          _infoRow("账号", _value('acct', widget.account)),
          _infoRow("姓名", _value('name')),
          _infoRow("用户组", _value('gname')),
          _infoRow("注册时间", _value('reg_date', _value('regDate'))),
          _infoRow("绑定IP", _value('bind_ip', '未绑定')),
          _infoRow("绑定VLAN", _value('bind_vlan', '未设置')),
          if (_value('phone', '') != '') _infoRow("联系电话", _value('phone')),
          if (_value('email', '') != '') _infoRow("电子邮箱", _value('email')),
          if (hasOnline) _infoRow("在线设备", _value('online')),
        ],
      ),
    );
  }

  Widget _buildDevicesCard() {
    return _sectionCard(
      title: "在线设备",
      icon: Remix.device_line,
      action: Text("${_devices.length} 台", style: TextStyle(fontSize: 12, color: readTextColor2())),
      child: _devices.isEmpty
          ? Text("当前没有在线设备", style: TextStyle(fontSize: 13, color: readTextColor2()))
          : Column(
              children: _devices.map((d) {
                final sessionId = (d['session_id'] ?? '').toString();
                final kicking = _kickingSessions.contains(sessionId);
                return Container(
                  margin: EdgeInsets.only(top: 8),
                  padding: EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: readLineColor(),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Text(
                                  (d['user_ip'] ?? d['ip'] ?? '未知IP').toString(),
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: readTextColor()),
                                ),
                                if (_localIps.contains((d['user_ip'] ?? d['ip'] ?? '').toString())) ...[
                                  SizedBox(width: 6),
                                  Container(
                                    padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: readColor().withAlpha(28),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text("本机", style: TextStyle(fontSize: 11, color: readColor())),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Text((d['elapsed'] ?? '').toString(),
                              style: TextStyle(fontSize: 12, color: readTextColor2())),
                        ],
                      ),
                      SizedBox(height: 4),
                      Text(
                        "设备: ${(d['device'] != null && d['device'].toString().isNotEmpty) ? d['device'] : '未知设备'}",
                        style: TextStyle(fontSize: 12, color: readTextColor2()),
                      ),
                      Text(
                        "MAC: ${d['mac'] ?? '-'}${(d['macoui'] != null && d['macoui'].toString().isNotEmpty) ? ' (${d['macoui']})' : ''}",
                        style: TextStyle(fontSize: 12, color: readTextColor2()),
                      ),
                      Text("流量: ↑${d['rx_text'] ?? '-'} ↓${d['tx_text'] ?? '-'}，累计 ${d['total_traffic_text'] ?? '-'}",
                          style: TextStyle(fontSize: 12, color: readTextColor2())),
                      Text("开始时间: ${d['start_time'] ?? '-'}",
                          style: TextStyle(fontSize: 12, color: readTextColor2())),
                      SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: (sessionId.isEmpty || kicking) ? null : () => _kickDevice(d),
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.red,
                            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                            minimumSize: Size(0, 32),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: kicking
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.red),
                                )
                              : Text("下线此设备", style: TextStyle(fontSize: 13)),
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  /// 确认后调用 /online/kick 强制下线该设备，成功后刷新列表。
  Future<void> _kickDevice(Map<String, dynamic> device) async {
    final sessionId = (device['session_id'] ?? '').toString();
    final label = (device['device'] != null && device['device'].toString().isNotEmpty)
        ? device['device'].toString()
        : (device['user_ip'] ?? device['mac'] ?? '该设备').toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: readCardBackgroundColor(),
        title: Text("下线设备", style: TextStyle(color: readTextColor())),
        content: Text("确定要强制下线「$label」吗？\n下线后该设备需要重新登录才能上网。",
            style: TextStyle(color: readTextColor2())),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text("取消")),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text("确定下线", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _kickingSessions.add(sessionId));
    final client = widget.clientBuilder?.call(widget.token) ?? CampusNetClient(token: widget.token);
    try {
      await client.kickDevice(sessionId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("已下线「$label」"), duration: Duration(seconds: 2)),
      );
      await _refresh();
    } on CampusNetException catch (e) {
      if (!mounted) return;
      if (e.isAuthExpired) {
        await CampusNetCredentials.clearToken();
        if (!mounted) return;
        setState(() => _error = e.message);
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), duration: Duration(seconds: 3)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("下线失败,请重试"), duration: Duration(seconds: 3)),
      );
    } finally {
      client.dispose();
      if (mounted) setState(() => _kickingSessions.remove(sessionId));
    }
  }

  Widget _buildLogsCard() {
    return _sectionCard(
      title: "认证日志",
      icon: Remix.file_list_3_line,
      action: _loading
          ? null
          : InkWell(
              onTap: _refresh,
              child: Icon(Remix.refresh_line, size: 18, color: readColor()),
            ),
      child: _logs.isEmpty
          ? Text("暂无认证记录", style: TextStyle(fontSize: 13, color: readTextColor2()))
          : Column(
              children: _logs.map((log) {
                return Container(
                  margin: EdgeInsets.only(top: 8),
                  padding: EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: readLineColor())),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              (log['start_time_formatted'] ?? log['start_time'] ?? '-').toString(),
                              style: TextStyle(fontSize: 13, color: readTextColor()),
                            ),
                          ),
                          Text((log['term_display'] ?? '').toString(),
                              style: TextStyle(fontSize: 12, color: Colors.green)),
                        ],
                      ),
                      SizedBox(height: 2),
                      Text(
                        "IP ${log['ip'] ?? '-'} · 时长 ${log['session_time_formatted'] ?? '-'} · ↑${log['tx_formatted'] ?? '-'} ↓${log['rx_formatted'] ?? '-'}",
                        style: TextStyle(fontSize: 12, color: readTextColor2()),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }
}
