/// 综测专业学习分计算（《桂林理工大学学生综合素质测评办法》桂理工学〔2023〕4号）。
///
/// 依据手册第十四、十七条：专业学习分 = Σ(课程成绩 × 学分) / Σ学分，
/// 范围是学年内专业教学计划规定的必修课程和限选课程（不含辅修课程）。
/// 本文件只实现这一项能自动计算的部分，其余维度需人工核算，不在此列。
///
/// 口径说明：
/// - 计入类别采用白名单：必修类（公共必修课/专业核心课/专业基础课/实践教学环节）+ 限选课。
///   慕课在教务系统中的课程性质为"学位课"，不在白名单内，因此天然被剔除；
///   辅修课程同样不在白名单内。
/// - 体育等素质类课程：综合测评中已由体育综合分单独体现，专业学习分默认排除。
///   沿用成绩查询页现有的体育/素质类课程代码清单（[excludedCourseCodes]）。
/// - 五级记分制（优/良/中/及格/不及格）的折算由 levelToNumber 在取成绩时完成（优95 良85 中75 及格65 不及格40），
///   本文件直接使用 CourseScore.score。
import '/data.dart';
import '/type/course.dart';

/// 综测专业学习分计入的课程性质白名单（必修 + 限选）。
/// 与成绩查询页绩点口径的 containCourseCategories 有意区分，不共用。
const List<String> comprehensiveCourseCategories = [
  "实践教学环节",
  "专业核心课",
  "专业基础课",
  "公共必修课",
  "限选课",
];

/// 是否为必修/限选类别。
/// 教务课程性质可能有"限选""专业限选课"等变体，含"限选"即视为限选课，避免整类漏算。
bool isComprehensiveCategory(String category) {
  if (comprehensiveCourseCategories.contains(category)) return true;
  return category.contains("限选");
}

/// 一门课程在综测专业学习分中的判定结果。
class ComprehensiveCourseItem {
  final CourseScore course;

  /// 是否计入专业学习分。
  final bool counted;

  /// 不计入时的原因；计入时为空串。
  final String excludedReason;

  const ComprehensiveCourseItem({
    required this.course,
    required this.counted,
    this.excludedReason = "",
  });
}

/// 综测专业学习分计算结果。
class ComprehensiveMajorResult {
  /// 计入课程明细（含被剔除课程，便于核对）。
  final List<ComprehensiveCourseItem> items;

  /// 计入课程的学分之和。
  final double totalCredits;

  /// 计入课程的门数。
  final int countedCourseCount;

  /// 专业学习分（两位小数）。无计入课程时为 null，调用方应展示"—"而不是 0。
  final double? majorScore;

  const ComprehensiveMajorResult({
    required this.items,
    required this.totalCredits,
    required this.countedCourseCount,
    required this.majorScore,
  });
}

/// 一次学年综测专业学习分查询要取的教务学期。
class ComprehensiveScoreTerm {
  /// 成绩查询页下拉的学年标签（四位数，如 "2026"，指该年秋学期所在日历年）。
  final String yearLabel;

  /// 学期内展示名，如 "2026年秋" / "2027年春"。
  final String label;

  /// 教务学期参数："3"=秋，"1"=春。
  final String term;

  const ComprehensiveScoreTerm({required this.yearLabel, required this.label, required this.term});
}

/// 按查询条件（学年 + 学期）确定需要取的学期列表。
///
/// - 学年为"全部"或无法解析时返回空列表（不计算）。
/// - 学期为"全部"时取整学年：该年秋 + 次年春。
/// - 学期为"秋"只取该年秋，为"春"只取次年春（与"学年 Y = Y 年秋 + Y+1 年春"的约定一致）。
List<ComprehensiveScoreTerm> resolveComprehensiveTerms(String queryYear, String querySemester) {
  final int? startYear = int.tryParse(queryYear);
  if (queryYear == "全部" || startYear == null) return [];

  final String fallYear = queryYear;
  final String springYear = (startYear + 1).toString();
  final ComprehensiveScoreTerm fall =
      ComprehensiveScoreTerm(yearLabel: fallYear, label: "${fallYear}年秋", term: "3");
  final ComprehensiveScoreTerm spring =
      ComprehensiveScoreTerm(yearLabel: springYear, label: "${springYear}年春", term: "1");

  switch (querySemester) {
    case "秋":
      return [fall];
    case "春":
      return [spring];
    default:
      return [fall, spring];
  }
}

