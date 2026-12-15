import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:glutassistantn/common/log.dart';
import 'package:glutassistantn/pages/update.dart';
import 'package:home_widget/home_widget.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:workmanager/workmanager.dart';

import '/common/get.dart';
import '/common/init.dart';
import '/common/io.dart';
import '/config.dart';
import '/pages/home.dart';
import '/pages/mine.dart';
import '/pages/schedule.dart';
import '/widget/bars.dart';
import '../common/aes.dart';
import '../common/campusNet.dart';
import '../common/homeWidget.dart';
import '../data.dart';
import '../widget/dialog.dart';

class AppRouter extends PageRouteBuilder {
  final Widget widget;

  AppRouter(this.widget, [int milliseconds = 300])
      : super(
      transitionDuration: Duration(milliseconds: milliseconds),
      pageBuilder: (BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
        return widget;
      },
      transitionsBuilder: (BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
        return FadeTransition(opacity: Tween(begin: 0.0, end: 1.0).animate(CurvedAnimation(parent: animation, curve: Curves.ease)), child: child);
      });
}

class DataPreloadPage extends StatefulWidget {
  DataPreloadPage({Key? key}) : super(key: key);

  @override
  _DataPreloadPageState createState() => _DataPreloadPageState();
}

Future<void> reinitialize({refreshState = false, ignoreReadConfig = false}) async {
  if (!ignoreReadConfig) await readConfig();
  await readWeek();
  await readSchedule();
  await initTodaySchedule();
  await initTomorrowSchedule();
  if (!refreshState) return;
  eventBus.fire(ReloadSchedulePageState());
  eventBus.fire(ReloadHomePageState());
  eventBus.fire(ReloadTodayListState());
  eventBus.fire(ReloadTomorrowListState());
}

class _DataPreloadPageState extends State<DataPreloadPage> {
  void initialize() async {
    // initService();
    getPermissions();
    readPackageInfo();
    await reinitialize(ignoreReadConfig: true);
    await readCookie();
    getUpdateByEveryday();
    updateAppwidget();

    Timer(Duration(seconds: 1), () {
      setSystemNavigationBarColor(readCardBackgroundColor());
    });

    Navigator.pushAndRemoveUntil(
      context,
      AppRouter(Layout(), 2000),
          (route) => false,
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Future.delayed(Duration(milliseconds: 500), () async {
        if (AppData.startSchoolSoon) {
          await showInfoDialog(context, "学期已经结束\n\n进行刷新可以获取下学期的课表\n\n正式开学时也请手动刷新一次", title: "提示", englishTitle: "Tips");
        }

        if (AppData.hasNewVersion && AppData.canCheckImportantUpdate) {
          checkImportantUpdate();
        }
      });
    });
  }

  @override
  void initState() {
    super.initState();
    initialize();
  }

  @override
  Widget build(BuildContext context) {
    return Container(color: readBackgroundColor());
  }
}

class Layout extends StatefulWidget {
  final bool refresh;

  Layout({Key? key, this.refresh = false}) : super(key: key);

  @override
  State<Layout> createState() => _LayoutState();
}

class _LayoutState extends State<Layout> with RouteAware {
  late final AppLifecycleListener appLifecycleListener;
  bool isResumed = true;
  late StreamSubscription<ErrorEvent> eventBusListener;
  bool subscribed = false;

