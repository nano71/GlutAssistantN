import 'package:flutter_test/flutter_test.dart';

import 'package:glutassistantn/common/aes.dart';

/// 回归测试：曾导致"发布包一进主界面就崩"的 RangeError。
///
/// 场景说明：
/// - `build.sh` / `build.bat`（以及直接 flutter run/build）不传
///   `--dart-define=SENTRY_DSN`，旧实现在 Layout.initState 首次访问 AESHelper 时
///   执行 `"".substring(-16)` 抛 RangeError，正式包 100% 启动崩溃。
/// - 本文件在两种构建参数下运行都应当通过：
///   1) 无 define：isAvailable=false，加解密返回空串、不抛异常；
///   2) 带 define：isAvailable=true，加解密往返正确。
void main() {
  test('空密钥（无 SENTRY_DSN）时加解密不抛异常', () {
    if (!AESHelper.isAvailable) {
      // 原崩溃场景：这里必须安全返回，而不是 RangeError。
      expect(() => AESHelper.encryptText('2023000001password'), returnsNormally);
      expect(AESHelper.encryptText('2023000001password'), '');
      expect(AESHelper.decryptText('not-base64'), '');
    } else {
      // 在 --dart-define 下运行时走加密往返分支。
      final encrypted = AESHelper.encryptText('2023000001password');
      expect(encrypted, isNotEmpty);
      expect(AESHelper.decryptText(encrypted), '2023000001password');
    }
  });

  test('反复调用稳定（惰性加密器复用）', () {
    for (var i = 0; i < 10; i++) {
      expect(() => AESHelper.encryptText('acct-$i'), returnsNormally);
    }
  });

  test('密钥可用时非法密文返回空串而不是抛错', () {
    expect(AESHelper.decryptText('%%%invalid%%%'), '');
  });
}
