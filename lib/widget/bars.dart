// 引入 eventBus 包文件
import 'dart:async';

import 'package:badges/badges.dart' as badges;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_swiper_view/flutter_swiper_view.dart';
import 'package:glutassistantn/widget/lists.dart';
import 'package:remixicon/remixicon.dart';

import '/config.dart';
import '/pages/setting.dart';
import '../common/get.dart';
import '../common/style.dart';
import '../data.dart';
import 'dialog.dart';
import 'icons.dart';

SliverAppBar HomePageTopNavigationBar(BuildContext context) {
  return SliverAppBar(
    pinned: true,
    collapsedHeight: 56.00,
    primary: true,
    backgroundColor: readBackgroundColor(),
    stretch: true,
    expandedHeight: 125.0,
    elevation: 0.3,
    automaticallyImplyLeading: false,
    flexibleSpace: FlexibleSpaceBar(
        title: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "今日一览",
              style: TextStyle(
                color: readTextColor(),
              ),
            ),
            InkWell(
              child: Icon(
                Remix.more_fill,
                size: 24,
                color: readTextColor(),
              ),
              onTap: () {
                Navigator.of(context).push(MaterialPageRoute(builder: (context) => SettingPage()));
              },
            )
          ],
        ),
        titlePadding: EdgeInsets.fromLTRB(16, 0, 16, 12)),
  );
}

SliverAppBar TopNavigationBar(String title, [dynamic inkWell = const Text(""), backgroundColor = Colors.white, textColor = Colors.black, double shadowSize = 0.3]) {
  return SliverAppBar(
    pinned: true,
    shadowColor: backgroundColor,
    collapsedHeight: 56.00,
    primary: true,
    backgroundColor: backgroundColor,
    stretch: true,
    expandedHeight: 125.0,
    elevation: shadowSize,
    automaticallyImplyLeading: false,
    flexibleSpace: FlexibleSpaceBar(
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            (title),
            style: TextStyle(
              color: textColor,
            ),
          ),
          inkWell,
        ],
      ),
      titlePadding: EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
  );
}

SliverAppBar TopNavigationBarWithTipIcon(String title,
    [dynamic inkWell = const Text(""), Function()? onPressed, backgroundColor = Colors.white, textColor = Colors.black, double shadowSize = 0.3]) {
  return SliverAppBar(
    pinned: true,
    shadowColor: backgroundColor,
    collapsedHeight: 56.00,
    primary: true,
    backgroundColor: backgroundColor,
    stretch: true,
    expandedHeight: 125.0,
    elevation: shadowSize,
    automaticallyImplyLeading: false,
    flexibleSpace: FlexibleSpaceBar(
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Text(
                title,
                style: TextStyle(color: textColor),
              ),
              SizedBox(
                height: 28,
                width: 28,
                child: Container(
                  margin: EdgeInsets.only(top: 4),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 12,
                    icon: const Icon(Remix.information_line, color: Colors.white),
                    onPressed: onPressed,
                  ),
                ),
              )
            ],
          ),
          inkWell,
        ],
      ),
      titlePadding: EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
  );
}

class ScheduleTopBar extends StatefulWidget {
  ScheduleTopBar({Key? key}) : super(key: key);

  @override
  State<StatefulWidget> createState() => ScheduleTopBarState();
}

class ScheduleTopBarState extends State<ScheduleTopBar> {
  int week = weekInt(exclusionZero: true);

  void back() {
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(3, "回到当前!", 1));
    eventBus.fire(ReloadSchedulePageState());
  }

  String date() {
    DateTime d = DateTime.now();
    return "${d.year}-${d.month}-${d.day}";
  }

  List<String> months = [
    'January', // 1月
    'February', // 2月
    'March', // 3月
    'April', // 4月
    'May', // 5月
    'June', // 6月
    'July', // 7月
    'August', // 8月
    'September', // 9月
    'October', // 10月
    'November', // 11月
    'December' // 12月
  ];

  String month() {
    String weekText = "Week $week";
    if (AppData.startSchoolSoon) {
      return "Next semester, $weekText";
    }
    if (AppData.showDayByWeekDay) {
      int difference = week - AppData.week;
      return months[DateTime.now().add(Duration(days: difference * 7)).month - 1] + ", $weekText";
    }
    return weekText;
  }

  @override
  Widget build(BuildContext context) {
    return AppBar(
      automaticallyImplyLeading: false,
      elevation: 0.3,
      backgroundColor: readBackgroundColor(),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          InkWell(
            child: Text(
              month(),
              style: TextStyle(color: readTextColor()),
            ),
            onTap: () {
              back();
            },
          ),
          !AppData.startSchoolSoon
              ? InkWell(
                  child: Row(
                    children: [
                      Text(
                        date(),
                        style: TextStyle(color: readTextColor(), fontSize: 14),
                      ),
                      goCurrent()
                    ],
                  ),
                  onTap: () {
                    back();
                  },
                )
              : Container()
        ],
      ),
    );
  }

  void onPressed(int newWeek) {
    setState(() => week = newWeek);
  }
}

