import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:glutassistantn/type/course.dart';
import 'package:glutassistantn/widget/dialog.dart';
import 'package:remixicon/remixicon.dart';

import '/common/get.dart';
import '/common/comprehensiveScore.dart';
import '/pages/setting.dart';
import '/widget/bars.dart';
import '/widget/lists.dart';
import '../config.dart';
import '../data.dart';
import 'login.dart';

class ScoreQueryPage extends StatefulWidget {
  final String title;
  final int type;

  ScoreQueryPage({Key? key, this.title = "查询", this.type = 0}) : super(key: key);

  @override
  State<ScoreQueryPage> createState() => _ScoreQueryPageState();
}

class _ScoreQueryPageState extends State<ScoreQueryPage> {
  // ignore: cancel_subscriptions
  late StreamSubscription<ReloadScoreListState> eventBusListener;

  /// 综测专业学习分的展示状态与文本。
  String comprehensiveState = "none"; // none / loading / result / error / stale
  String comprehensiveText = "综测专业学习分：点击查询后显示（范围为学年内必修+限选课程）";
  /// 结果态：主行（含分数）与次行（学年/门数/学分）。
  String comprehensiveValue = "";
  String comprehensiveSubText = "";
  String comprehensiveDetail = "";
  /// 请求序号：并发计算时只采纳最新一次请求的结果。
  int comprehensiveRequestId = 0;

  @override
  void initState() {
    // TODO: implement initState
    super.initState();
    eventBusListener = eventBus.on<ReloadScoreListState>().listen((ReloadScoreListState event) async {
      await getScores().then(preprocess);
      if (AppData.isLoggedIn) {
        await loadComprehensiveScore();
      }
    });
  }