  /// 自上次 resumed 以来，是否真的进过后台（hidden/paused）。
  /// 下拉状态栏只是窗口失焦，Activity 仍 RESUMED，不会走到 hidden/paused。
  bool _enteredBackground = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 必须在这里订阅 RouteObserver
    // routeObserver.subscribe(this, ModalRoute.of(context)!);
  }

  @override
  void initState() {
    super.initState();
    AppData.isInitialized = true;
    appLifecycleListener = AppLifecycleListener(
      onStateChange: didChangeAppLifecycleState,
    );
    eventBusListener = eventBus.on<ErrorEvent>().listen((event) {
      if (!mounted) return;
      Future.microtask(() {
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, event.message, 4));
      });
    });

    if (AESHelper.isAvailable) {
      Sentry.configureScope((scope) {
        final encrypted = AESHelper.encryptText(getAccount());
        if (encrypted.isNotEmpty) scope.setTag("encrypted", encrypted);
      });
    }
  }

  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    print(state);
    switch (state) {
      case AppLifecycleState.resumed:
        final bool onlyFocusLoss = !_enteredBackground;
        _enteredBackground = false;
        isResumed = true;
        if (onlyFocusLoss) {
          // 只是下拉状态栏 / 系统弹窗导致的失焦，不刷新
          print("仅失焦后恢复（疑似状态栏），跳过刷新");
          return;
        }
        await reinitialize(refreshState: true);
        await updateAppwidget();
        _autoConnectCampusNet();
        break;

      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      // 真正进入后台（Home、切应用、锁屏、熄屏）
        _enteredBackground = true;
        break;

      case AppLifecycleState.inactive:
        if (!isResumed || Log.sharing) return;
        isResumed = false;
        Log.writeToFile();
        break;

      case AppLifecycleState.detached:
        isResumed = false;
        break;
    }
  }

  @override
  void dispose() {
    // 注销监听器
    appLifecycleListener.dispose();
    eventBusListener.cancel();
    // routeObserver.unsubscribe(this);

    super.dispose();
  }

  // @override
  // void didPush() {
  //   print('PageView 被 push');
  //   if (AppData.isInitialized) {
  //     setSystemNavigationBarColor(readCardBackgroundColor());
  //   }
  // }
  //
  // @override
  // void didPopNext() {
  //   print('PageView 覆盖的页面被 pop，自己重新显示');
  //   setSystemNavigationBarColor(readCardBackgroundColor());
  // }
  //
  // @override
  // void didPop() {
  //   print('PageView 被 pop');
  // }
  //
  // @override
  // void didPushNext() {
  //   print('PageView 上有新页面 push 进来');
  //   setSystemNavigationBarColor(readBackgroundColor());
  // }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: readBackgroundColor(),
      body: PageView(
        physics: NeverScrollableScrollPhysics(),
        controller: AppData.pageControl,
        children: [HomePage(refresh: widget.refresh), SchedulePage(), MinePage()],
      ),
      bottomNavigationBar: CustomBottomNavigationBar(),
    );
  }
}

Future<void> updateAppwidget() async {
  print('updateAppwidget');
  await Workmanager().cancelAll();
  await Workmanager().cancelByUniqueName("com.nano71.glutassistantn.updateHomeWidget");
  bool isAdded = await HomeWidgetUtils.isWidgetAdded();

  if (isAdded) {
    print("桌面微件已经添加");
    Workmanager().registerPeriodicTask("com.nano71.glutassistantn.updateHomeWidget", "updateHomeWidget", initialDelay: Duration(seconds: 0));
    HomeWidget.registerInteractivityCallback(backgroundCallback);
  } else {
    print("桌面微件尚未添加");
  }
}

// final RouteObserver<ModalRoute<void>> routeObserver = RouteObserver<ModalRoute<void>>();
final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

class PageStackObserver extends NavigatorObserver {
  int pageCount = 0;

  bool get isSinglePage => pageCount <= 1;

  bool isPage(Route<dynamic>? route) => route is PageRoute;

  @override
  void didPush(Route route, Route? previousRoute) {
    if (isPage(route)) {
      pageCount++;
    }
    check();
  }

  @override
  void didPop(Route route, Route? previousRoute) {
    if (isPage(route)) {
      pageCount--;
    }
    check();
  }

  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {
    if (isPage(oldRoute)) pageCount--;
    if (isPage(newRoute)) pageCount++;
    check();
  }

  check() {
    scaffoldMessengerKey.currentState?.removeCurrentSnackBar();
    if (isSinglePage)
      setSystemNavigationBarColor(readCardBackgroundColor());
    else
      setSystemNavigationBarColor(readBackgroundColor());
  }
}

/// 回前台时的静默校园网自动联网（A″）。
/// 不阻塞主流程；结果通过 eventBus 广播给主页卡片刷新。
void _autoConnectCampusNet() {
  CampusNetAutoConnect.tryConnect().then((result) {
    String status;
    switch (result) {
      case CampusNetAutoConnectResult.connected:
      case CampusNetAutoConnectResult.alreadyOnline:
        status = 'online';
        break;
      case CampusNetAutoConnectResult.inconclusive:
        status = 'unknown';
        break;
      default:
        status = 'offline';
        break;
    }
    eventBus.fire(CampusNetStatusChanged(status));
  }).catchError((_) {});
}
