import 'package:glutassistantn/common/log.dart';
import 'package:material_ui/material_ui.dart';
import 'package:remixicon/remixicon.dart';
import 'package:restart_app/restart_app.dart';

import '/common/io.dart';
import '/common/style.dart';
import '/pages/timeManager.dart';
import '/widget/bars.dart';
import '../common/campusNet.dart';
import '../config.dart';
import '../data.dart';
import '../widget/cards.dart';
import '../widget/lists.dart';
import 'layout.dart';
import 'mine.dart';

List<DropdownMenuItem<String>> _DropdownMenuColorItems() {
  List<DropdownMenuItem<String>> widgets = [];
  for (var color in colorTexts) {
    widgets.add(DropdownMenuItem(
        child: Text(
          color,
          style: TextStyle(color: readColor(color)),
        ),
        value: color));
  }
  return widgets;
}

class SettingPage extends StatefulWidget {
  SettingPage({Key? key}) : super(key: key);

  @override
  State<SettingPage> createState() => _SettingPageState();
}

class _SettingPageState extends State<SettingPage> with WidgetsBindingObserver {
  bool isExpanded = false;

  /// 校园网自动联网开关（null=加载中，按开启展示）。
  bool? _campusNetAutoConnect;

  @override
  void initState() {
    super.initState();
    CampusNetCredentials.readAutoConnect().then((enabled) {
      if (mounted) setState(() => _campusNetAutoConnect = enabled);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: readBackgroundColor(),
      body: Container(
        margin: EdgeInsets.fromLTRB(0, 0, 0, 0),
        child: CustomScrollView(
          physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            TopNavigationBar(
                "设置",
                InkWell(
                  child: Icon(
                    Remix.close_line,
                    size: 24,
                    color: readTextColor(),
                  ),
                  onTap: () {
                    Navigator.of(context).pop();
                  },
                ),
                readBackgroundColor(),
                readTextColor()),
            SliverToBoxAdapter(
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Column(
                  textDirection: TextDirection.ltr,
                  children: [
                    OptionsCard(
                      child: Column(
                        children: [
                          _SettingItem(
                            Remix.calendar_line,
                            "当前学年",
                            Text(
                              AppData.year.toString(),
                              style: TextStyle(
                                color: readColor(),
                              ),
                            ),
                          ),
                          ColumnGap(),
                          _SettingItem(
                            Remix.mickey_line,
                            "当前学期",
                            Text(
                              AppData.semester,
                              style: TextStyle(
                                color: readColor(),
                              ),
                            ),
                          ),
                          ColumnGap(),
                          _SettingItem(
                            Remix.game_line,
                            "当前周数",
                            Text(
                              AppData.week.toString(),
                              style: TextStyle(
                                color: readColor(),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ColumnGap(16),
                    OptionsCard(
                      child: Column(children: [
                        _SettingItem(
                          Remix.palette_line,
                          "主题颜色",
                          Builder(
                            builder: (BuildContext context) {
                              return DropdownButton<String>(
                                value: AppData.theme,
                                icon: Icon(
                                  Remix.arrow_down_s_line,
                                  size: 18,
                                ),
                                enableFeedback: true,
                                iconEnabledColor: readColor(),
                                elevation: 0,
                                items: _DropdownMenuColorItems(),
                                underline: Container(),
                                onChanged: (value) {
                                  setState(() {
                                    AppData.theme = value!;
                                  });
                                  AppData.isDarkTheme = value == "dark";
                                  writeConfig();
                                  eventBus.fire(SetPageIndex());
                                  eventBus.fire(UpdateAppThemeState());
                                  Navigator.pushAndRemoveUntil(
                                    context,
                                    AppRouter(Layout()),
                                        (route) => false,
                                  );
                                },
                              );
                            },
                          ),
                        ),
                        ColumnGap(),
                        _SettingItem(Remix.apps_2_line, "程序生命", Builder(builder: (BuildContext context) {
                          return DropdownButton<int>(
                            icon: Icon(
                              Remix.arrow_down_s_line,
                              size: 18,
                            ),
                            enableFeedback: true,
                            // style: TextStyle(color: readColor()),
                            iconEnabledColor: readColor(),
                            elevation: 0,
                            hint: Text(
                              AppData.programBackendSurvivalThreshold.toString() + "分钟",
                              style: TextStyle(color: readColor(), fontSize: 14),
                            ),
                            items: _ProgramBackendSurvivalThresholdItemList(),
                            underline: Container(height: 0),
                            onChanged: (value) {
                              setState(() {
                                AppData.programBackendSurvivalThreshold = value!;
                              });
                              writeConfig();
                            },
                          );
                        })),
                        ColumnGap(),
                        _SettingItem(
                          Remix.wifi_line,
                          "校园网自动联网",
                          // 加载中（null）不渲染开关，避免"实际关闭却先显示开启"的闪烁。
                          _campusNetAutoConnect == null
                              ? Text("读取中…", style: TextStyle(fontSize: 14, color: readTextColor2()))
                              : Switch(
                                  value: _campusNetAutoConnect!,
                                  activeThumbColor: Colors.white,
                                  activeTrackColor: readColor(),
                                  onChanged: (value) async {
                                    await CampusNetCredentials.writeAutoConnect(value);
                                    if (mounted) setState(() => _campusNetAutoConnect = value);
                                  },
                                ),
                        ),
                        ColumnGap(),
                        _SettingItem(
                          Remix.timer_2_line,
                          "小节时间",
                          Builder(
                            builder: (BuildContext context) {
                              return DropdownButton<bool>(
                                icon: Icon(
                                  Remix.arrow_down_s_line,
                                  size: 18,
                                ),
                                enableFeedback: true,
                                // style: TextStyle(color: readColor()),
                                iconEnabledColor: readColor(),
                                elevation: 0,
                                hint: Text(
                                  AppData.showLessonTimeInList ? "显示" : "隐藏",
                                  style: TextStyle(color: readColor(), fontSize: 14),
                                ),
                                items: [
                                  DropdownMenuItem(
                                      child: Text(
                                        "显示",
                                        style: TextStyle(fontSize: 14),
                                      ),
                                      value: true),
                                  DropdownMenuItem(
                                      child: Text(
                                        "隐藏",
                                        style: TextStyle(fontSize: 14),
                                      ),
                                      value: false)
                                ],
                                underline: Container(height: 0),
                                onChanged: (value) {
                                  setState(() {
                                    AppData.showLessonTimeInList = value!;
                                  });
                                  eventBus.fire(ReloadTodayListState());
                                  writeConfig();
                                },
                              );
                            },
                          ),
                        ),
                        ColumnGap(),
                        _SettingItem(
                          Remix.calendar_2_line,
                          "课表日期",
                          Builder(
                            builder: (BuildContext context) {
                              return DropdownButton<bool>(
                                icon: Icon(
                                  Remix.arrow_down_s_line,
                                  size: 18,
                                ),
                                enableFeedback: true,
                                // style: TextStyle(color: readColor()),
                                iconEnabledColor: readColor(),
                                elevation: 0,
                                hint: Text(
                                  AppData.showDayByWeekDay ? "显示" : "隐藏",
                                  style: TextStyle(color: readColor(), fontSize: 14),
                                ),
                                items: [
                                  DropdownMenuItem(
                                      child: Text(
                                        "显示",
                                        style: TextStyle(fontSize: 14),
                                      ),
                                      value: true),
                                  DropdownMenuItem(
                                      child: Text(
                                        "隐藏",
                                        style: TextStyle(fontSize: 14),
                                      ),
                                      value: false)
                                ],
                                underline: Container(height: 0),
                                onChanged: (value) {
                                  setState(() {
                                    AppData.showDayByWeekDay = value!;
                                  });
                                  writeConfig();
                                  eventBus.fire(ReloadSchedulePageState());
                                },
                              );
                            },
                          ),
                        ),
                        ColumnGap(),
                        _SettingItem(Remix.exchange_2_line, "调课补课", Builder(builder: (BuildContext context) {
                          return DropdownButton<bool>(
                            icon: Icon(
                              Remix.arrow_down_s_line,
                              size: 18,
                            ),
                            enableFeedback: true,
                            // style: TextStyle(color: readColor()),
                            iconEnabledColor: readColor(),
                            elevation: 0,
                            hint: Text(
                              AppData.showScheduleChange ? "显示" : "隐藏",
                              style: TextStyle(color: readColor(), fontSize: 14),
                            ),
                            items: [
                              DropdownMenuItem(
                                  child: Text(
                                    "显示",
                                    style: TextStyle(fontSize: 14),
                                  ),
                                  value: true),
                              DropdownMenuItem(
                                  child: Text(
                                    "隐藏",
                                    style: TextStyle(fontSize: 14),
                                  ),
                                  value: false)
                            ],
                            underline: Container(height: 0),
                            onChanged: (value) {
                              setState(() {
                                AppData.showScheduleChange = value!;
                              });
                              writeConfig();
                              ScaffoldMessenger.of(context).removeCurrentSnackBar();
                              ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "记得刷新一下课表噢!", 1));
                            },
                          );
                        })),
                        ColumnGap(),
                        _SettingItem(Remix.cloud_line, "数据来源", Builder(builder: (BuildContext context) {
                          return DropdownButton<bool>(
                            icon: Icon(
                              Remix.arrow_down_s_line,
                              size: 18,
                            ),
                            enableFeedback: true,
                            // style: TextStyle(color: readColor()),
                            iconEnabledColor: readColor(),
                            elevation: 0,
                            hint: Text(
                              AppData.usePersonalScheduleData ? "个人课表" : "班级课表",
                              style: TextStyle(color: readColor(), fontSize: 14),
                            ),
                            items: [
                              DropdownMenuItem(
                                  child: Text(
                                    "个人课表",
                                    style: TextStyle(fontSize: 14),
                                  ),
                                  value: true),
                              DropdownMenuItem(
                                  child: Text(
                                    "班级课表",
                                    style: TextStyle(fontSize: 14),
                                  ),
                                  value: false)
                            ],
                            underline: Container(height: 0),
                            onChanged: (value) {
                              setState(() {
                                AppData.usePersonalScheduleData = value!;
                              });
                              writeConfig();
                              ScaffoldMessenger.of(context).removeCurrentSnackBar();
                              ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "记得刷新一下课表噢!", 1));
                            },
                          );
                        })),
                      ]),
                    ),
                    ColumnGap(16),
                    OptionsCard(
                      child: Column(
                        children: [
                          InkWell(
                            onTap: () {
                              Navigator.of(context).push(MaterialPageRoute(builder: (context) => TimeManagePage()));
                            },
                            child: LinkItem(
                                Remix.timer_line, EdgeInsets.fromLTRB(16, 14, 0, 14), "课节时间", readColor()),
                          ),
                          ColumnGap(),
                          InkWell(
                            onTap: () async {
                              ScaffoldMessenger.of(context).removeCurrentSnackBar();
                              ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(2, "准备文件中...", 4));
                              Log.shareLogFile();
                            },
                            child: LinkItem(
                                Remix.bug_line, EdgeInsets.fromLTRB(16, 14, 0, 14), "导出日志", readColor()),
                          ),
                          ColumnGap(),
                          // InkWell(
                          //   onTap: () {
                          //     Navigator.of(context).push(MaterialPageRoute(builder: (context) => ScheduleManagePage()));
                          //   },
                          //   child: mineItem(Remix.edit_box_line, EdgeInsets.fromLTRB(16, 14, 0, 14), "课程管理", readColor()),
                          // ),
                          Theme(
                            data: Theme.of(context).copyWith(
                              splashColor: Colors.transparent,
                              highlightColor: Colors.transparent,
                              hoverColor: Colors.transparent,
                            ),
                            child:
                            ExpansionTile(
                              shape: RoundedRectangleBorder(
                                side: BorderSide.none,
                              ),
                              collapsedShape: RoundedRectangleBorder(
                                side: BorderSide.none,
                              ),
                              onExpansionChanged: (e) {
                                setState(() {
                                  isExpanded = !isExpanded;
                                });
                              },
                              collapsedIconColor: readArrowIconColor(),
                              iconColor: Colors.redAccent,
                              tilePadding: EdgeInsets.fromLTRB(0, 0, 0, 0),
                              title: Row(
                                children: [
                                  Icon(isExpanded ? Remix.alarm_warning_line : Remix.delete_bin_2_line,
                                      color: isExpanded ? Colors.redAccent : readColor()),
                                  Container(
                                    padding: EdgeInsets.fromLTRB(16, 14, 0, 14),
                                    child: Text(
                                      "清除数据",
                                      style:
                                      TextStyle(fontSize: 16, color: isExpanded ? Colors.redAccent : readTextColor()),
                                    ),
                                  )
                                ],
                              ),
                              children: <Widget>[
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      "此操作不可逆",
                                      style: TextStyle(
                                        color: isExpanded ? Colors.redAccent : Colors.black,
                                      ),
                                    ),
                                    TextButton(
                                      style: buttonStyle(),
                                      onPressed: () {
                                        clear();
                                      },
                                      child: Text(
                                        "确定清除",
                                        style: TextStyle(
                                          color: isExpanded ? Colors.redAccent : Colors.black,
                                        ),
                                      ),
                                    )
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    ColumnGap(16),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void clear() async {
    await clearAll();
    Restart.restartApp();
    // eventBus.fire(ReloadTodayListState());
    // eventBus.fire(ReloadTomorrowListState());
    // await Global.todayCourseListKey.currentState!.reloadState();
    // await Global.tomorrowCourseListKey.currentState!.reloadState();
    // eventBus.fire(SetPageIndex());
    // Navigator.pushAndRemoveUntil(
    //   context,
    //   MaterialPageRoute(
    //     builder: (context) => DataPreloadPage(),
    //   ),
    //   (route) => false,
    // );
  }
}

Widget _SettingItem(IconData icon, String title, Widget rightWidget) {
  return Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Row(
        children: [
          Icon(
            icon,
            color: readColor(),
          ),
          Container(
            padding: EdgeInsets.fromLTRB(16, 14, 0, 14),
            child: Text(
              title,
              style: TextStyle(fontSize: 16, color: readTextColor()),
            ),
          )
        ],
      ),
      rightWidget
    ],
  );
}

List<DropdownMenuItem<String>>? yearList(int type) {
  final int year = AppData.year;
  List<DropdownMenuItem<String>>? list = [];
  if (type == 0) {
    list.add(
      DropdownMenuItem(child: Text("全部"), value: "全部"),
    );
  } else {
    list.add(DropdownMenuItem(child: Text((year + 1).toString()), value: (year + 1).toString()));
  }

  for (int i = year; i > year - 5; i--) {
    list.add(DropdownMenuItem(child: Text(i.toString()), value: i.toString()));
  }
  return list;
}

List<DropdownMenuItem<int>> _ProgramBackendSurvivalThresholdItemList() {
  List<DropdownMenuItem<int>> list = [];
  Map<String, int> cache = const {"5分钟": 5, "10分钟": 10, "20分钟": 20, "40分钟": 40, "不限": -1};

  cache.forEach((key, value) {
    list.add(DropdownMenuItem(
        child: Text(
          key,
          style: TextStyle(fontSize: 14),
        ),
        value: value));
  });
  return list;
}
