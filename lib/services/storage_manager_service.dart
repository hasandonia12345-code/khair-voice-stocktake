import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/stocktake_item.dart';

class StorageCleanupReport {
  final int deletedOldSavedAudioCount;
  final int deletedOrphanAudioCount;
  final int deletedOldExportsCount;
  final int freedBytes;

  const StorageCleanupReport({
    required this.deletedOldSavedAudioCount,
    required this.deletedOrphanAudioCount,
    required this.deletedOldExportsCount,
    required this.freedBytes,
  });

  int get totalDeletedFiles =>
      deletedOldSavedAudioCount +
      deletedOrphanAudioCount +
      deletedOldExportsCount;
}

class StorageManagerService {
  static const int defaultRetentionDays = 14;
  static const int maxKeptExports = 10;

  Future<int> computeTotalStorageBytes({Directory? baseDir}) async {
    final root = baseDir ?? await getApplicationDocumentsDirectory();
    var total = 0;
    for (final sub in const ['voice_recordings', 'exports', 'auto_backups']) {
      final dir = Directory(p.join(root.path, sub));
      if (!await dir.exists()) continue;
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
    }
    return total;
  }

  Future<StorageCleanupReport> runCleanup({
    required List<StocktakeItem> allItems,
    required Future<void> Function(String itemId) clearItemAudioPath,
    int retentionDays = defaultRetentionDays,
    Directory? baseDir,
    DateTime? now,
  }) async {
    final root = baseDir ?? await getApplicationDocumentsDirectory();
    final cutoff = (now ?? DateTime.now().toUtc())
        .subtract(Duration(days: retentionDays));

    var deletedOldSaved = 0;
    var deletedOrphans = 0;
    var deletedOldExports = 0;
    var freedBytes = 0;

    final activePaths = <String>{};

    for (final item in allItems) {
      final path = item.audioPath;
      if (path == null || path.isEmpty) continue;

      final isExpiredSaved = item.status == StocktakeItemStatus.saved &&
          item.updatedAt.toUtc().isBefore(cutoff);
      if (isExpiredSaved) {
        final file = File(path);
        if (await file.exists()) {
          try {
            freedBytes += await file.length();
            await file.delete();
            deletedOldSaved++;
          } catch (_) {}
        }
        await clearItemAudioPath(item.id);
      } else {
        activePaths.add(p.canonicalize(path));
      }
    }

    final voiceDir = Directory(p.join(root.path, 'voice_recordings'));
    if (await voiceDir.exists()) {
      for (final entity in voiceDir.listSync()) {
        if (entity is! File) continue;
        final canonical = p.canonicalize(entity.path);
        if (!activePaths.contains(canonical)) {
          try {
            freedBytes += await entity.length();
            await entity.delete();
            deletedOrphans++;
          } catch (_) {}
        }
      }
    }

    final exportsDir = Directory(p.join(root.path, 'exports'));
    if (await exportsDir.exists()) {
      final exports = exportsDir.listSync().whereType<File>().toList()
        ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      if (exports.length > maxKeptExports) {
        for (final old in exports.sublist(maxKeptExports)) {
          try {
            freedBytes += await old.length();
            await old.delete();
            deletedOldExports++;
          } catch (_) {}
        }
      }
    }

    return StorageCleanupReport(
      deletedOldSavedAudioCount: deletedOldSaved,
      deletedOrphanAudioCount: deletedOrphans,
      deletedOldExportsCount: deletedOldExports,
      freedBytes: freedBytes,
    );
  }
}