class CustomBottomNavigationBar extends StatefulWidget {
  CustomBottomNavigationBar({Key? key}) : super(key: key);

  @override
  _CustomBottomNavigationBarState createState() => _CustomBottomNavigationBarState();
}

class _CustomBottomNavigationBarState extends State<CustomBottomNavigationBar> {
  late StreamSubscription<SetPageIndex> eventBusListener;

  @override
  void initState() {
    super.initState();
    eventBusListener = eventBus.on<SetPageIndex>().listen((event) {
      setState(() {
        AppData.pageControl.jumpToPage(event.index);
        AppData.pageIndex = event.index;
      });
    });
  }

  @override
  void dispose() {
    eventBusListener.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // print("BottomNavBar create");
    return NavigationBar(
      // border: Border(
      //   top: BorderSide(
      //     color: Colors.white,
      //   ),
      // ),
      animationDuration: Duration(seconds: 1),
      backgroundColor: readCardBackgroundColor(),
      indicatorColor: readColorEnd(),
      shadowColor: Colors.transparent,
      selectedIndex: AppData.pageIndex,
      onDestinationSelected: (int index) {
        if (AppData.pageIndex != index) {
          AppData.pageControl.jumpToPage(index);
          AppData.pageIndex = index;
        }
        setState(() {});
      },
      destinations: [
        NavigationDestination(
          icon: Icon(
            Remix.home_3_line,
            color: readTextColor(),
          ),
          selectedIcon: Icon(
            Remix.home_3_fill,
            color: readColor(),
          ),
          label: "一览",
        ),
        NavigationDestination(
          icon: Icon(
            Remix.calendar_todo_line,
            color: readTextColor(),
          ),
          selectedIcon: Icon(
            Remix.calendar_todo_fill,
            color: readColor(),
          ),
          label: "课表",
        ),
        NavigationDestination(
          selectedIcon: badges.Badge(
            // animationType: BadgeAnimationType.scale,
            showBadge: AppData.hasNewVersion,
            badgeContent: Text(
              "1",
              style: TextStyle(color: Colors.white),
            ),
            child: Icon(
              Remix.emotion_happy_fill,
              color: readColor(),
            ),
          ),
          icon: badges.Badge(
            // animationType: BadgeAnimationType.scale,
            showBadge: AppData.hasNewVersion,
            badgeContent: Text(
              "1",
              style: TextStyle(color: Colors.white),
            ),
            child: Icon(
              Remix.emotion_happy_line,
              color: readTextColor(),
            ),
          ),
          label: "我的",
        ),
      ],
    );
  }
}

class ExamsTipsBar extends StatefulWidget {
  @override
  State<StatefulWidget> createState() => ExamsTipsBarState();
}

