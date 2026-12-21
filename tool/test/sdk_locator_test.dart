import 'dart:io';

import 'package:flutter_rails_audit/src/sdk_locator.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

// Lookups through a real PATH use the host separator: splitting `C:\...` on `:`
// only works by accident when the cwd is on the same drive as the temp directory.
void main() {
  late Directory temp;

  setUp(() async {
    final raw = await Directory.systemTemp.createTemp('rails_sdk_locator_');
    temp = Directory(raw.resolveSymbolicLinksSync());
  });

  tearDown(() => temp.delete(recursive: true));

  Future<String> makeFakeSdk(String rel) async {
    final sdk = p.join(temp.path, rel);
    await Directory(p.join(sdk, 'lib')).create(recursive: true);
    await File(p.join(sdk, 'version')).writeAsString('3.14.0\n');
    return p.normalize(sdk);
  }

  test(
    'DART_SDK takes priority when valid and is skipped when invalid',
    () async {
      final envSdk = await makeFakeSdk('env_sdk');
      final exeSdk = await makeFakeSdk('exe_sdk');
      final fakeExe = p.join(exeSdk, 'bin', 'dart');
      await File(fakeExe).create(recursive: true);

      expect(
        findDartSdkPath(
          environment: {'DART_SDK': envSdk, 'PATH': ''},
          resolvedExecutable: fakeExe,
          isWindows: false,
        ),
        envSdk,
      );

      expect(
        findDartSdkPath(
          environment: {'DART_SDK': p.join(temp.path, 'missing'), 'PATH': ''},
          resolvedExecutable: fakeExe,
          isWindows: false,
        ),
        exeSdk,
      );
    },
  );

  test(
    'locates Flutter bundled cache/dart-sdk via FLUTTER_ROOT and PATH',
    () async {
      final flutterRoot = p.join(temp.path, 'flutter');
      final binDir = p.join(flutterRoot, 'bin');
      final bundledSdk = await makeFakeSdk(
        p.join('flutter', 'bin', 'cache', 'dart-sdk'),
      );
      await File(p.join(binDir, 'dart')).create(recursive: true);
      await File(p.join(binDir, 'dart.bat')).create(recursive: true);

      final aotExe = p.join(temp.path, 'skill', 'bin', 'flutter_rails_audit');
      await File(aotExe).create(recursive: true);

      expect(
        findDartSdkPath(
          environment: {'FLUTTER_ROOT': flutterRoot, 'PATH': ''},
          resolvedExecutable: aotExe,
          isWindows: false,
        ),
        bundledSdk,
      );

      expect(
        findDartSdkPath(
          environment: {'PATH': binDir},
          resolvedExecutable: aotExe,
          isWindows: Platform.isWindows,
        ),
        bundledSdk,
      );

      expect(
        findDartSdkPath(
          environment: {'PATH': binDir},
          resolvedExecutable: aotExe,
          isWindows: true,
        ),
        bundledSdk,
      );
    },
  );

  test(
    'locates standalone dart-sdk via PATH and returns null when absent',
    () async {
      final standalone = await makeFakeSdk('standalone');
      final binDir = p.join(standalone, 'bin');
      await File(p.join(binDir, 'dart')).create(recursive: true);

      final aotExe = p.join(temp.path, 'skill', 'bin', 'flutter_rails_audit');
      await File(aotExe).create(recursive: true);

      expect(
        findDartSdkPath(
          environment: {'PATH': binDir},
          resolvedExecutable: aotExe,
          isWindows: Platform.isWindows,
        ),
        standalone,
      );

      expect(
        findDartSdkPath(
          environment: {'PATH': p.join(temp.path, 'empty_bin')},
          resolvedExecutable: aotExe,
          isWindows: Platform.isWindows,
        ),
        isNull,
      );
    },
  );
}
