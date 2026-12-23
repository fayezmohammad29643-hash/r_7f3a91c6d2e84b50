import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'notes_schema.dart';
import 'notes_search_index.dart';
import '../../features/notes/data/note_reference_index.dart';

/// Local profile model. User profile data remains separate from note content.
class UserModel {
  final String id;
  final String name;
  final String email;
  final String? avatarUrl;
  final String updatedAt;
  final bool isSynced;

  const UserModel({
    required this.id,
    required this.name,
    required this.email,
    this.avatarUrl,
    required this.updatedAt,
    this.isSynced = false,
  });

  UserModel copyWith({
    String? id,
    String? name,
    String? email,
    String? avatarUrl,
    String? updatedAt,
    bool? isSynced,
  }) {
    return UserModel(
      id: id ?? this.id,
      name: name ?? this.name,
      email: email ?? this.email,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      updatedAt: updatedAt ?? this.updatedAt,
      isSynced: isSynced ?? this.isSynced,
    );
  }

  Map<String, Object?> toMap() {
    return {
      'id': id,
      'name': name,
      'email': email,
      'avatar_url': avatarUrl,
      'updated_at': updatedAt,
      'is_synced': isSynced ? 1 : 0,
    };
  }

  factory UserModel.fromMap(Map<String, Object?> map) {
    final syncValue = map['is_synced'];
    return UserModel(
      id: map['id']?.toString() ?? 'local_user_1',
      name: map['name']?.toString() ?? 'مستخدم ملتزم',
      email: map['email']?.toString() ?? 'user@observant.app',
      avatarUrl: map['avatar_url']?.toString(),
      updatedAt:
          map['updated_at']?.toString() ?? DateTime.now().toIso8601String(),
      isSynced: syncValue == true || syncValue == 1 || syncValue == '1',
    );
  }
}

/// SQLite database for local user data and the notes library.
///
/// Quran reference databases are separate and read-only. This database stores
/// mutable user-owned content. The v15 migration replaces block-backed notes
/// with Markdown while preserving account rows and independent note Metadata.
class LocalUserDB {
  LocalUserDB._();
  static final LocalUserDB instance = LocalUserDB._();

  static const String _databaseFileName = 'user_data.db';
  static const int _databaseVersion = 16;
  static const String _defaultUserId = 'local_user_1';
  static const String _defaultUserName = 'مستخدم ملتزم';
  static const String _defaultUserEmail = 'user@observant.app';

  static Database? _database;
  static Future<Database>? _databaseOpening;

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    final pending = _databaseOpening;
    if (pending != null) return pending;

