import 'package:glutassistantn/type/course.dart';

class TeachingPlan {
  static late String department;
  static late String major;
  static int grade = 0;
  static late String educationalLevel;
  static late int schoolingLength;
  static late List<List<CourseInfo>> courseInfoListBySemester;

  static int totalCourseCount = 0;
  static int totalMajorCourseCount = 0;
  static int totalExamCount = 0;

  /// 重置所有数据
  static void reset() {
    department = '';
    major = '';
    grade = 0;
    educationalLevel = '';
    schoolingLength = 0;
    courseInfoListBySemester = [];

    totalCourseCount = 0;
    totalMajorCourseCount = 0;
    totalExamCount = 0;
  }
}
