import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:glutassistantn/common/log.dart';
import 'package:glutassistantn/pages/layout.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:workmanager/workmanager.dart';

import 'common/io.dart';
import 'common/noRipple.dart';
import 'common/service.dart';
import 'config.dart';
import 'data.dart';

void main() async {
  // Sentry DSN 由构建期 --dart-define=SENTRY_DSN 注入（build_release 脚本负责）。
  // 缺失时（如未走发布脚本的构建）必须跳过 Sentry：SDK 在 dsn 为 null 且
  // 提供了 appRunner 时会直接抛 ArgumentError('DSN is required.')，
  // 导致 run() 永不执行、App 永远停在开屏页。
  const String sentryDsn = String.fromEnvironment('SENTRY_DSN');

  Future<void> run() async {
    WidgetsFlutterBinding.ensureInitialized();
    Workmanager().initialize(callbackDispatcher);
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(statusBarColor: Colors.transparent));
    if (!AppData.isReleaseMode) {
      await dotenv.load(fileName: ".env");
      writeConfig2(dotenv.env['CONFIG']!);
    }

    print("start...");
    await readConfig();
    await readDeviceInfo();
    AppData.isDarkTheme = AppData.theme == "dark";
    AppData.isLoggedIn = AppData.studentId != "";
    runApp(App());
  }

  if (AppData.isReleaseMode && sentryDsn.isNotEmpty) {
    runZoned(() {
      SentryFlutter.init((options) {
        options.dsn = sentryDsn;
        options.tracesSampleRate = 1.0;
        // ignore: experimental_member_use
        options.profilesSampleRate = 1.0;
        options.replay.onErrorSampleRate = 1.0;
        options.replay.sessionSampleRate = 1.0;
        options.beforeSend = (SentryEvent event, Hint? hint) {
          final isRealError = event.throwable != null || (event.exceptions?.isNotEmpty ?? false);
          if (isRealError) {
            final errorMessage = event.throwable.toString();
            print("意外错误: $errorMessage");
            eventBus.fire(ErrorEvent("意外错误"));
          }
          return event;
        };
      }, appRunner: run);
    }, zoneSpecification: new ZoneSpecification(print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
      parent.print(zone, line);
      Log.record(line);
    }));
  } else if (AppData.isReleaseMode) {
    // 发布模式但未注入 DSN：跳过 Sentry，直接启动（保持 release 的 print 落盘行为）。
    runZoned(run, zoneSpecification: new ZoneSpecification(print: (Zone self, ZoneDelegate parent, Zone zone, String line) {
      parent.print(zone, line);
      Log.record(line);
    }));
  } else {
    run();
  }
}

class App extends StatefulWidget {
  App({Key? key}) : super(key: key);

  static void refreshApp(BuildContext context) {
    context.findAncestorStateOfType<_AppState>()?.restartApp();
  }

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  Key appKey = UniqueKey();
  late StreamSubscription<UpdateAppThemeState> eventBusListener;
  Color labelTextColor = readTextColor();
  Color selectedLabelTextColor = readColor();
  PageTransitionsBuilder pageTransitionsBuilder() =>
      FadeForwardsPageTransitionsBuilder(backgroundColor: readBackgroundColor());

  void restartApp() {
    setState(() {
      appKey = UniqueKey(); // 重新生成 Key，触发整个应用重建
    });
  }

  @override
  void initState() {
    // TODO: implement initState
    super.initState();
    setSystemNavigationBarColor(readBackgroundColor());

    eventBusListener = eventBus.on<UpdateAppThemeState>().listen((event) {
      print("更换主题");
      setSystemNavigationBarColor(readCardBackgroundColor());
      setState(() {
        labelTextColor = readTextColor();
        selectedLabelTextColor = readColor();
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
        key: appKey,
        scaffoldMessengerKey: scaffoldMessengerKey,
        debugShowCheckedModeBanner: false,
        navigatorObservers: [PageStackObserver()],
        scrollBehavior: NoGlowScrollBehavior(),
        theme: ThemeData(
          useMaterial3: false,
          pageTransitionsTheme: PageTransitionsTheme(
            builders: {
              TargetPlatform.android:
                  canEnableOnBackInvokedCallback() ? PredictiveBackPageTransitionsBuilder() : pageTransitionsBuilder(),
            },
          ),
          navigationBarTheme: NavigationBarThemeData(
            labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>(
              (states) {
                if (states.contains(WidgetState.selected)) {
                  return TextStyle(color: selectedLabelTextColor);
                }
                return TextStyle(color: labelTextColor);
              },
            ),
          ),
        ),
        title: AppConfig.appTitle,
        home: DataPreloadPage());
  }

  @override
  void dispose() {
    // TODO: implement dispose
    super.dispose();
    eventBusListener.cancel();
  }
}
