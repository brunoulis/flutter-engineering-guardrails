import 'dart:io';

import 'package:path/path.dart' as p;

/// Returns true when [dir] looks like a usable Dart SDK root (`version` file
/// and `lib/` directory both exist).
bool isValidDartSdkDir(String dir) {
  if (dir.isEmpty) return false;
  return File(p.join(dir, 'version')).existsSync() &&
      Directory(p.join(dir, 'lib')).existsSync();
}

String? _checkFlutterBinDir(String binDir) {
  final bundled = p.normalize(p.join(binDir, 'cache', 'dart-sdk'));
  return isValidDartSdkDir(bundled) ? bundled : null;
}

String? _checkCandidateExecutable(String candidatePath) {
  if (!File(candidatePath).existsSync()) return null;
  String resolved = candidatePath;
  try {
    resolved = File(candidatePath).resolveSymbolicLinksSync();
  } on FileSystemException {
    // Keep original path when symlink resolution fails.
  }
  final binDir = p.dirname(resolved);
  // Flutter layout: <flutter>/bin/dart or <flutter>/bin/flutter -> cache/dart-sdk
  final flutterSdk = _checkFlutterBinDir(binDir);
  if (flutterSdk != null) return flutterSdk;
  // Standalone Dart SDK layout: <dart-sdk>/bin/dart
  final standalone = p.normalize(p.dirname(binDir));
  if (isValidDartSdkDir(standalone)) return standalone;
  return null;
}

/// Locates a valid Dart SDK directory for `AnalysisContextCollection(sdkPath:)`.
///
/// Essential in compiled AOT binaries where `Platform.resolvedExecutable` does
/// not live inside a Dart SDK tree. Checks, in order:
/// 1. `DART_SDK` environment variable
/// 2. `Platform.resolvedExecutable` (hits immediately under JIT `dart run`)
/// 3. `FLUTTER_ROOT/bin/cache/dart-sdk`
/// 4. `dart` / `flutter` executables on `PATH` (resolving symlinks)
String? findDartSdkPath({
  Map<String, String>? environment,
  String? resolvedExecutable,
  bool? isWindows,
}) {
  final env = environment ?? Platform.environment;
  final exe = resolvedExecutable ?? Platform.resolvedExecutable;
  final win = isWindows ?? Platform.isWindows;

  final dartSdkEnv = env['DART_SDK']?.trim();
  if (dartSdkEnv != null && dartSdkEnv.isNotEmpty) {
    final norm = p.normalize(dartSdkEnv);
    if (isValidDartSdkDir(norm)) return norm;
  }

  final exeSdk = _checkCandidateExecutable(exe);
  if (exeSdk != null) return exeSdk;

  final flutterRoot = env['FLUTTER_ROOT']?.trim();
  if (flutterRoot != null && flutterRoot.isNotEmpty) {
    final flutterSdk = _checkFlutterBinDir(p.join(flutterRoot, 'bin'));
    if (flutterSdk != null) return flutterSdk;
  }

  final pathVar = env['PATH'] ?? '';
  final sep = win ? ';' : ':';
  final names = win
      ? const ['dart.exe', 'dart.bat', 'dart', 'flutter.bat', 'flutter']
      : const ['dart', 'flutter'];

  for (final dir in pathVar.split(sep)) {
    final trimmed = dir.trim();
    if (trimmed.isEmpty) continue;
    for (final name in names) {
      final found = _checkCandidateExecutable(p.join(trimmed, name));
      if (found != null) return found;
    }
  }
  return null;
}