class ExamsTipsBarState extends State<ExamsTipsBar> {
  @override
  void initState() {
    // TODO: implement initState
    super.initState();
    getRecentExams();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Text("近期考试", style: tomorrowAndTodayTextStyle()),
        ),
        Container(
          margin: EdgeInsets.fromLTRB(0, 16, 0, 16),
          height: 150,
          child: new Swiper(
            itemBuilder: (BuildContext context, int index) {
              return Container(
                padding: EdgeInsets.fromLTRB(16, 16, 16, 16),
                decoration: BoxDecoration(
                  color: readColorBegin(),
                  borderRadius: BorderRadius.all(
                    Radius.circular(12.0),
                  ),
                ),
                child: Stack(
                  children: [
                    Align(
                      alignment: Alignment.bottomRight,
                      child: Container(
                        child: Text(
                          "大",
                          style: TextStyle(fontSize: 128, color: Color(0x66f1f1f1)),
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          courseLongText2Short("大学英语(二)"),
                          style: TextStyle(fontSize: 20, color: readColor()),
                        ),
                        SizedBox(
                          height: 8,
                        ),
                        Text(
                          "教师: ",
                          style: TextStyle(color: Colors.black54),
                        ),
                        Text(
                          "地点: ",
                          style: TextStyle(color: Colors.black54),
                        ),
                        Text(
                          "时间: ",
                          style: TextStyle(color: Colors.black54),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
            itemCount: 1,
            viewportFraction: 0.8,
            scale: 0.9,
          ),
        ),
      ],
    );
  }
}

SnackBar CustomSnackBar(int type, String text, [int duration = 2, double margin = 100]) {
  Widget LeftIcon() {
    if (type == 0)
      return Icon(
        Remix.error_warning_line,
        color: Colors.red,
      );
    if (type == 1)
      return Icon(
        Remix.checkbox_circle_line,
        color: Colors.green,
      );
    if (type == 2)
      return Icon(
        Remix.link,
        color: Colors.blue,
      );
    return Icon(
      Remix.star_smile_line,
      color: randomColors2(),
    );
  }

  return SnackBar(
    margin: EdgeInsets.fromLTRB(margin, 0, margin, 50),
    padding: EdgeInsets.all(12),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(50.0),
    ),
    elevation: 0,
    duration: Duration(seconds: duration),
    content: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        LeftIcon(),
        Padding(
          padding: EdgeInsets.only(bottom: 2, right: 4),
          child: Text(
            text,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    ),
    behavior: SnackBarBehavior.floating,
  );
}

SnackBar CustomSnackBarWithAction(bool result, String text, BuildContext context, Function callback, {int duration = 2, bool isDialogCallback = true}) {
  Widget LeftIcon() {
    return result
        ? Icon(
            Remix.checkbox_circle_line,
            color: Colors.green,
          )
        : Icon(
            Remix.error_warning_line,
            color: Colors.red,
          );
  }

  return SnackBar(
      elevation: 0,
      margin: EdgeInsets.fromLTRB(100, 0, 100, 50),
      padding: EdgeInsets.fromLTRB(12, 12, 16, 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(50.0),
      ),
      duration: Duration(seconds: duration),
      content: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          LeftIcon(),
          InkWell(
            highlightColor: Colors.transparent, // 透明色
            splashColor: Colors.transparent, // 透明色
            onTap: () {
              if (isDialogCallback) {
                showCaptchaDialog(context, callback);
              } else {
                callback();
              }
            },
            child: Text(
              text,
              style: TextStyle(color: Colors.blue),
            ),
          )
        ],
      ),
      behavior: SnackBarBehavior.floating);
}

SnackBar CustomSnackBarWithActionText(bool result, String text, String actionText, BuildContext context, Function callback,
    {int duration = 2, bool isDialogCallback = true, double margin = 100}) {
  Widget LeftIcon() {
    return result
        ? Icon(
            Remix.checkbox_circle_line,
            color: Colors.green,
          )
        : Icon(
            Remix.error_warning_line,
            color: Colors.red,
          );
  }

  return SnackBar(
      elevation: 0,
      margin: EdgeInsets.fromLTRB(margin, 0, margin, 50),
      padding: EdgeInsets.fromLTRB(12, 12, 16, 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(50.0),
      ),
      duration: Duration(seconds: duration),
      content: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          LeftIcon(),
          Padding(
            padding: EdgeInsets.only(bottom: 2, right: 4),
            child: Row(
              children: [
                Text(
                  text,
                  textAlign: TextAlign.center,
                ),
                RowGap(16),
                InkWell(
                  highlightColor: Colors.transparent, // 透明色
                  splashColor: Colors.transparent, // 透明色
                  onTap: () {
                    if (isDialogCallback) {
                      showCaptchaDialog(context, callback);
                    } else {
                      callback();
                    }
                  },
                  child: Text(
                    actionText,
                    style: TextStyle(color: Colors.blue),
                  ),
                )
              ],
            ),
          ),
        ],
      ),
      behavior: SnackBarBehavior.floating);
}
