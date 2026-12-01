import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum DbOpKind { insert, update, delete }

/// One database change, in a form that can be saved on the device.
class DbOp {
  DbOp.insert(this.table, List<Map<String, dynamic>> rows)
    : kind = DbOpKind.insert,
      rows = [for (final r in rows) Map<String, dynamic>.of(r)],
      values = const {},
      id = null,
      ids = const [];

  DbOp.update(this.table, Object this.id, Map<String, dynamic> values)
    : kind = DbOpKind.update,
      values = Map<String, dynamic>.of(values),
      rows = const [],
      ids = const [];

  DbOp.delete(this.table, List<String> ids)
    : kind = DbOpKind.delete,
      ids = List.of(ids),
      rows = const [],
      values = const {},
      id = null;

  final DbOpKind kind;
  final String table;
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> values;

  /// Row id of an update (a uuid, or 1 for the single-row tables).
  final Object? id;
  final List<String> ids;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'table': table,
    if (kind == DbOpKind.insert) 'rows': rows,
    if (kind == DbOpKind.update) ...{'id': id, 'values': values},
    if (kind == DbOpKind.delete) 'ids': ids,
  };

  static DbOp fromJson(Map<String, dynamic> j) {
    final table = j['table'] as String;
    return switch (DbOpKind.values.byName(j['kind'] as String)) {
      DbOpKind.insert => DbOp.insert(table, [for (final r in j['rows'] as List) Map<String, dynamic>.from(r as Map)]),
      DbOpKind.update => DbOp.update(table, j['id'] as Object, Map<String, dynamic>.from(j['values'] as Map)),
      DbOpKind.delete => DbOp.delete(table, List<String>.from(j['ids'] as List)),
    };
  }

  static const _newColumns = ['error_code', 'gateway_device', 'sim_slot', 'sender_number', 'device_id'];
  static const _olderReasons = {
    'radioOff': 'networkBusy',
    'noService': 'networkBusy',
    'carrierRejected': 'lowBalance',
    'deviceLimit': 'lowBalance',
  };

  /// This change rewritten for a database without the latest migration, or
  /// null when [errorCode] is not about that.
  DbOp? forOldSchema(String? errorCode) {
    if (table != 'delivery_logs' || (errorCode != 'PGRST204' && errorCode != '23514')) return null;
    Map<String, dynamic> old(Map<String, dynamic> m) => {
      for (final e in m.entries)
        if (errorCode != 'PGRST204' || !_newColumns.contains(e.key))
          e.key: e.key == 'reason' ? (_olderReasons[e.value] ?? e.value) : e.value,
    };
    return switch (kind) {
      DbOpKind.insert => DbOp.insert(table, rows.map(old).toList()),
      DbOpKind.update => DbOp.update(table, id!, old(values)),
      DbOpKind.delete => null,
    };
  }
}

/// Every change to the database goes through this queue. Online it is
/// uploaded at once; offline it stays saved on the device and is uploaded —
/// in the same order — when the internet returns. A change is removed from
/// the device only after the database has accepted it.
class Outbox {
  Outbox({required this.send, required this.storageKey, this.onChanged, this.onRejected});

  final Future<void> Function(DbOp op) send;
  final String storageKey;

  /// The number of waiting changes changed.
  final void Function()? onChanged;

  /// The database refused a change (not a network problem). It is set aside
  /// on the device and tried again at the next app start.
  final void Function(Object error)? onRejected;

  static const _retryAfter = Duration(seconds: 10);
  static const _timeout = Duration(seconds: 20);

  final List<DbOp> _queue = [];
  final List<DbOp> _rejected = [];
  Future<bool>? _flushing;
  Future<void> _saving = Future<void>.value();
  Timer? _retry;
  bool _disposed = false;

  int get pending => _queue.length;

  /// True while the row [id] of [table] has not reached the database at all.
  bool isUnsent(String table, String id) =>
      _queue.any((o) => o.kind == DbOpKind.insert && o.table == table && o.rows.any((r) => r['id'] == id));

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(storageKey);
      if (raw == null) return;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      DbOp op(Object? o) => DbOp.fromJson(Map<String, dynamic>.from(o as Map));
      // Refused changes get one more try (e.g. after a migration was run).
      _queue.insertAll(0, [...(j['rejected'] as List).map(op), ...(j['queue'] as List).map(op)]);
      onChanged?.call();
    } catch (_) {
      // Unreadable storage — start with an empty queue.
    }
  }

  /// Queues [op] and starts uploading. Completes once it is saved safely on
  /// the device (not when it has been uploaded).
  Future<void> add(DbOp op) {
    if (!_mergeIntoUnsentInsert(op)) _queue.add(op);
    final saved = _save();
    onChanged?.call();
    unawaited(flush());
    return saved;
  }

  /// An update to a row that is still waiting to be inserted changes that
  /// insert, so the database only ever sees the row's latest state — an
  /// offline-sent message never appears online as "pending".
  bool _mergeIntoUnsentInsert(DbOp op) {
    if (op.kind != DbOpKind.update) return false;
    // The first op may be on the wire right now; leave it untouched.
    for (var i = _flushing == null ? 0 : 1; i < _queue.length; i++) {
      final q = _queue[i];
      if (q.kind != DbOpKind.insert || q.table != op.table) continue;
      for (final row in q.rows) {
        if (row['id'] == op.id) {
          row.addAll(op.values);
          return true;
        }
      }
    }
    return false;
  }

  /// Uploads waiting changes. True when nothing is left to upload.
  Future<bool> flush() => _flushing ??= _flush().whenComplete(() => _flushing = null);

  Future<bool> _flush() async {
    _retry?.cancel();
    // Let [flush] record that an upload is running before the first send.
    await Future<void>.value();
    while (_queue.isNotEmpty && !_disposed) {
      final op = _queue.first;
      try {
        await send(op).timeout(_timeout);
      } catch (e) {
        if (!isRefusal(e)) {
          if (!_disposed) _retry = Timer(_retryAfter, () => unawaited(flush()));
          return false;
        }
        _rejected.add(op);
        onRejected?.call(e);
      }
      _queue.removeAt(0);
      await _save();
      onChanged?.call();
    }
    return _queue.isEmpty;
  }

  /// A real "no" from the database, as opposed to no internet, a server
  /// outage or an expired sign-in (all of which are retried).
  static bool isRefusal(Object e) {
    if (e is! PostgrestException) return false;
    final code = e.code ?? '';
    if (code.startsWith('PGRST3') || code == '401' || code == '408' || code == '429') return false;
    return !(code.length == 3 && code.startsWith('5'));
  }

  Future<void> _save() => _saving = _saving.then((_) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_queue.isEmpty && _rejected.isEmpty) {
        await prefs.remove(storageKey);
      } else {
        await prefs.setString(
          storageKey,
          jsonEncode({
            'queue': [for (final o in _queue) o.toJson()],
            'rejected': [for (final o in _rejected) o.toJson()],
          }),
        );
      }
    } catch (_) {
      // Storage unavailable — the queue still uploads from memory.
    }
  });

  void dispose() {
    _disposed = true;
    _retry?.cancel();
  }
}