/// 判定一门课程是否计入综测专业学习分，并给出不计入时的原因。
///
/// [retakeCodes] 为需要整门剔除的课程代码（如重新学习的课程）；
/// 体育等素质类课程按 [excludedCourseCodes] 剔除，传入 [excludedCodes] 可在测试中替换。
ComprehensiveCourseItem judgeComprehensiveCourse(
  CourseScore course, {
  List<String>? excludedCodes,
  Set<String>? retakeCodes,
}) {
  if (retakeCodes != null && retakeCodes.contains(course.courseCode)) {
    return ComprehensiveCourseItem(course: course, counted: false, excludedReason: "重新学习课程，不计入");
  }

  final List<String> exclusions = excludedCodes ?? _defaultExcludedCodes();

  if (_isMooc(course)) {
    return ComprehensiveCourseItem(course: course, counted: false, excludedReason: "慕课，不计入");
  }
  if (!isComprehensiveCategory(course.courseCategory)) {
    return ComprehensiveCourseItem(
      course: course,
      counted: false,
      excludedReason: "课程性质（${course.courseCategory}）不在必修/限选范围",
    );
  }
  if (exclusions.contains(course.courseCode)) {
    return ComprehensiveCourseItem(course: course, counted: false, excludedReason: "体育等素质类课程，不计入");
  }
  return ComprehensiveCourseItem(course: course, counted: true);
}

/// 计算一个学年的综测专业学习分。
///
/// [fallCourses] / [springCourses] 分别是秋、春两个学期的成绩列表，可为空列表。
/// [retakeCodes] 是需要整门剔除的课程代码（如重新学习课程），由调用方从教务成绩单识别。
/// 返回结果同时包含计入与剔除的课程明细，以及 Σ学分 = 0 时 [ComprehensiveMajorResult.majorScore] 为 null。
ComprehensiveMajorResult computeComprehensiveMajorScore({
  required List<CourseScore> fallCourses,
  required List<CourseScore> springCourses,
  List<String>? excludedCodes,
  Set<String>? retakeCodes,
}) {
  final List<CourseScore> all = [...fallCourses, ...springCourses];
  final List<ComprehensiveCourseItem> items = all
      .map((course) => judgeComprehensiveCourse(
            course,
            excludedCodes: excludedCodes,
            retakeCodes: retakeCodes,
          ))
      .toList();

  double totalScoreCredit = 0.0;
  double totalCredits = 0.0;
  int counted = 0;
  for (final ComprehensiveCourseItem item in items) {
    if (!item.counted) continue;
    totalScoreCredit += item.course.score * item.course.credit;
    totalCredits += item.course.credit;
    counted++;
  }

  double? majorScore;
  if (totalCredits > 0) {
    majorScore = double.parse((totalScoreCredit / totalCredits).toStringAsFixed(2));
  }

  return ComprehensiveMajorResult(
    items: items,
    totalCredits: double.parse(totalCredits.toStringAsFixed(2)),
    countedCourseCount: counted,
    majorScore: majorScore,
  );
}

/// 慕课判定：与成绩查询页口径一致——课程名含"慕课"且无授课教师。
bool _isMooc(CourseScore course) {
  return course.courseName.contains("慕课") && course.teacher == "";
}

/// 当前课程查询页使用的体育/素质类课程代码清单，与绩点口径共用同一份数据。
List<String> _defaultExcludedCodes() => excludedCourseCodes;
