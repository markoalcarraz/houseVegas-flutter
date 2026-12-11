import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/db.dart';
import '../data/remote/api.dart';
import '../domain/enums.dart';
import '../domain/rules.dart';

class SyncReport {
  int applied = 0, conflicts = 0, rejected = 0, pulled = 0;
  @override
  String toString() =>
      'Enviados: $applied · Recibidos: $pulled · Conflictos: $conflicts · Rechazados: $rejected';
}

typedef Progress = void Function(String step, double? fraction);

/// Explicit, user-triggered sync: push the outbox in order, then pull changes since the cursor.
class SyncService {
  SyncService(this.db, this.api, this.deviceId);

  final AppDb db;
  final Api api;
  final String deviceId;
  static const batchSize = 100;

  Future<SyncReport> run({Progress? onProgress}) async {
    final report = SyncReport();
    await _push(report, onProgress);
    await _pull(report, onProgress);
    await db.setMeta('last_sync_at', DateTime.now().toIso8601String());
    return report;
  }

  Future<void> _push(SyncReport report, Progress? onProgress) async {
    final total = await db.watchPendingCount().first;
    var done = 0, afterSeq = 0;
    while (true) {
      final batch = await (db.select(db.syncQueue)
            ..where((q) => q.seq.isBiggerThanValue(afterSeq))
            ..orderBy([(q) => OrderingTerm(expression: q.seq)])
            ..limit(batchSize))
          .get();
      if (batch.isEmpty) return;
      onProgress?.call('Enviando cambios ($done/$total)', total == 0 ? null : done / total);
      final results = await api.push(deviceId, [
        for (final q in batch)
          {
            'idempotencyKey': q.idempotencyKey,
            'entity': q.entity,
            'entityId': q.entityId,
            'op': q.op,
            'baseVersion': q.baseVersion,
            'payload': jsonDecode(q.payloadJson),
          },
      ]);
      final byKey = {for (final r in results) r['idempotencyKey'] as String: r};
      for (final q in batch) {
        final r = byKey[q.idempotencyKey];
        if (r != null) await _applyResult(q, r, report);
      }
      done += batch.length;
      afterSeq = batch.last.seq;
    }
  }

  Future<void> _applyResult(SyncQueueData q, Map<String, dynamic> r, SyncReport report) =>
      db.transaction(() async {
        switch (r['status']) {
          case 'applied' || 'duplicate':
            report.applied++;
            // This write supersedes any older failed attempt for the same row.
            await (db.delete(db.syncQueue)
                  ..where((x) => x.entity.equals(q.entity) & x.entityId.equals(q.entityId) & x.seq.isSmallerOrEqualValue(q.seq)))
                .go();
            final left = await _queued(q.entity, q.entityId);
            await _setRow(q.entity, q.entityId, left.isEmpty ? SyncStatus.synced : SyncStatus.pending,
                version: r['version'] as int);
          case 'conflict':
            report.conflicts++;
            await _markFailed(q, r['error'] as String? ?? 'Conflicto', jsonEncode(r['serverRow']));
            await _setRow(q.entity, q.entityId, SyncStatus.conflict);
          default:
            report.rejected++;
            await _markFailed(q, r['error'] as String? ?? 'Rechazado', null);
            await _setRow(q.entity, q.entityId, SyncStatus.error);
        }
      });

  Future<void> _markFailed(SyncQueueData q, String error, String? conflictJson) =>
      (db.update(db.syncQueue)..where((x) => x.seq.equals(q.seq))).write(SyncQueueCompanion(
        attemptCount: Value(q.attemptCount + 1),
        lastError: Value(error),
        conflictJson: Value(conflictJson),
      ));

  Future<void> _pull(SyncReport report, Progress? onProgress) async {
    var cursor = int.tryParse(await db.getMeta('last_cursor') ?? '') ?? 0;
    final changes = <Map<String, dynamic>>[];
    while (true) {
      onProgress?.call('Descargando cambios (${changes.length})', null);
      final page = await api.pull(cursor);
      changes.addAll((page['changes'] as List).cast<Map<String, dynamic>>());
      cursor = page['cursor'] as int;
      if (page['hasMore'] != true) break;
    }
    onProgress?.call('Guardando ${changes.length} cambios', null);
    await db.transaction(() async {
      // A row may arrive before its parent (parent edited later = higher version).
      await db.customStatement('PRAGMA defer_foreign_keys = ON');
      final pending = {for (final q in await db.select(db.syncQueue).get()) '${q.entity}/${q.entityId}'};
      for (final c in changes) {
        final entity = c['entity'] as String;
        final data = c['data'] as Map<String, dynamic>;
        // Never overwrite local unsent edits; the server resolves them on the next push.
        if (pending.contains('$entity/${data['id']}')) continue;
        if (await upsertFromServer(db, entity, data)) report.pulled++;
      }
      await db.setMeta('last_cursor', '$cursor');
    });
  }

