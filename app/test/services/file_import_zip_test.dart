import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lxbox/services/file_import.dart';

PickedFile _f(List<int> b) => PickedFile(name: 'x', bytes: Uint8List.fromList(b));

void main() {
  test('zip archive is recognised by its signature', () {
    expect(_f([0x50, 0x4B, 0x03, 0x04, 0x14, 0x00]).isZipArchive, isTrue);
    expect(_f([0x50, 0x4B, 0x05, 0x06]).isZipArchive, isTrue);
  });

  test('text configs are not archives', () {
    expect(_f(utf8.encode('[Interface]\nPrivateKey = x\n')).isZipArchive,
        isFalse);
    expect(_f(utf8.encode('PK is not enough')).isZipArchive, isFalse);
    expect(_f([0x50, 0x4B]).isZipArchive, isFalse);
  });

  test('refusal text only when an archive is among the files', () {
    final conf = _f(utf8.encode('vless://a@b:1'));
    final zip = _f([0x50, 0x4B, 0x03, 0x04]);
    expect(zipArchiveRefusalText([conf]), isNull);
    expect(zipArchiveRefusalText([conf, zip]), contains('zip archive'));
  });
}
