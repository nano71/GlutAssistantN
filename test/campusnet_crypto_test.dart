import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter_test/flutter_test.dart';

import 'package:glutassistantn/common/campusNet.dart';

const key = 'Panabit@1024_key';

Uint8List hexDecode(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// 独立用 CBC 原语解密并去 ZeroPadding（不经 encrypt 的 PKCS7 路径）。
String decryptV2Raw(String token) {
  final parts = token.split(':');
  expect(parts[0], 'v2');
  final iv = hexDecode(parts[1]);
  final ct = hexDecode(parts[2]);
  final block = enc.AES(enc.Key.fromUtf8(key), mode: enc.AESMode.cbc, padding: null);
  final plain = enc.Encrypter(block).decryptBytes(enc.Encrypted(ct), iv: enc.IV(iv));
  var end = plain.length;
  while (end > 0 && plain[end - 1] == 0) {
    end--;
  }
  return utf8.decode(plain.sublist(0, end));
}

void main() {
  test('v2 加密往返：ASCII 密码（按 CBC 原语解密）', () {
    for (final pw in ['1234', 'wifi2024', 'Aa1!@#', 'user@2024!']) {
      final token = CampusNetCrypto.encrypt(pw);
      expect(decryptV2Raw(token), pw);
      expect(token.split(':')[1].length, 32);
    }
  });

  test('v2 加密往返：UTF-8 中文密码按字节补零', () {
    for (final pw in ['中文密码', '密码abc', '测试']) {
      final token = CampusNetCrypto.encrypt(pw);
      expect(decryptV2Raw(token), pw);
    }
  });

  test('ZeroPadding 块长语义：16 字节倍数不追加、非倍数补齐', () {
    expect(hexDecode(CampusNetCrypto.encrypt('1234').split(':')[2]).length, 16);
    expect(hexDecode(CampusNetCrypto.encrypt('0123456789abcdef').split(':')[2]).length, 16);
    expect(hexDecode(CampusNetCrypto.encrypt('0123456789abcdefg').split(':')[2]).length, 32);
    // 6 个汉字 = 18 字节 -> 32
    expect(hexDecode(CampusNetCrypto.encrypt('六个汉字字符').split(':')[2]).length, 32);
  });

  test('每次加密 IV 随机，密文不同', () {
    final a = CampusNetCrypto.encrypt('same-password');
    final b = CampusNetCrypto.encrypt('same-password');
    expect(a, isNot(b));
    // 但两者都能解出同一明文
    expect(decryptV2Raw(a), 'same-password');
    expect(decryptV2Raw(b), 'same-password');
  });
}