    final opening = _initDB(_databaseFileName);
    _databaseOpening = opening;
    try {
      _database = await opening;
      return _database!;
    } finally {
      _databaseOpening = null;
    }
  }

  Future<Database> _initDB(String fileName) async {
    final databasesPath = await getDatabasesPath();
    final path = join(databasesPath, fileName);
    var clearLegacyNoteFiles = false;

    final db = await openDatabase(
      path,
      version: _databaseVersion,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
      onCreate: (db, version) async {
        await _createUserAccountTable(db);
        await _insertDefaultUserIfEmpty(db);
        await NotesSchema.create(db);
        await NotesSearchIndex.ensure(db);
        await NoteReferenceIndex.ensure(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // Pre-v9 databases are the documented one-time pre-release reset.
        // Databases at v9-v14 are upgraded directly to the new Markdown schema.
        if (oldVersion < 9) {
          await _ensureUserAccountSchema(db);
          await _insertDefaultUserIfEmpty(db);
          await _resetNotesSchema(db);
          clearLegacyNoteFiles = true;
        } else if (oldVersion < 15) {
          await NotesSchema.upgradeToMarkdownV1(db);
        }
        if (oldVersion < 16) {
          await upgradeToV16(db);
        } else {
          await NotesSearchIndex.ensure(db);
          await NoteReferenceIndex.ensure(db);
        }
      },
    );

    if (Platform.isAndroid &&
        await NotesSearchIndex.resetFts5CapabilityCircuitIfAvailable(db)) {
      // The bundled SQLite engine now exposes FTS5. Re-enable the disposable
      // projection on databases previously opened with Android's system SQLite.
      await NotesSearchIndex.ensure(db, rebuildPendingOnExisting: false);
    }

    if (clearLegacyNoteFiles) {
      try {
        final documents = await getApplicationDocumentsDirectory();
        final support = await getApplicationSupportDirectory();
        final legacyNotesPaths = <String>{
          join(documents.path, 'notes'),
          join(support.path, 'notes'),
        };
        for (final path in legacyNotesPaths) {
          final legacyNotesDirectory = Directory(path);
          if (await legacyNotesDirectory.exists()) {
            await legacyNotesDirectory.delete(recursive: true);
          }
        }
      } catch (error) {
        debugPrint('LocalUserDB: legacy note-media cleanup failed: $error');
      }
    }
    return db;
  }

  /// Applies the v16 derived-index migration to an existing v15 Markdown
  /// database. Kept as one entry point so the production upgrade path and the
  /// v15 migration acceptance test exercise exactly the same operations.
  static Future<void> upgradeToV16(Database db) async {
    await NotesSchema.ensureDerivedIndexSchema(db);
    await NotesSearchIndex.ensure(db);
    await NoteReferenceIndex.ensure(db);
    await NotesSearchIndex.rebuildPending(db);
    await NoteReferenceIndex.rebuildPending(db);
  }

  Future<void> _resetNotesSchema(DatabaseExecutor db) async {
    const triggers = <String>[
      'trg_note_pages_fts_insert',
      'trg_note_pages_fts_update',
      'trg_note_pages_fts_delete',
      'trg_note_blocks_fts_insert',
      'trg_note_blocks_fts_update',
      'trg_note_blocks_fts_delete',
      'trg_note_links_fts_insert',
      'trg_note_links_fts_update',
      'trg_note_links_fts_delete',
    ];
    for (final trigger in triggers) {
      await db.execute('DROP TRIGGER IF EXISTS $trigger');
    }
    await db.execute('DROP TABLE IF EXISTS note_pages_fts');

    // Children first because foreign-key enforcement is enabled.
    for (final table in <String>[
      'note_attachments',
      'note_blocks',
      'note_links',
      'note_revisions',
      'note_pages',
      'note_categories',
      'note_templates',
      'note_sync_queue',
      'note_library_meta',
      'note_search_index_batch',
      'note_sync_queue',
    ]) {
      await db.execute('DROP TABLE IF EXISTS $table');
    }
    await NotesSchema.create(db);
    await NotesSearchIndex.ensure(db);
  }

  Future<void> _createUserAccountTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS user_account (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        email TEXT NOT NULL,
        avatar_url TEXT,
        updated_at TEXT NOT NULL,
        is_synced INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  /// Adds missing known columns without dropping existing account information
  /// or unknown legacy columns. Defaults make ALTER TABLE safe on populated DBs.
  Future<void> _ensureUserAccountSchema(DatabaseExecutor db) async {
    await _createUserAccountTable(db);
    final info = await db.rawQuery('PRAGMA table_info(user_account)');
    final columns = info
        .map((row) => row['name']?.toString())
        .whereType<String>()
        .toSet();

    final additions = <String, String>{
      'id': 'TEXT',
      'name': "TEXT NOT NULL DEFAULT 'مستخدم ملتزم'",
      'email': "TEXT NOT NULL DEFAULT 'user@observant.app'",
      'avatar_url': 'TEXT',
      'updated_at': "TEXT NOT NULL DEFAULT '1970-01-01T00:00:00.000'",
      'is_synced': 'INTEGER NOT NULL DEFAULT 0',
    };

    for (final entry in additions.entries) {
      if (!columns.contains(entry.key)) {
        await db.execute(
          'ALTER TABLE user_account ADD COLUMN ${entry.key} ${entry.value}',
        );
      }
    }

    // Existing records receive stable local identifiers only when they lack one.
    final missingIds = await db.rawQuery(
      "SELECT rowid FROM user_account WHERE id IS NULL OR TRIM(CAST(id AS TEXT)) = ''",
    );
    for (final row in missingIds) {
      final rowId = row['rowid'];
      await db.update(
        'user_account',
        {'id': 'legacy_user_$rowId'},
        where: 'rowid = ?',
        whereArgs: [rowId],
      );
    }
  }

  Future<void> _insertDefaultUserIfEmpty(DatabaseExecutor db) async {
    final count =
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM user_account'),
        ) ??
        0;
    if (count > 0) return;

    await db.insert('user_account', {
      'id': _defaultUserId,
      'name': _defaultUserName,
      'email': _defaultUserEmail,
      'avatar_url': null,
      'updated_at': DateTime.now().toIso8601String(),
      'is_synced': 0,
    });
  }

  /// Retrieves the local profile, creating a default record only when no user
  /// record exists. Existing profile rows are never overwritten by migration.
  Future<UserModel> getUser() async {
    final db = await database;
    final maps = await db.query('user_account', limit: 1, orderBy: 'rowid ASC');

    if (maps.isNotEmpty) return UserModel.fromMap(maps.first);

    await _insertDefaultUserIfEmpty(db);
    final inserted = await db.query(
      'user_account',
      limit: 1,
      orderBy: 'rowid ASC',
    );
    return UserModel.fromMap(inserted.first);
  }

  /// Updates the local profile. Note content is never sent to a cloud service.
  Future<void> updateUser(UserModel user) async {
    final db = await database;
    final updated = user.copyWith(
      updatedAt: DateTime.now().toIso8601String(),
      isSynced: false,
    );
    final changed = await db.update(
      'user_account',
      updated.toMap(),
      where: 'id = ?',
      whereArgs: [user.id],
    );
    if (changed == 0) {
      await db.insert('user_account', updated.toMap());
    }
  }

  Future<void> close() async {
    final db = _database;
    _database = null;
    _databaseOpening = null;
    if (db != null && db.isOpen) await db.close();
  }
}
