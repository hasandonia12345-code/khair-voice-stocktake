import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/audit_log_entry.dart';
import '../models/catalog_product.dart';
import '../models/stocktake_item.dart';
import '../models/zone.dart';

class StocktakeDb {
  final DatabaseFactory? _customFactory;
  final String? _customDbPath;
  Database? _db;

  StocktakeDb({
    DatabaseFactory? databaseFactory,
    String? customDbPath,
  })  : _customFactory = databaseFactory,
        _customDbPath = customDbPath;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _open();
    return _db!;
  }

  Future<Database> _open() async {
    final String path;
    if (_customDbPath != null) {
      path = _customDbPath;
    } else {
      final dir = await getApplicationDocumentsDirectory();
      path = p.join(dir.path, 'khair_voice_stocktake.db');
    }

    final openOptions = OpenDatabaseOptions(
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE zones (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            created_at TEXT NOT NULL
          )
        ''');

        await db.execute('''
          CREATE TABLE stocktake_items (
            id TEXT PRIMARY KEY,
            zone_id TEXT NOT NULL,
            barcode TEXT NOT NULL,
            name TEXT NOT NULL DEFAULT '',
            quantity REAL NOT NULL DEFAULT 1,
            unit TEXT NOT NULL DEFAULT 'piece',
            raw_price REAL,
            price_currency TEXT NOT NULL DEFAULT 'syp',
            raw_cost REAL,
            cost_currency TEXT NOT NULL DEFAULT 'syp',
            category TEXT NOT NULL DEFAULT 'عام',
            transcript TEXT,
            audio_path TEXT,
            status TEXT NOT NULL DEFAULT 'saved',
            confidence REAL,
            missing_fields TEXT,
            pending_quantity_delta REAL NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            FOREIGN KEY (zone_id) REFERENCES zones(id) ON DELETE CASCADE
          )
        ''');

        await db.execute(
          'CREATE INDEX idx_items_zone ON stocktake_items(zone_id)',
        );
        await db.execute(
          'CREATE INDEX idx_items_barcode ON stocktake_items(barcode)',
        );
        await db.execute(
          'CREATE INDEX idx_items_status ON stocktake_items(status)',
        );

        await _createV3Tables(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE stocktake_items '
            'ADD COLUMN pending_quantity_delta REAL NOT NULL DEFAULT 0',
          );
        }
        if (oldVersion < 3) {
          await _createV3Tables(db);
        }
      },
    );

    if (_customFactory != null) {
      return _customFactory.openDatabase(path, options: openOptions);
    }
    return openDatabase(
      path,
      version: openOptions.version,
      onCreate: openOptions.onCreate,
      onUpgrade: openOptions.onUpgrade,
    );
  }

  static Future<void> _createV3Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS catalog_products (
        barcode TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        price REAL NOT NULL DEFAULT 0,
        price_currency TEXT NOT NULL DEFAULT 'syp',
        cost REAL,
        cost_currency TEXT NOT NULL DEFAULT 'syp',
        unit TEXT NOT NULL DEFAULT 'piece',
        category TEXT NOT NULL DEFAULT 'عام'
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS audit_logs (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        barcode TEXT NOT NULL,
        item_name TEXT NOT NULL,
        action TEXT NOT NULL,
        old_quantity REAL,
        new_quantity REAL,
        created_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_audit_created ON audit_logs(created_at)',
    );
  }

  Future<void> close() async {
    final db = _db;
    _db = null;
    if (db != null) {
      await db.close();
    }
  }

  // Zones CRUD
  Future<void> insertZone(Zone zone) async {
    final db = await database;
    await db.insert(
      'zones',
      zone.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateZoneName(String zoneId, String newName) async {
    final db = await database;
    await db.update(
      'zones',
      {'name': newName},
      where: 'id = ?',
      whereArgs: [zoneId],
    );
  }

  Future<void> deleteZone(String zoneId) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete(
        'stocktake_items',
        where: 'zone_id = ?',
        whereArgs: [zoneId],
      );
      await txn.delete('zones', where: 'id = ?', whereArgs: [zoneId]);
    });
  }

  Future<List<Zone>> getZones() async {
    final db = await database;
    final rows = await db.query('zones', orderBy: 'created_at ASC');
    return rows.map(Zone.fromMap).toList();
  }

  Future<List<ZoneSummary>> getZoneSummaries() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT
        z.id,
        z.name,
        z.created_at,
        COUNT(i.id) AS item_count,
        COALESCE(SUM(i.quantity + i.pending_quantity_delta), 0) AS total_pieces,
        COALESCE(SUM(CASE WHEN i.status = 'pending_audio' THEN 1 ELSE 0 END), 0) AS pending_audio_count,
        COALESCE(SUM(CASE WHEN i.status = 'parsed' THEN 1 ELSE 0 END), 0) AS parsed_count
      FROM zones z
      LEFT JOIN stocktake_items i ON i.zone_id = z.id
      GROUP BY z.id, z.name, z.created_at
      ORDER BY z.created_at ASC
    ''');

    return rows.map((row) {
      return ZoneSummary(
        zone: Zone(
          id: row['id'] as String,
          name: row['name'] as String,
          createdAt: DateTime.parse(row['created_at'] as String),
        ),
        itemCount: (row['item_count'] as num).toInt(),
        totalPieces: (row['total_pieces'] as num).toDouble(),
        pendingAudioCount: (row['pending_audio_count'] as num).toInt(),
        parsedCount: (row['parsed_count'] as num).toInt(),
      );
    }).toList();
  }

  // Items CRUD
  Future<void> upsertItem(StocktakeItem item) async {
    final db = await database;
    await db.insert(
      'stocktake_items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<StocktakeItem?> updateItemAtomically(
    String itemId,
    StocktakeItem? Function(StocktakeItem latest) transform,
  ) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'stocktake_items',
        where: 'id = ?',
        whereArgs: [itemId],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final updated = transform(StocktakeItem.fromMap(rows.first));
      if (updated == null) return null;
      await txn.update(
        'stocktake_items',
        updated.toMap(),
        where: 'id = ?',
        whereArgs: [itemId],
      );
      return updated;
    });
  }

  Future<void> deleteItem(String itemId) async {
    final db = await database;
    await db.delete(
      'stocktake_items',
      where: 'id = ?',
      whereArgs: [itemId],
    );
  }

  Future<StocktakeItem?> getItemById(String itemId) async {
    final db = await database;
    final rows = await db.query(
      'stocktake_items',
      where: 'id = ?',
      whereArgs: [itemId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return StocktakeItem.fromMap(rows.first);
  }

  Future<List<StocktakeItem>> getItemsByZone(String zoneId) async {
    final db = await database;
    final rows = await db.query(
      'stocktake_items',
      where: 'zone_id = ?',
      whereArgs: [zoneId],
      orderBy: 'updated_at DESC',
    );
    return rows.map(StocktakeItem.fromMap).toList();
  }

  Future<List<StocktakeItem>> getAllItems() async {
    final db = await database;
    final rows = await db.query(
      'stocktake_items',
      orderBy: 'updated_at DESC',
    );
    return rows.map(StocktakeItem.fromMap).toList();
  }

  Future<List<StocktakeItem>> findByBarcode(String barcode) async {
    final db = await database;
    final rows = await db.query(
      'stocktake_items',
      where: 'barcode = ?',
      whereArgs: [barcode.trim()],
      orderBy: 'updated_at DESC',
    );
    return rows.map(StocktakeItem.fromMap).toList();
  }

  Future<List<StocktakeItem>> getQueueItems() async {
    final db = await database;
    final rows = await db.query(
      'stocktake_items',
      where: 'status IN (?, ?)',
      whereArgs: [
        StocktakeItemStatus.pendingAudio.dbValue,
        StocktakeItemStatus.parsed.dbValue,
      ],
      orderBy: 'created_at ASC',
    );
    return rows.map(StocktakeItem.fromMap).toList();
  }

  Future<List<StocktakeItem>> getPendingAudioItems() async {
    final db = await database;
    final rows = await db.query(
      'stocktake_items',
      where: 'status = ?',
      whereArgs: [StocktakeItemStatus.pendingAudio.dbValue],
      orderBy: 'created_at ASC',
    );
    return rows.map(StocktakeItem.fromMap).toList();
  }

  Future<void> clearAllData() async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('stocktake_items');
      await txn.delete('zones');
      await txn.delete('audit_logs');
    });
  }

  Future<void> replaceAllStocktakeData({
    required List<Zone> zones,
    required List<StocktakeItem> items,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('stocktake_items');
      await txn.delete('zones');
      final batch = txn.batch();
      for (final z in zones) {
        batch.insert(
          'zones',
          z.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final item in items) {
        batch.insert(
          'stocktake_items',
          item.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  // Catalog CRUD
  Future<int> replaceCatalogProducts(List<CatalogProduct> products) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('catalog_products');
      const chunkSize = 500;
      for (var i = 0; i < products.length; i += chunkSize) {
        final end =
            (i + chunkSize < products.length) ? i + chunkSize : products.length;
        final batch = txn.batch();
        for (var j = i; j < end; j++) {
          batch.insert(
            'catalog_products',
            products[j].toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await batch.commit(noResult: true);
      }
    });
    return products.length;
  }

  Future<CatalogProduct?> findCatalogByBarcode(String barcode) async {
    final db = await database;
    final rows = await db.query(
      'catalog_products',
      where: 'barcode = ?',
      whereArgs: [barcode.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return CatalogProduct.fromMap(rows.first);
  }

  Future<int> getCatalogCount() async {
    final db = await database;
    final rows =
        await db.rawQuery('SELECT COUNT(*) AS cnt FROM catalog_products');
    if (rows.isEmpty) return 0;
    return (rows.first['cnt'] as num).toInt();
  }

  Future<void> clearCatalog() async {
    final db = await database;
    await db.delete('catalog_products');
  }

  // Audit Log CRUD
  Future<void> insertAuditLog(AuditLogEntry entry) async {
    final db = await database;
    await db.insert(
      'audit_logs',
      entry.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<AuditLogEntry>> getRecentAuditLogs({int limit = 100}) async {
    final db = await database;
    final rows = await db.query(
      'audit_logs',
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(AuditLogEntry.fromMap).toList();
  }
}