  Future<void> _setRow(String entity, String id, SyncStatus status, {int? version}) =>
      setRowSyncStatus(db, entity, id, status, version: version);

  Future<List<SyncQueueData>> _queued(String entity, String id) =>
      (db.select(db.syncQueue)..where((x) => x.entity.equals(entity) & x.entityId.equals(id))).get();
}

// ---------- shared helpers (also used by conflict resolution) ----------

Future<bool> upsertFromServer(AppDb db, String entity, Map<String, dynamic> data) async {
  final table = db.syncTables[entity];
  final fromJson = AppDb.fromJsonByEntity[entity];
  if (table == null || fromJson == null) return false;
  await db.into(table).insertOnConflictUpdate(fromJson({...data, 'syncStatus': SyncStatus.synced.name}));
  return true;
}

Future<void> setRowSyncStatus(AppDb db, String entity, String id, SyncStatus status, {int? version}) {
  final table = db.syncTables[entity];
  if (table == null) return Future.value();
  return db.customUpdate(
    'UPDATE ${table.actualTableName} SET sync_status = ?${version == null ? '' : ', version = ?'} WHERE id = ?',
    variables: [Variable(status.name), if (version != null) Variable(version), Variable(id)],
    updates: {table},
  );
}

/// Conflict: discard my change and take the server's row.
Future<void> useServerVersion(AppDb db, SyncQueueData q) => db.transaction(() async {
      final row = q.conflictJson == null ? null : jsonDecode(q.conflictJson!) as Map<String, dynamic>?;
      await (db.delete(db.syncQueue)..where((x) => x.entity.equals(q.entity) & x.entityId.equals(q.entityId))).go();
      if (row != null) await upsertFromServer(db, q.entity, row);
    });

/// Conflict: keep my change; it will overwrite the server on the next sync.
Future<void> keepMyVersion(AppDb db, SyncQueueData q) => db.transaction(() async {
      final serverVersion = (jsonDecode(q.conflictJson ?? '{}') as Map<String, dynamic>?)?['version'] as int?;
      if (serverVersion == null) throw DomainException('No hay versión del servidor para este conflicto');
      await (db.update(db.syncQueue)..where((x) => x.entity.equals(q.entity) & x.entityId.equals(q.entityId)))
          .write(SyncQueueCompanion(
        baseVersion: Value(serverVersion),
        lastError: const Value(null),
        conflictJson: const Value(null),
      ));
      await setRowSyncStatus(db, q.entity, q.entityId, SyncStatus.pending);
    });

/// Rejected change: drop it. Rows never accepted by the server are removed locally;
/// otherwise the next sync re-downloads everything to restore the server's copy.
Future<void> discardChange(AppDb db, SyncQueueData q) => db.transaction(() async {
      await (db.delete(db.syncQueue)..where((x) => x.entity.equals(q.entity) & x.entityId.equals(q.entityId))).go();
      final table = db.syncTables[q.entity]!;
      final row = await db
          .customSelect('SELECT version FROM ${table.actualTableName} WHERE id = ?', variables: [Variable(q.entityId)])
          .getSingleOrNull();
      if (row != null && row.read<int>('version') == 0) {
        try {
          await db.customUpdate('DELETE FROM ${table.actualTableName} WHERE id = ?',
              variables: [Variable(q.entityId)], updates: {table}, updateKind: UpdateKind.delete);
        } catch (_) {
          throw DomainException('Tiene registros dependientes sin sincronizar; descártalos primero');
        }
      } else {
        await setRowSyncStatus(db, q.entity, q.entityId, SyncStatus.synced);
        // ponytail: full re-pull to restore one row; fine for one building's data.
        await db.setMeta('last_cursor', '0');
      }
    });
