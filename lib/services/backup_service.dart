import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/stocktake_item.dart';
import '../models/zone.dart';

class BackupException implements Exception {
  final String message;
  const BackupException(this.message);

  @override
  String toString() => 'BackupException: $message';
}

class RestoredBackupData {
  final List<Zone> zones;
  final List<StocktakeItem> items;
  final int restoredAudioCount;

  const RestoredBackupData({
    required this.zones,
    required this.items,
    required this.restoredAudioCount,
  });
}

class BackupService {
  static const int backupVersion = 1;
  static const int maxAutoBackups = 5;

  Future<Uint8List> buildBackupZipBytes({
    required List<Zone> zones,
    required List<StocktakeItem> items,
  }) async {
    final archive = Archive();
    final serializedItems = <Map<String, Object?>>[];
    final addedAudioNames = <String>{};

    for (final item in items) {
      final map = Map<String, Object?>.from(item.toMap());
      final audioPath = item.audioPath;

      if (item.status != StocktakeItemStatus.saved &&
          audioPath != null &&
          audioPath.isNotEmpty) {
        final f = File(audioPath);
        if (await f.exists()) {
          final baseName = p.basename(audioPath);
          final safeName =
              baseName.replaceAll(RegExp(r'[^a-zA-Z0-9._\-]'), '_');
          final archiveRelPath = 'audio/$safeName';
          if (addedAudioNames.add(archiveRelPath)) {
            final bytes = await f.readAsBytes();
            archive.addFile(ArchiveFile.bytes(archiveRelPath, bytes));
          }
          map['audio_archive_entry'] = archiveRelPath;
        }
      }
      map['audio_path'] = null;
      serializedItems.add(map);
    }

    final payload = {
      'backupVersion': backupVersion,
      'app': 'khair-voice-stocktake',
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'zones': zones.map((z) => z.toMap()).toList(),
      'items': serializedItems,
    };

    final jsonString = const JsonEncoder.withIndent('  ').convert(payload);
    archive.addFile(ArchiveFile.string('backup.json', jsonString));

    return ZipEncoder().encodeBytes(archive);
  }

  Future<RestoredBackupData> parseAndExtractBackupBytes({
    required Uint8List zipBytes,
    required Directory targetVoiceDir,
  }) async {
    if (zipBytes.isEmpty) {
      throw const BackupException('ملف النسخة الاحتياطية فارغ.');
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipBytes);
    } catch (e) {
      throw BackupException('ملف ZIP تالف أو غير صالح: $e');
    }

    ArchiveFile? manifestEntry;
    final audioEntries = <String, ArchiveFile>{};

    for (final entry in archive.files) {
      if (entry.isSymbolicLink) {
        throw BackupException(
          'تم رفض رابط رمزي غير آمن داخل الملف: ${entry.name}',
        );
      }
      if (!_isSafeArchivePath(entry.name)) {
        throw BackupException('تم رفض مسار غير آمن داخل الملف: ${entry.name}');
      }
      if (!entry.isFile) continue;

      if (entry.name == 'backup.json') {
        manifestEntry = entry;
      } else if (entry.name.startsWith('audio/')) {
        audioEntries[entry.name] = entry;
      }
    }

    if (manifestEntry == null) {
      throw const BackupException(
        'ملف backup.json غير موجود داخل النسخة الاحتياطية.',
      );
    }

    final manifestBytes = manifestEntry.readBytes();
    if (manifestBytes == null || manifestBytes.isEmpty) {
      throw const BackupException('ملف backup.json فارغ.');
    }

    final dynamic decoded;
    try {
      decoded = jsonDecode(utf8.decode(manifestBytes));
    } catch (e) {
      throw BackupException('تعذّر قراءة JSON داخل النسخة الاحتياطية: $e');
    }

    if (decoded is! Map<String, dynamic>) {
      throw const BackupException('بنية النسخة الاحتياطية غير صالحة.');
    }

    final version = decoded['backupVersion'];
    if (version is! int || version > backupVersion || version < 1) {
      throw BackupException('إصدار النسخة الاحتياطية غير مدعوم: $version');
    }

