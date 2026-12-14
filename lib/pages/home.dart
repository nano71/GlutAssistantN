import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:home_widget/home_widget.dart';
import 'package:remixicon/remixicon.dart';

import '/common/get.dart';
import '/common/init.dart';
import '/pages/examQuery.dart';
import '/pages/scoreQuery.dart';
import '/widget/bars.dart';
import '/widget/cards.dart';
import '/widget/icons.dart';
import '/widget/lists.dart';
import '../common/homeWidget.dart';
import '../common/io.dart';
import '../common/style.dart';
import '../common/campusNet.dart';
import '../config.dart';
import '../data.dart';
import 'campusNetLogin.dart';
import 'campusNetOverview.dart';
import 'layout.dart';
import 'login.dart';

class HomePage extends StatefulWidget {
  final bool refresh;

  HomePage({Key? key, this.refresh = false}) : super(key: key);

  @override
  _HomePageState createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with TickerProviderStateMixin {
  late Animation<double> animation;
  late AnimationController controller;
  final ScrollController scrollController = ScrollController();
  GlobalKey<RefreshIconWidgetDynamicState> iconKey = GlobalKey();
  bool isTimeout = true;
  double basePullOffset = 0.0;
  late AnimationController animationControllerForLeftCard;
  late AnimationController animationControllerForCenterCard;
  late AnimationController animationControllerForRightCard;
  late Animation animationForLeftCard;
  late Animation animationForCenterCard;
  late Animation animationForRightCard;
  ColorTween homeCardsColorTween = ColorTween(begin: readColorBegin(), end: readColorEnd());
  int updateButtonClickCount = 0;
  bool clickCooldown = false;
  Timer updateIntervalTimer = Timer(Duration(), () {});
  Timer rotationAnimationTimer = Timer(Duration(), () {});
  late StreamSubscription<ReloadHomePageState> eventBusListener;
  late StreamSubscription<CampusNetStatusChanged> _campusNetStatusListener;

  // 校园网本机上线状态（未登录也可查看/操作）
  CampusNetLocalStatus _campusNetStatus = CampusNetLocalStatus.unknown;
  String? _campusNetAccount;
  bool _campusNetConnecting = false;


  @override
  void initState() {
    super.initState();
    _loadCampusNetStatus();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      DateTime now = DateTime.now();
      if (now.minute == 59 && now.hour == 23) {
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, "明天再来!", 3));
        Future.delayed(Duration(seconds: 3), () {
          exit(0);
        });
      } else if (widget.refresh) {
        refresh();
      }
    });

    animationControllerForLeftCard = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 150),
    )..addListener(() {
        setState(() {});
      });
    animationControllerForCenterCard = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 150),
    )..addListener(() {
        setState(() {});
      });
    animationControllerForRightCard = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: 150),
    )..addListener(() {
        setState(() {});
      });

    animationForLeftCard = homeCardsColorTween.animate(animationControllerForLeftCard);
    animationForCenterCard = homeCardsColorTween.animate(animationControllerForCenterCard);
    animationForRightCard = homeCardsColorTween.animate(animationControllerForRightCard);

    scrollController.addListener(handlePullToRefresh);

    eventBusListener = eventBus.on<ReloadHomePageState>().listen((event) {
      setState(() {});
    });

    // 自动联网（layout resumed 钩子）完成后的状态广播：更新卡片。
    _campusNetStatusListener = eventBus.on<CampusNetStatusChanged>().listen((event) {
      if (!mounted) return;
      CampusNetLocalStatus status;
      switch (event.status) {
        case 'online':
          status = CampusNetLocalStatus.online;
          break;
        case 'offline':
          status = CampusNetLocalStatus.campusUnverified;
          break;
        default:
          status = CampusNetLocalStatus.unknown;
          break;
      }
      setState(() => _campusNetStatus = status);
      if (status == CampusNetLocalStatus.online) {
        // 在线后补拉当前账号信息用于卡片副标题。
        // 用 currentAccount 而非 read：无密码账号也要能显示账号名（"需输入密码"）。
        CampusNetCredentials.currentAccount().then((current) {
          if (mounted) {
            setState(() {
              _campusNetAccount = current?.username;
            });
          }
        });
      }
    });
  }

  void handlePullToRefresh() {
    if (isTimeout) {
      int currentScrollOffset = scrollController.position.pixels.toInt();
      if (currentScrollOffset < 0) {
        double pullDistance = (currentScrollOffset / 25.0).abs();
        iconKey.currentState!.onPressed(pullDistance + basePullOffset);
        if (pullDistance >= 5.0) {
          final double lastRecordedPullDistance = pullDistance;
          if (lastRecordedPullDistance == pullDistance || lastRecordedPullDistance + 0.25 < pullDistance) {
            Future.delayed(
              Duration(milliseconds: 200),
              () {
                if (isTimeout) {
                  basePullOffset = pullDistance;
                  refresh();
                }
                isTimeout = false;
              },
            );
          }
        }
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    HomeWidget.initiallyLaunchedFromHomeWidget().then(launchedFromWidget);
    HomeWidget.widgetClicked.listen(launchedFromWidget);
  }

  void launchedFromWidget(Uri? uri) {
    print('_HomePageState.launchedFromWidget: ${uri?.host}');
    if (uri?.host == "refresh") refresh();
  }

  void refresh() {
    print('_HomePageState.refresh');
    updateIntervalTimer.cancel();
    rotationAnimationTimer.cancel();
    if (updateButtonClickCount < 8) {
      int maxRotationCount = 10000;
      updateButtonClickCount++;
      if (updateButtonClickCount == 7) {
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, "你太快了!"));
      } else if (updateButtonClickCount == 1) {
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(2, "准备更新...", 10));
      }
      scrollController.animateTo(
        scrollController.position.minScrollExtent,
        duration: Duration(milliseconds: 300),
        curve: Curves.linear,
      );
      afterSuccess() async {
        print('_HomePageState.afterSuccess');
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(2, "处理数据...", 10));
        await writeSchedule();
        await initTodaySchedule();
        await initTomorrowSchedule();
        eventBus.fire(ReloadSchedulePageState());
        eventBus.fire(ReloadTodayListState());
        eventBus.fire(ReloadTomorrowListState());
        setState(() {});
        maxRotationCount = 0;
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "数据已更新!", 1));
        HomeWidgetUtils.updateWidgetContent();
        // throw Error();
        // throw UnimplementedError();
      }

      scheduleParser(dynamic result) async {
        if (result is bool) {
          if (result) {
            await afterSuccess();
          } else {
            if (!AppData.isLoggedIn) {
              // codeCheckDialog(context),
              ScaffoldMessenger.of(context).removeCurrentSnackBar();
              ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, AppConfig.notLoggedInErrorMessage));
              rotationAnimationTimer.cancel();
            } else {
              ScaffoldMessenger.of(context).removeCurrentSnackBar();
              ScaffoldMessenger.of(context).showSnackBar(CustomSnackBarWithAction(
                false,
                "需要验证",
                context,
                () async {
                  // Future<dynamic> getSchedule()
                  Navigator.pushAndRemoveUntil(context, AppRouter(Layout(refresh: true)), (route) => false);
                },
                duration: 10,
              ));
              rotationAnimationTimer.cancel();
            }
          }
        }
        if (result is String) {
          ScaffoldMessenger.of(context).removeCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, result, 4));
          rotationAnimationTimer.cancel();
        }
      }

      updateIntervalTimer = Timer(Duration(seconds: 1), () async {
        print("更新开始");
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(2, "连接教务...", 10));
        await getWeek();
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(2, "获取课表...", 10));
        await scheduleParser(await getSchedule(context));
        isTimeout = true;
        updateButtonClickCount = 0;
      });
      int count = 0;
      Duration period = Duration(milliseconds: 10);
      rotationAnimationTimer = Timer.periodic(period, (timer) {
        count++;
        basePullOffset += 0.15;
        iconKey.currentState!.onPressed(basePullOffset);
        if (count >= maxRotationCount) {
          timer.cancel();
        }
      });
    } else {
      if (clickCooldown) {
        return;
      }
      clickCooldown = true;
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, "你慢一点!"));
      updateIntervalTimer.cancel();
      updateIntervalTimer = Timer(Duration(seconds: 5), () {
        Future.delayed(Duration(seconds: 5), () {
          isTimeout = true;
          clickCooldown = false;
          updateButtonClickCount = 0;
        });
      });
    }
  }

  @override
  void dispose() {
    animationControllerForRightCard.dispose();
    animationControllerForCenterCard.dispose();
    animationControllerForLeftCard.dispose();
    scrollController.dispose();
    eventBusListener.cancel();
    _campusNetStatusListener.cancel();
    super.dispose();
  }

  /// 检查校园网登录状态：有 token 且接口有效则视为在线，否则未知/离线。
  Future<void> _loadCampusNetStatus() async {
    try {
      // 本机上线判定：探测 + 本机 IP 匹配 /online/list（详见 CampusNetLocalStatusChecker）。
      final status = await CampusNetLocalStatusChecker.check();
      if (!mounted) return;
      final current = await CampusNetCredentials.currentAccount();
      if (!mounted) return;
      setState(() {
        _campusNetAccount = current?.username;
        _campusNetStatus = status;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _campusNetStatus = CampusNetLocalStatus.unknown;
      });
    }
  }

  /// 快捷操作：已上线 → 打开概览；其余状态 → **上线本机**（探测 → 本机登录上线 → 确认）。
  ///
  /// 「上线本机」= 从本机发 local_login（门户网页登录即上线的同一机制）+ 在线列表确认。
  /// 只要本机不在在线列表就让用户能触发认证：包括探测直通但不在列表
  /// （网关放行探测但未建立会话/认证已过期）和网络状态未知的情况。
  Future<void> _onCampusNetTap() async {
    if (_campusNetConnecting) return;
    setState(() => _campusNetConnecting = true);
    try {
      // 先探测真实状态（避免卡片过期：如关了 WiFi 但卡片仍显示在线）。
      final probeResult = await CampusNetProbe.probe();
      if (!mounted) return;
      switch (probeResult) {
        case CampusNetProbeResult.online:
          final status = await CampusNetLocalStatusChecker.check(knownProbe: probeResult);
          if (!mounted) return;
          setState(() => _campusNetStatus = status);
          if (status == CampusNetLocalStatus.online) {
            // 已上线：先进概览（管理/切换账号）。
            await _openOverview();
          } else {
            // 探测直通但本机不在在线列表（上网已是通的、会话没建立）：仍尝试上线本机。
            await _bringLocalOnline(knownProbe: probeResult);
          }
          break;
        case CampusNetProbeResult.offline:
          // 被劫持到认证页：确定在校园网内、未认证 → 上线本机。
          setState(() => _campusNetStatus = CampusNetLocalStatus.campusUnverified);
          await _bringLocalOnline(knownProbe: probeResult);
          break;
        case CampusNetProbeResult.unknown:
          // 网络异常：可能不在校园网或正漂移 → 仍尝试上线（会走本机登录，失败有提示）。
          await _bringLocalOnline(knownProbe: probeResult);
          break;
      }
    } finally {
      if (mounted) setState(() => _campusNetConnecting = false);
    }
  }

  /// 主动上线本机：复用自动联网核心（探测→登录），用户显式动作不受失败冷却限制。
  /// 已有 token 时先查后登（已在列表则不重复登录）。
  /// 登录后做「探测 + 在线列表」确认，给出"已上线"的可信反馈。
  Future<void> _bringLocalOnline({CampusNetProbeResult? knownProbe}) async {
    // 已有有效会话：先查本机是否已在在线列表。
    final token = await CampusNetCredentials.readToken();
    if (token.isNotEmpty) {
      final status = await CampusNetLocalStatusChecker.check(knownProbe: knownProbe);
      if (!mounted) return;
      if (status == CampusNetLocalStatus.online) {
        setState(() => _campusNetStatus = CampusNetLocalStatus.online);
        _showHint("本机已上线");
        return;
      }
    }

    final result = await CampusNetAutoConnect.tryConnect(
      ignoreCooldown: true,
      knownProbe: knownProbe,
      forceLogin: true,
    );
    if (!mounted) return;
    switch (result) {
      case CampusNetAutoConnectResult.connected:
      case CampusNetAutoConnectResult.alreadyOnline:
        // 登录成功：再探测 + 查在线列表确认本机已上线。
        final gatewayError = CampusNetAutoConnect.lastGatewayError;
        final status = await CampusNetLocalStatusChecker.check();
        if (!mounted) return;
        setState(() => _campusNetStatus = status);
        if (status == CampusNetLocalStatus.online) {
          _showHint("本机已上线，校园网可用");
          // 直接进在线设备列表，可看到「本机」条目（也可切换账号）。
          await _openOverview();
        } else if (gatewayError != null) {
          // 网关认证没成功：明确告知原因（密码错误/被锁/网络等）。
          _showHint("网关认证未通过：$gatewayError");
        } else {
          // 会话已建立但列表未确认（NAT/延迟）：直接进管理页查看在线设备。
          _showHint("已登录校园网，正在打开在线设备列表");
          await _openOverview();
        }
        break;
      case CampusNetAutoConnectResult.needCaptcha:
        // 门户要求验证码：跳手动登录页（预填当前账号），由用户完成。
        final current = await CampusNetCredentials.currentAccount();
        if (!mounted) return;
        _showHint("该门户需要验证码，请手动完成登录");
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => CampusNetLoginPage(
            mode: CampusNetLoginMode.manual,
            initialUsername: current?.username,
          ),
        ));
        if (!mounted) return;
        await _loadCampusNetStatus();
        break;
      case CampusNetAutoConnectResult.noCredentials:
        _showHint("尚未保存校园网账号，请先登录一次");
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => CampusNetLoginPage(mode: CampusNetLoginMode.manual),
        ));
        if (!mounted) return;
        await _loadCampusNetStatus();
        break;
      case CampusNetAutoConnectResult.disabled:
        // 自动联网开关关闭：手动登录仍应可用。
        _showHint("自动联网已关闭，请手动登录");
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => CampusNetLoginPage(mode: CampusNetLoginMode.manual, initialUsername: _campusNetAccount),
        ));
        if (!mounted) return;
        await _loadCampusNetStatus();
        break;
      case CampusNetAutoConnectResult.inconclusive:
        _showHint("网络异常，无法上线本机，请稍后重试");
        break;
      case CampusNetAutoConnectResult.coolingDown:
        _showHint("多次失败后暂缓自动上线，可手动登录");
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => CampusNetLoginPage(mode: CampusNetLoginMode.manual, initialUsername: _campusNetAccount),
        ));
        break;
      case CampusNetAutoConnectResult.failed:
        _showHint("上线失败，请检查校园网账号或手动登录");
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (context) => CampusNetLoginPage(mode: CampusNetLoginMode.manual, initialUsername: _campusNetAccount),
        ));
        if (!mounted) return;
        await _loadCampusNetStatus();
        break;
    }
  }

  Future<void> _openOverview() async {
    final token = await CampusNetCredentials.readToken();
    if (!mounted) return;
    if (token.isEmpty) return;
    final current = await CampusNetCredentials.currentAccount();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (context) => CampusNetOverviewPage(
        token: token,
        account: current?.username ?? '校园网',
      ),
    ));
    if (!mounted) return;
    await _loadCampusNetStatus();
  }

  void _showHint(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text), duration: Duration(seconds: 2)),
    );
  }

  Widget _buildCampusNetCard() {
    final String label;
    final Color color;
    final IconData icon;
    final String actionText;
    final bool showAction;
    switch (_campusNetStatus) {
      case CampusNetLocalStatus.online:
        label = "校园网已上线";
        color = Colors.green;
        icon = Remix.wifi_line;
        actionText = "管理";
        showAction = true;
        break;
      case CampusNetLocalStatus.campusUnverified:
        label = "已连校园网 · 未上线";
        color = Colors.orange;
        icon = Remix.wifi_off_line;
        actionText = "上线本机";
        showAction = true;
        break;
      case CampusNetLocalStatus.unconnected:
        label = "未连接校园网";
        color = readTextColor2();
        icon = Remix.wifi_off_line;
        actionText = "上线本机";
        showAction = true; // 允许尝试上线（非校园网时会由登录流程提示）
        break;
      case CampusNetLocalStatus.unknown:
        label = "网络状态未知";
        color = readTextColor2();
        icon = Remix.wifi_line;
        actionText = "上线本机";
        showAction = true;
        break;
    }
    final hasSaved = _campusNetAccount != null && _campusNetAccount!.isNotEmpty;
    final String subtitle;
    switch (_campusNetStatus) {
      case CampusNetLocalStatus.online:
        subtitle = hasSaved ? "账号 $_campusNetAccount · 点击可切换账号" : "本机已加入在线设备";
        break;
      case CampusNetLocalStatus.campusUnverified:
        subtitle = hasSaved
            ? "账号 $_campusNetAccount，点击上线本机"
            : "点击上线本机，需要先完成一次登录";
        break;
      case CampusNetLocalStatus.unconnected:
        subtitle = "请先连接校园网 WiFi，再点击上线";
        break;
      case CampusNetLocalStatus.unknown:
        subtitle = "点击重新检测并尝试上线本机";
        break;
    }
    return GestureDetector(
      onTap: _campusNetConnecting ? null : _onCampusNetTap,
      child: Container(
        margin: EdgeInsets.fromLTRB(16, 8, 16, 0),
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: readCardBackgroundColor(),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: readTextColor())),
                  SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: readTextColor2())),
                ],
              ),
            ),
            _campusNetConnecting
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: readColor())),
                      SizedBox(width: 6),
                      Text("上线中…", style: TextStyle(fontSize: 12, color: readTextColor2())),
                    ],
                  )
                : Text(
                    actionText,
                    style: TextStyle(
                      fontSize: 13,
                      color: showAction ? readColor() : readTextColor2(),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppData.homeContext = context;
    double width = MediaQuery.of(context).size.width;
    // print("HomePage create");
    return CustomScrollView(
      controller: scrollController,
      physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        HomePageTopNavigationBar(context),
        SliverToBoxAdapter(
            child: Container(
          width: double.infinity,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            verticalDirection: VerticalDirection.down,
            textDirection: TextDirection.ltr,
            children: [
              InkWell(
                onTap: () {
                  eventBus.fire(SetPageIndex(index: 1));
                  eventBus.fire(ReloadSchedulePageState());
                },
                child: HomePageSemesterProgressCard(),
              ),
              _buildCampusNetCard(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                mainAxisSize: MainAxisSize.max,
                children: [
                  GestureDetector(
                    onTapCancel: () {
                      animationControllerForLeftCard.reverse();
                    },
                    onTapUp: (d) {
                      Future.delayed(Duration(milliseconds: 100), () {
                        if (!AppData.isLoggedIn) {
                          Navigator.of(context).push(MaterialPageRoute(builder: (context) => LoginPage()));
                        } else {
                          refresh();
                        }
                        animationControllerForLeftCard.reverse();
                      });
                    },
                    onTapDown: (d) {
                      animationControllerForLeftCard.forward();
                    },
                    child: Container(
                      margin: EdgeInsets.fromLTRB(0, 8, 4, 16),
                      height: 110,
                      width: width / 3 - 48 / 3,
                      decoration: BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(12.0)), color: animationForLeftCard.value),
                      child: Stack(
                        children: [
                          Align(
                            child: Container(
                              margin: HomePageCardsState.iconMargin,
                              child: RefreshIconWidgetDynamic(key: iconKey),
                            ),
                          ),
                          Align(
                            child: Container(
                              margin: HomePageCardsState.textMargin,
                              child: Text(
                                HomePageCardsState.iconTexts[0],
                                style: TextStyle(color: readHomePageSmallCardTextColor()),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTapCancel: () {
                      animationControllerForCenterCard.reverse();
                    },
                    onTapUp: (d) {
                      Future.delayed(Duration(milliseconds: 100), () {
                        if (!AppData.isLoggedIn) {
                          Navigator.of(context).push(MaterialPageRoute(builder: (context) => LoginPage()));
                        } else {
                          Navigator.of(context).push(MaterialPageRoute(builder: (context) => ScoreQueryPage()));
                        }
                        animationControllerForCenterCard.reverse();
                      });
                    },
                    onTapDown: (d) {
                      animationControllerForCenterCard.forward();
                    },
                    child: Container(
                      margin: EdgeInsets.fromLTRB(4, 8, 4, 16),
                      height: 110,
                      width: width / 3 - 48 / 3,
                      decoration: BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(12.0)), color: animationForCenterCard.value),
                      child: Stack(
                        children: [
                          Align(
                            child: Container(
                              margin: HomePageCardsState.iconMargin,
                              child: Icon(
                                HomePageCardsState.icons[1],
                                color: readColor(),
                                size: HomePageCardsState.iconSize,
                              ),
                            ),
                          ),
                          Align(
                            child: Container(
                              margin: HomePageCardsState.textMargin,
                              child: Text(HomePageCardsState.iconTexts[1], style: TextStyle(color: readHomePageSmallCardTextColor())),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  GestureDetector(
                    onTapCancel: () {
                      animationControllerForRightCard.reverse();
                    },
                    onTapUp: (d) {
                      Future.delayed(Duration(milliseconds: 100), () {
                        if (!AppData.isLoggedIn) {
                          Navigator.of(context).push(MaterialPageRoute(builder: (context) => LoginPage()));
                        } else {
                          Navigator.of(context).push(MaterialPageRoute(builder: (context) => ExamQueryPage()));
                        }
                        animationControllerForRightCard.reverse();
                      });
                    },
                    onTapDown: (d) {
                      animationControllerForRightCard.forward();
                    },
                    child: Container(
                      margin: EdgeInsets.fromLTRB(4, 8, 0, 16),
                      height: 110,
                      width: width / 3 - 48 / 3,
                      decoration: BoxDecoration(borderRadius: BorderRadius.all(Radius.circular(12.0)), color: animationForRightCard.value),
                      child: Stack(
                        children: [
                          Align(
                            child: Container(
                              margin: HomePageCardsState.iconMargin,
                              child: Icon(
                                HomePageCardsState.icons[2],
                                color: readColor(),
                                size: HomePageCardsState.iconSize,
                              ),
                            ),
                          ),
                          Align(
                            child: Container(
                              margin: HomePageCardsState.textMargin,
                              child: Text(HomePageCardsState.iconTexts[2], style: TextStyle(color: readHomePageSmallCardTextColor())),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              // ExamsTipsBar(),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(todayScheduleTitle, style: tomorrowAndTodayTextStyle()),
              ),
            ],
          ),
        )),
        TodayCourseList(),
        SliverToBoxAdapter(
            child: Container(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Align(alignment: Alignment.centerLeft, child: Text(tomorrowScheduleTitle, style: tomorrowAndTodayTextStyle())),
        )),
        TomorrowCourseList(),
        !AppData.isLoggedIn ? _LoginTip() : SliverToBoxAdapter(child: Center()),
      ],
    );
  }
}

class _LoginTip extends StatelessWidget {
  _LoginTip({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Center(
        child: TextButton(
          onPressed: () {
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => LoginPage(),
              ),
            );
          },
          child: Text(
            "请先登录",
            style: TextStyle(color: readColor()),
          ),
        ),
      ),
    );
  }
}

// (旧三态枚举已由 CampusNetLocalStatus 取代)
