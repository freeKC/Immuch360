// VORQALUX's web sender, vendored byte for byte from its release web-v0.3.0 (assets/vorqalux_sender/VENDOR.md): each
// file's size and SHA-256 as the release gave them, the same in VENDOR.md, and the line of .gitattributes that keeps
// any checkout from changing their bytes. A file that differs by one byte fails here.

import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:immich_mobile/domain/services/light_send/light_send_session.dart';

const _files = {
  'vorqalux-sender.js': (58034, '6e2cbf03b867937ac80229aee96d77899a74395e9a74342b78134c1795c66c10'),
  'vorqalux-sender.wasm': (890535, 'b659edb75ae6b8ebfd90753fa81878475f7eda317afb22ba8323fdec4c715ec6'),
  'vorqalux-sender-notice.txt': (84029, '9836c688037e47813d1836ed5a12513d61d127cc00aacbeb034dfeb083aa4ae7'),
};

void main() {
  test('each file of the release, byte for byte', () {
    for (final MapEntry(key: name, value: (size, hash)) in _files.entries) {
      final bytes = File('$vorqaluxSenderAssetFolder/$name').readAsBytesSync();
      expect(bytes.length, size, reason: name);
      expect(sha256.convert(bytes).toString(), hash, reason: name);
    }
  });

  test('the page serves the script and the WebAssembly; the notice is the licence page entry', () {
    expect(vorqaluxSenderFiles, ['vorqalux-sender.js', 'vorqalux-sender.wasm']);
    expect(vorqaluxSenderNoticeAsset, '$vorqaluxSenderAssetFolder/vorqalux-sender-notice.txt');
    expect(Directory(vorqaluxSenderAssetFolder).listSync().map((file) => file.uri.pathSegments.last).toSet(), {
      ..._files.keys,
    }, reason: 'nothing else in the folder');
  });

  test('VENDOR.md names the release, the archive and each hash', () {
    final vendor = File('assets/vorqalux_sender/VENDOR.md').readAsStringSync();
    expect(vendor, contains('web-v0.3.0'));
    expect(vendor, contains('2d1361f8e8412560de2aa6bf378a9cb23716a50968f948a39cee0c644cc737e0'));
    for (final (_, hash) in _files.values) {
      expect(vendor, contains(hash));
    }
  });

  test('no checkout changes their line endings', () {
    final attributes = File('../.gitattributes').readAsStringSync();
    expect(attributes, contains('mobile/assets/vorqalux_sender/web-v0.3.0/* -text'));
  });

  test('the released notice is kept as it is, its first line included', () {
    final notice = File(vorqaluxSenderNoticeAsset).readAsStringSync();
    expect(notice, startsWith('VORQALUX : vorqalux-sender'));
    expect(notice, contains('Copyright 2026 APROGSYS'));
  });
}