  void preprocess(value) {
    if (value is String) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(0, value, 4));
    }

    if (value is bool) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(CustomSnackBarWithAction(
        false,
        "需要验证",
        context,
        () {
          ScaffoldMessenger.of(context).removeCurrentSnackBar();
          eventBus.fire(ReloadScoreListState());
          Navigator.pop(context);
        },
        duration: 10,
      ));
    }

    if (value is List<CourseScore>) {
      if (value.isEmpty) {
        ScaffoldMessenger.of(context).removeCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "没有结果!", 5));
      } else {
        process(value);
      }
    }
  }

  @override
  void dispose() {
    eventBusListener.cancel();
    super.dispose();
  }

  process(List<CourseScore> list) {
    courseScores = list;

    double totalGradePoint = 0.0;
    double totalScore = 0.0;
    double totalCredit = 0.0;
    int totalExcluded = 0;

    for (CourseScore courseScore in list) {
      if (courseScore.courseName.contains("慕课") && courseScore.teacher == "") {
        totalExcluded++;
      } else {
        if (isContainCourse(courseScore.courseCode, courseScore.courseCategory)) {
          totalGradePoint += courseScore.gradePoint * courseScore.credit;
          totalCredit += courseScore.credit;
        }
        totalScore += courseScore.score;
      }
    }
    double scoreAverage = (list.length - totalExcluded) > 0
        ? double.parse((totalScore / (list.length - totalExcluded)).toStringAsFixed(2))
        : 0.0;
    double gradePointAverage = totalCredit > 0 ? double.parse((totalGradePoint / totalCredit).toStringAsFixed(2)) : 0.0;

    scores = [gradePointAverage, scoreAverage, 0.0];
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(1, "数据已更新!", 1));
    setState(() {});
  }

  void getData() async {
    // Global.cookie = {};
    if (!AppData.isLoggedIn) {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(CustomSnackBarWithAction(
        false,
        AppConfig.notLoggedInErrorMessage,
        context,
        () {
          Navigator.push(
              context,
              MaterialPageRoute(
                builder: (context) => LoginPage(),
              ));
        },
        duration: 10,
        isDialogCallback: true,
      ));
    } else {
      ScaffoldMessenger.of(context).removeCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(CustomSnackBar(2, "查询中...", 10));
      await getScores().then(preprocess);
      if (AppData.isLoggedIn) {
        await loadComprehensiveScore();
      }
    }
  }

  /// 查询条件变化后，旧综测分不再对应当前选择，标记为待重查。
  void markComprehensiveStale() {
    if (comprehensiveState == "none") return;
    comprehensiveState = "stale";
    comprehensiveText = "综测专业学习分：查询条件已变更，请点击查询";
    comprehensiveDetail = "";
    comprehensiveValue = "";
    comprehensiveSubText = "";
  }

  /// 按当前查询条件计算综测专业学习分。
  ///
  /// 学期选"全部"算整学年（秋+次年春），选"春"/"秋"只算对应学期。
  /// 所需学期任一查询失败或暂无成绩都不给出数字，提示数据不完整，
  /// 避免把不完整的结果当作完整分数使用。
  Future<void> loadComprehensiveScore() async {
    if (!mounted) return;
    final int requestId = ++comprehensiveRequestId;

    final String queryYear = AppData.queryYear;
    final List<ComprehensiveScoreTerm> terms = resolveComprehensiveTerms(queryYear, AppData.querySemester);
    if (terms.isEmpty) {
      setState(() {
        comprehensiveState = "none";
        comprehensiveText = "综测专业学习分：选择具体学年后可计算（范围为必修+限选课程）";
        comprehensiveDetail = "";
        comprehensiveValue = "";
        comprehensiveSubText = "";
      });
      return;
    }

    setState(() {
      comprehensiveState = "loading";
      comprehensiveText = "综测专业学习分：计算中…";
      comprehensiveDetail = "";
      comprehensiveValue = "";
      comprehensiveSubText = "";
    });

    final List results = await Future.wait(terms
        .map((term) => getComprehensiveScoreData(yearLabel: term.yearLabel, term: term.term))
        .toList());

    // 只采纳最新一次请求的结果；期间用户切换了学年/学期则整体丢弃。
    if (!mounted || requestId != comprehensiveRequestId) return;
    if (AppData.queryYear != queryYear) return;

    final List<String> failed = [];
    final List<String> missing = [];
    final List<CourseScore> courses = [];
    final Set<String> retakeCodes = {};
    for (int i = 0; i < terms.length; i++) {
      final Map? data = results[i] is Map ? results[i] : null;
      if (data == null) {
        failed.add(terms[i].label);
        continue;
      }
      final List<CourseScore> termCourses = data["courses"] as List<CourseScore>;
      if (termCourses.isEmpty) {
        missing.add(terms[i].label);
        continue;
      }
      courses.addAll(termCourses);
      retakeCodes.addAll(data["retakeCodes"] as Set<String>);
    }

    final String scope;
    switch (AppData.querySemester) {
      case "秋":
        scope = "$queryYear年秋";
        break;
      case "春":
        scope = "${(int.parse(queryYear) + 1)}年春";
        break;
      default:
        scope = "$queryYear-${(int.parse(queryYear) + 1)}学年";
        break;
    }

    if (failed.isNotEmpty || missing.isNotEmpty) {
      final List<String> reasons = [];
      if (failed.isNotEmpty) reasons.add("${failed.join("、")}查询失败");
      if (missing.isNotEmpty) reasons.add("${missing.join("、")}暂无成绩");
      setState(() {
        comprehensiveState = "error";
        comprehensiveText = "综测专业学习分：$scope数据不完整（${reasons.join("；")}），补齐后计算";
        comprehensiveDetail = _comprehensiveExplanation(scope);
        comprehensiveValue = "";
        comprehensiveSubText = "";
      });
      return;
    }

    final ComprehensiveMajorResult result = computeComprehensiveMajorScore(
      fallCourses: [],
      springCourses: courses,
      retakeCodes: retakeCodes,
    );

    if (result.majorScore == null) {
      setState(() {
        comprehensiveState = "error";
        comprehensiveText = "综测专业学习分：$scope没有计入专业学习的课程";
        comprehensiveDetail = _comprehensiveDetail(result, scope);
        comprehensiveValue = "";
        comprehensiveSubText = "";
      });
      return;
    }

    setState(() {
      comprehensiveState = "result";
      comprehensiveText = "";
      comprehensiveValue = "综测专业学习分：${result.majorScore}";
      comprehensiveSubText = "$scope · 计入${result.countedCourseCount}门/${result.totalCredits}学分";
      comprehensiveDetail = _comprehensiveDetail(result, scope);
    });
  }

  String _comprehensiveExplanation(String scope) {
    return "综测专业学习分 = Σ(课程成绩 × 学分) ÷ Σ学分\n\n"
        "依据《桂林理工大学学生综合素质测评办法》（桂理工学〔2023〕4号）第十四、十七条，"
        "范围为必修课程（公共必修课/专业核心课/专业基础课/实践教学环节）和限选课程，"
        "不含辅修、慕课、重新学习课程与体育等素质类课程。\n\n"
        "学期选\"全部\"按整学年（秋+次年春）计算，选\"春\"/\"秋\"只算对应学期。\n\n"
        "$scope存在缺失数据，暂不显示分数，以免把不完整的结果当作完整分数使用。";
  }

  String _comprehensiveDetail(ComprehensiveMajorResult result, String scope) {
    final StringBuffer buffer = StringBuffer();
    buffer.writeln("综测专业学习分 = Σ(课程成绩 × 学分) ÷ Σ学分\n");
    buffer.writeln("依据《桂林理工大学学生综合素质测评办法》（桂理工学〔2023〕4号）第十四、十七条，"
        "范围为必修课程（公共必修课/专业核心课/专业基础课/实践教学环节）和限选课程，"
        "不含辅修、慕课、重新学习课程与体育等素质类课程。\n");
    buffer.writeln("$scope：计入 ${result.countedCourseCount} 门，共 ${result.totalCredits} 学分");
    for (final ComprehensiveCourseItem item in result.items) {
      if (!item.counted) continue;
      buffer.writeln("· ${item.course.courseName}  ${item.course.rawScore} × ${item.course.credit} 学分");
    }
    final List<ComprehensiveCourseItem> excluded =
        result.items.where((ComprehensiveCourseItem item) => !item.counted).toList();
    if (excluded.isNotEmpty) {
      buffer.writeln("\n未计入：");
      for (final ComprehensiveCourseItem item in excluded) {
        buffer.writeln("· ${item.course.courseName}  —— ${item.excludedReason}");
      }
    }
    return buffer.toString();
  }

  void showComprehensiveInfo() {
    if (comprehensiveDetail.isEmpty) return;
    showInfoDialog(context, comprehensiveDetail,
        title: "综测专业学习分", englishTitle: "Comprehensive Major Score");
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: readBackgroundColor(),
      body: CustomScrollView(
        physics: AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
        slivers: [
          TopNavigationBarWithTipIcon(
              "成绩查询",
              InkWell(
                child: Icon(
                  Remix.close_line,
                  size: 24,
                  color: Colors.white,
                ),
                onTap: () {
                  Navigator.of(context).pop();
                },
              ),
              () => showInfoDialog(context,
                  "2019级及以后的平均学分绩点计算方式:\n\n绩点 = ∑(课程学分 × 绩点) / ∑课程学分\n\n1.参与计算的课程仅为选课属性必修课和集中性实践教学环节, 体育等素质类必修课不参与学分绩点计算\n\n2.采用五级记分制的课程和集中性实践性教学环节、毕业设计(论文)成绩折算成百分制后再进行计算, 不及格为40分"),
              readListPageTopAreaBackgroundColor(),
              Colors.white,
              0),
          SliverToBoxAdapter(
            child: Transform.translate(
              offset: const Offset(0, -1),
              child: Container(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
                color: readListPageTopAreaBackgroundColor(),
                margin: EdgeInsets.fromLTRB(0, 0, 0, 0),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            DropdownButton(
                              enableFeedback: true,
                              icon: Icon(Remix.arrow_down_s_line),
                              iconSize: 16,
                              iconEnabledColor: Colors.white,
                              elevation: 0,
                              hint: SizedBox(
                                width: 40,
                                child: Text(
                                  AppData.queryYear,
                                  style: TextStyle(
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              items: yearList(0),
                              underline: Container(height: 0),
                              onChanged: (String? value) {
                                if (value != null) {
                                  setState(() {
                                    AppData.queryYear = value;
                                    markComprehensiveStale();
                                  });
                                }
                              },
                            ),
                            SizedBox(
                              width: 25,
                            ),
                            DropdownButton(
                              enableFeedback: true,
                              icon: Icon(Remix.arrow_down_s_line),
                              iconSize: 16,
                              iconEnabledColor: Colors.white,
                              elevation: 0,
                              hint: SizedBox(
                                width: 40,
                                child: Text(
                                  AppData.querySemester,
                                  style: TextStyle(
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              underline: Container(height: 0),
                              items: [
                                DropdownMenuItem(child: Text("全部"), value: "全部"),
                                DropdownMenuItem(child: Text("春"), value: "春"),
                                DropdownMenuItem(child: Text("秋"), value: "秋"),
                              ],
                              onChanged: (String? value) {
                                setState(() {
                                  if (value != null) {
                                    AppData.querySemester = value;
                                    markComprehensiveStale();
                                  }
                                });
                              },
                            ),
                          ],
                        ),
                        InkWell(
                          onTap: getData,
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.all(Radius.circular(6.0)),
                              color: Color(0x1ff1f1f1),
                            ),
                            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: Text(
                              "查询",
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(
                      height: 8,
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "平均绩点: ${scores[0]}",
                          style: TextStyle(color: Colors.white),
                        ),
                        Text(
                          "|",
                          style: TextStyle(color: Colors.transparent),
                        ),
                        Text(
                          "算术平均分: ${scores[1]}",
                          style: TextStyle(color: Colors.white),
                        ),
                        Text(
                          "|",
                          style: TextStyle(color: Colors.transparent),
                        ),
                        Text(
                          "加权平均分: ${scores[1]}",
                          style: TextStyle(color: Colors.transparent),
                        )
                      ],
                    ),
                    SizedBox(
                      height: 10,
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: comprehensiveValue.isNotEmpty
                              ? Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      comprehensiveValue,
                                      style: TextStyle(color: Colors.white, fontSize: 14),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      comprehensiveSubText,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: Colors.white70, fontSize: 12),
                                    ),
                                  ],
                                )
                              : Text(
                                  comprehensiveText,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white, fontSize: 14),
                                ),
                        ),
                        if (comprehensiveDetail.isNotEmpty)
                          InkWell(
                            onTap: showComprehensiveInfo,
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(8, 0, 0, 0),
                              child: Icon(
                                Remix.information_line,
                                color: Colors.white,
                                size: 16,
                              ),
                            ),
                          ),
                      ],
                    )
                  ],
                ),
              ),
            ),
          ),
          ScoreList(),
        ],
      ),
    );
  }
}
