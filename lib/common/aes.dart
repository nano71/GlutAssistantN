import 'package:encrypt/encrypt.dart';

/// 把凭据加密后作为 Sentry 标签上报（见 Layout.initState）。
///
/// 健壮性要求（曾导致发布包一进主界面就崩）：
/// 密钥由编译期 `SENTRY_DSN` 的末 16 个字符派生，但 `build.sh` / `build.bat`
/// 等不带 `--dart-define=SENTRY_DSN` 构建时该常量为空串，直接
/// `"".substring(-16)` 会抛 RangeError——而本类首次被访问恰好在
/// Layout.initState，等于"正式包 100% 启动崩溃"。
/// 因此：
/// - 密钥/加密器改为惰性初始化，仅在 DSN 足够长时才构造；
/// - 不可用时 encryptText 返回空串，调用方跳过标签上报；
/// - 不抛异常、不打印任何内容（避免凭据进入日志）。
class AESHelper {
  static const String _DSN = String.fromEnvironment('SENTRY_DSN');
  static const int _keyLength = 16;

  /// 是否具备可用的加密密钥。
  static bool get isAvailable => _DSN.length >= _keyLength;

  static Encrypter? _encrypter;

  static Encrypter? _encrypterOrNull() {
    if (!isAvailable) return null;
    try {
      return _encrypter ??= Encrypter(
        AES(Key.fromUtf8(_DSN.substring(_DSN.length - _keyLength)), mode: AESMode.cbc),
      );
    } catch (_) {
      return null;
    }
  }

  /// 加密明文为 Base64 字符串；密钥不可用时返回空串。
  static String encryptText(String plainText) {
    final encrypter = _encrypterOrNull();
    if (encrypter == null) return '';
    final encrypted = encrypter.encrypt(plainText, iv: IV.fromUtf8("1234567890abcdef"));
    return encrypted.base64;
  }

  /// 解密 Base64 密文为明文；密钥不可用或密文非法时返回空串。
  static String decryptText(String base64Encrypted) {
    final encrypter = _encrypterOrNull();
    if (encrypter == null) return '';
    try {
      final encrypted = Encrypted.fromBase64(base64Encrypted);
      return encrypter.decrypt(encrypted, iv: IV.fromUtf8("1234567890abcdef"));
    } catch (_) {
      return '';
    }
  }
}