    final rawZones = decoded['zones'];
    final rawItems = decoded['items'];
    if (rawZones is! List || rawItems is! List) {
      throw const BackupException('حقول الأقسام أو المواد مفقودة من النسخة.');
    }

    final zones = <Zone>[];
    for (final z in rawZones) {
      if (z is! Map) {
        throw const BackupException('عنصر قسم غير صالح في النسخة الاحتياطية.');
      }
      zones.add(Zone.fromMap(Map<String, Object?>.from(z)));
    }

    final items = <StocktakeItem>[];
    final neededAudioEntries = <String, String>{};
    for (final rawItem in rawItems) {
      if (rawItem is! Map) {
        throw const BackupException('عنصر مادة غير صالح في النسخة الاحتياطية.');
      }
      final map = Map<String, Object?>.from(rawItem);
      final archiveEntryName = map['audio_archive_entry'] as String?;
      if (archiveEntryName != null &&
          audioEntries.containsKey(archiveEntryName)) {
        final safeFileName = p.basename(archiveEntryName);
        final destPath = p.join(targetVoiceDir.path, safeFileName);
        final canonicalTarget = p.canonicalize(targetVoiceDir.path);
        final canonicalDest = p.canonicalize(destPath);
        if (!p.isWithin(canonicalTarget, canonicalDest)) {
          throw BackupException('مسار استخراج غير آمن: $archiveEntryName');
        }
        map['audio_path'] = destPath;
        neededAudioEntries[archiveEntryName] = destPath;
      } else {
        map['audio_path'] = null;
      }
      items.add(StocktakeItem.fromMap(map));
    }

    var restoredAudioCount = 0;
    if (neededAudioEntries.isNotEmpty) {
      if (!await targetVoiceDir.exists()) {
        await targetVoiceDir.create(recursive: true);
      }
      for (final pair in neededAudioEntries.entries) {
        final bytes = audioEntries[pair.key]?.readBytes();
        if (bytes != null && bytes.isNotEmpty) {
          await File(pair.value).writeAsBytes(bytes, flush: true);
          restoredAudioCount++;
        }
      }
    }

    return RestoredBackupData(
      zones: zones,
      items: items,
      restoredAudioCount: restoredAudioCount,
    );
  }

  Future<File> saveAutoBackup({
    required List<Zone> zones,
    required List<StocktakeItem> items,
    Directory? baseDir,
  }) async {
    final root = baseDir ?? await getApplicationDocumentsDirectory();
    final backupDir = Directory(p.join(root.path, 'auto_backups'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final bytes = await buildBackupZipBytes(zones: zones, items: items);
    final ts = DateTime.now().millisecondsSinceEpoch;
    final file = File(p.join(backupDir.path, 'auto_backup_$ts.zip'));
    await file.writeAsBytes(bytes, flush: true);

    final existing = backupDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.zip'))
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));

    if (existing.length > maxAutoBackups) {
      for (final old in existing.sublist(maxAutoBackups)) {
        try {
          await old.delete();
        } catch (_) {}
      }
    }

    return file;
  }

  Future<File> createAndShareBackup({
    required List<Zone> zones,
    required List<StocktakeItem> items,
  }) async {
    final root = await getApplicationDocumentsDirectory();
    final backupDir = Directory(p.join(root.path, 'exports'));
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final d = DateTime.now();
    final stamp =
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final file = File(
      p.join(backupDir.path, 'khair-stocktake-backup-$stamp.zip'),
    );
    final bytes = await buildBackupZipBytes(zones: zones, items: items);
    await file.writeAsBytes(bytes, flush: true);

    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'application/zip')],
        subject: 'نسخة احتياطية لجرد خير الشام',
        text:
            'نسخة احتياطية كاملة للجرد (${zones.length} أقسام، ${items.length} مادة)',
      ),
    );
    return file;
  }

  static bool _isSafeArchivePath(String rawPath) {
    if (rawPath.isEmpty) return false;
    if (rawPath.startsWith('/') || rawPath.startsWith(r'\')) return false;
    if (rawPath.contains(r'\')) return false;
    if (rawPath.contains(':')) return false;
    final parts = rawPath.split('/');
    for (final seg in parts) {
      if (seg == '..' || seg == '.') return false;
    }
    return true;
  }
}
