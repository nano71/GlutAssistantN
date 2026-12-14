import 'package:flutter_test/flutter_test.dart';

import 'package:glutassistantn/common/comprehensiveScore.dart';
import 'package:glutassistantn/data.dart';
import 'package:glutassistantn/type/course.dart';

/// 综测专业学习分计算回归测试（《桂林理工大学学生综合素质测评办法》桂理工学〔2023〕4号）。
///
/// 覆盖口径：学年内必修+限选、排除慕课与体育等素质类课程；
/// Σ(成绩×学分)/Σ学分、两位小数；Σ学分=0 不除零；
/// 以及 levelToNumber 等级换算（不及格必须折算 40 分而不是 0 分）。
CourseScore course(
  String code,
  String name,
  String category, {
  double score = 90,
  double credit = 2,
  double gradePoint = 4.0,
  String rawScore = "90",
  String teacher = "张老师",
}) {
  return CourseScore(
    courseCode: code,
    courseName: name,
    teacher: teacher,
    credit: credit,
    gradePoint: gradePoint,
    score: score,
    rawScore: rawScore,
    courseCategory: category,
  );
}

void main() {
  test('加权平均分按 Σ(成绩×学分)/Σ学分 计算并保留两位小数', () {
    final result = computeComprehensiveMajorScore(
      fallCourses: [
        course("C1", "高等数学", "专业基础课", score: 80, credit: 5, rawScore: "80"),
        course("C2", "程序设计", "专业核心课", score: 90, credit: 3, rawScore: "90"),
      ],
      springCourses: [
        course("C3", "大学物理", "公共必修课", score: 100, credit: 2, rawScore: "100"),
      ],
    );

    // (80×5 + 90×3 + 100×2) / (5+3+2) = 870/10 = 87
    expect(result.majorScore, 87.0);
    expect(result.totalCredits, 10.0);
    expect(result.countedCourseCount, 3);
  });

  test('限选课计入专业学习分', () {
    final item = judgeComprehensiveCourse(course("L1", "专业限选", "限选课"));
    expect(item.counted, true);
  });

  test('限选课类别变体（限选/专业限选课）同样计入', () {
    expect(judgeComprehensiveCourse(course("L1", "专业限选", "限选")).counted, true);
    expect(judgeComprehensiveCourse(course("L2", "专业限选课", "专业限选课")).counted, true);
    // 任选课不是限选，不应误计入。
    expect(judgeComprehensiveCourse(course("R1", "任选课", "任选课")).counted, false);
  });

  test('重新学习课程整门剔除并标注原因', () {
    final result = computeComprehensiveMajorScore(
      fallCourses: [course("C1", "高等数学", "专业基础课", score: 40, credit: 5, rawScore: "不及格")],
      springCourses: [course("C1", "高等数学", "专业基础课", score: 75, credit: 5, rawScore: "75")],
      retakeCodes: {"C1"},
    );
    expect(result.majorScore, isNull);
    expect(result.countedCourseCount, 0);
    expect(result.items.every((ComprehensiveCourseItem item) => !item.counted), true);
    expect(result.items.first.excludedReason.contains("重新学习"), true);
  });

  test('慕课（无教师）被剔除并标注原因', () {
    final item = judgeComprehensiveCourse(
        course("M1", "大学英语慕课", "学位课", teacher: "", score: 99));
    expect(item.counted, false);
    expect(item.excludedReason.contains("慕课"), true);
  });

  test('体育等素质类课程被剔除', () {
    // B83A000111 在 data.dart 的 excludedCourseCodes 清单内。
    final item = judgeComprehensiveCourse(course("B83A000111", "体育（一）", "公共必修课"));
    expect(item.counted, false);
    expect(item.excludedReason.contains("体育"), true);
  });

  test('白名单外课程（辅修等）被剔除', () {
    final item = judgeComprehensiveCourse(course("X1", "经济学导论", "辅修课程"));
    expect(item.counted, false);
    expect(item.excludedReason.contains("不在必修/限选范围"), true);
  });

  test('秋、春两学期合并；只给一学期也能计算', () {
    final onlyFall = computeComprehensiveMajorScore(
      fallCourses: [course("C1", "线性代数", "公共必修课", score: 70, credit: 4)],
      springCourses: [],
    );
    expect(onlyFall.majorScore, 70.0);
    expect(onlyFall.countedCourseCount, 1);
  });

  test('没有计入课程时不除零，返回 null 分数', () {
    final result = computeComprehensiveMajorScore(
      fallCourses: [course("X1", "辅修课", "辅修课程", score: 95, credit: 3)],
      springCourses: [course("M1", "慕课", "学位课", teacher: "", score: 99)],
    );
    expect(result.majorScore, isNull);
    expect(result.totalCredits, 0.0);
    expect(result.countedCourseCount, 0);
  });

  test('浮点边界结果仍保留两位小数', () {
    final result = computeComprehensiveMajorScore(
      fallCourses: [
        course("C1", "课程一", "专业核心课", score: 85.5, credit: 3),
        course("C2", "课程二", "专业核心课", score: 92.3, credit: 2),
      ],
      springCourses: [],
    );
    // (85.5×3 + 92.3×2) / 5 = 441.1 / 5 = 88.22
    expect(result.majorScore, 88.22);
  });

  test('查询范围：学年选"全部"= 秋+次年春，选春/秋只算对应学期', () {
    final whole = resolveComprehensiveTerms("2026", "全部");
    expect(whole.length, 2);
    expect(whole[0].yearLabel, "2026");
    expect(whole[0].term, "3");
    expect(whole[0].label, "2026年秋");
    expect(whole[1].yearLabel, "2027");
    expect(whole[1].term, "1");
    expect(whole[1].label, "2027年春");

    final fallOnly = resolveComprehensiveTerms("2026", "秋");
    expect(fallOnly.length, 1);
    expect(fallOnly[0].yearLabel, "2026");
    expect(fallOnly[0].term, "3");

    final springOnly = resolveComprehensiveTerms("2026", "春");
    expect(springOnly.length, 1);
    expect(springOnly[0].yearLabel, "2027");
    expect(springOnly[0].term, "1");

    expect(resolveComprehensiveTerms("全部", "全部"), isEmpty);
  });

  test('levelToNumber 等级换算：不及格折算 40 分而不是 0 分', () {
    expect(levelToNumber("不及格"), "40");
    expect(levelToNumber("不合格"), "40");
    expect(levelToNumber("优秀"), "95");
    expect(levelToNumber("优"), "95");
    expect(levelToNumber("及格"), "65");
    expect(levelToNumber("合格"), "65");
    expect(levelToNumber("中"), "75");
    expect(levelToNumber("良"), "85");
    expect(double.tryParse(levelToNumber("不及格")), 40.0);
  });
}
