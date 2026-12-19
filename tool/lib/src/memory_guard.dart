import 'dart:io';

/// Current process resident set size (RSS) in MiB.
int currentRssMb() => ProcessInfo.currentRss ~/ (1024 * 1024);

/// Snapshot of system physical memory in MiB.
final class MemorySnapshot {
  const MemorySnapshot({required this.totalMb, required this.availMb});

  final int totalMb;
  final int availMb;
}

/// Reads total and available system RAM in MiB on Linux and macOS.
/// Returns `null` if unavailable or on unsupported platforms; never throws.
MemorySnapshot? readSystemMemory() {
  try {
    if (Platform.isLinux) {
      final file = File('/proc/meminfo');
      if (!file.existsSync()) return null;
      var totalKb = 0;
      var availKb = 0;
      var freeKb = 0;
      var buffersKb = 0;
      var cachedKb = 0;
      for (final line in file.readAsLinesSync()) {
        if (line.startsWith('MemTotal:')) {
          totalKb = _firstInt(line);
        } else if (line.startsWith('MemAvailable:')) {
          availKb = _firstInt(line);
        } else if (line.startsWith('MemFree:')) {
          freeKb = _firstInt(line);
        } else if (line.startsWith('Buffers:')) {
          buffersKb = _firstInt(line);
        } else if (line.startsWith('Cached:')) {
          cachedKb = _firstInt(line);
        }
      }
      if (availKb == 0) availKb = freeKb + buffersKb + cachedKb;
      if (totalKb <= 0) return null;
      return MemorySnapshot(
        totalMb: totalKb ~/ 1024,
        availMb: availKb ~/ 1024,
      );
    }
    if (Platform.isMacOS) {
      final totalRes = Process.runSync('sysctl', const ['-n', 'hw.memsize']);
      if (totalRes.exitCode != 0) return null;
      final totalOut = totalRes.stdout;
      final totalBytes =
          int.tryParse(totalOut is String ? totalOut.trim() : '') ?? 0;
      if (totalBytes <= 0) return null;
      final pageRes = Process.runSync('sysctl', const ['-n', 'hw.pagesize']);
      final pageOut = pageRes.stdout;
      var pageSize = pageRes.exitCode == 0 && pageOut is String
          ? int.tryParse(pageOut.trim()) ?? 4096
          : 4096;
      final vmRes = Process.runSync('vm_stat', const <String>[]);
      if (vmRes.exitCode != 0) return null;
      final vmOut = vmRes.stdout;
      if (vmOut is! String) return null;
      var availPages = 0;
      for (final line in vmOut.split('\n')) {
        if (line.contains('page size of')) {
          final parsed = _firstInt(line);
          if (parsed > 0) pageSize = parsed;
        } else if (line.startsWith('Pages free:') ||
            line.startsWith('Pages inactive:') ||
            line.startsWith('Pages speculative:') ||
            line.startsWith('Pages purgeable:')) {
          availPages += _firstInt(line);
        }
      }
      return MemorySnapshot(
        totalMb: totalBytes ~/ (1024 * 1024),
        availMb: (availPages * pageSize) ~/ (1024 * 1024),
      );
    }
  } on Object {
    return null;
  }
  return null;
}

final _digits = RegExp(r'\d+');

int _firstInt(String line) {
  final match = _digits.firstMatch(line);
  if (match == null) return 0;
  return int.tryParse(match.group(0) ?? '') ?? 0;
}
