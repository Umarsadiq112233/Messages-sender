import 'package:supabase_flutter/supabase_flutter.dart';

import '../local/outbox.dart';
import '../models.dart';

/// Everything the panel reads from / writes to Supabase.
/// Table layout: supabase/schema.sql.
class SupabaseRepo {
  SupabaseRepo(this.db);

  final SupabaseClient db;

  static const _page = 1000; // PostgREST returns at most 1000 rows per request

  // ───────────────────────── Load ─────────────────────────

  Future<List<Map<String, dynamic>>> _all(
    String table, {
    String columns = '*',
    String orderBy = 'created_at',
    bool ascending = false,
  }) async {
    final rows = <Map<String, dynamic>>[];
    for (var from = 0; ; from += _page) {
      final chunk = await db
          .from(table)
          .select(columns)
          .order(orderBy, ascending: ascending)
          .range(from, from + _page - 1);
      rows.addAll(chunk);
      if (chunk.length < _page) break;
    }
    return rows;
  }

  Future<List<Group>> groups() async => (await _all('groups', ascending: true)).map(groupFromRow).toList();

  Future<List<Contact>> contacts() async => (await _all('contacts')).map(contactFromRow).toList();

  Future<List<Campaign>> campaigns() async {
    final camps = await _all('campaigns');
    final logs = await _all('delivery_logs', orderBy: 'position', ascending: true);
    final byCampaign = <String, List<DeliveryLog>>{};
    for (final r in logs) {
      byCampaign.putIfAbsent(r['campaign_id'] as String, () => []).add(logFromRow(r));
    }
    return [for (final c in camps) campaignFromRow(c, byCampaign[c['id']] ?? [])];
  }

  Future<List<Activity>> activities({int limit = 60}) async {
    final rows = await db.from('activities').select().order('created_at', ascending: false).limit(limit);
    return rows.map(activityFromRow).whereType<Activity>().toList();
  }

  Future<Map<String, dynamic>?> settings() => db.from('app_settings').select().eq('id', 1).maybeSingle();

  Future<Map<String, dynamic>?> gateway() => db.from('gateway').select().eq('id', 1).maybeSingle();

  // ───────────────────────── Writes ─────────────────────────

  /// Applies one queued change. Inserts are idempotent (a retry after a
  /// lost reply never duplicates a row). A database that has not run the
  /// latest migration rejects new columns / reasons; those are dropped or
  /// mapped to older values so the message record still lands.
  Future<void> apply(DbOp op) async {
    try {
      await _apply(op);
    } on PostgrestException catch (e) {
      final older = op.forOldSchema(e.code);
      if (older == null) rethrow;
      await _apply(older);
    }
  }

  Future<void> _apply(DbOp op) async {
    switch (op.kind) {
      case DbOpKind.insert:
        for (var i = 0; i < op.rows.length; i += 500) {
          await db.from(op.table).upsert(op.rows.skip(i).take(500).toList(), ignoreDuplicates: true);
        }
      case DbOpKind.update:
        await db.from(op.table).update(op.values).eq('id', op.id!);
      case DbOpKind.delete:
        for (var i = 0; i < op.ids.length; i += 200) {
          await db.from(op.table).delete().inFilter('id', op.ids.skip(i).take(200).toList());
        }
    }
  }

  /// This account's sender numbers; null when the table does not exist yet
  /// (supabase/gateway_senders.sql has not been run).
  Future<List<SenderNumber>?> senders() async {
    try {
      final rows = await db.from('sender_numbers').select().order('created_at', ascending: true);
      return rows.map(SenderNumber.fromRow).toList();
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' || e.code == '42P01') return null;
      rethrow;
    }
  }

  // ─────────────────── Gateway phone (the sending side) ───────────────────

  /// Running campaigns (oldest first) carrying only their pending logs,
  /// in send order — the work list for the Android gateway phone.
  Future<List<Campaign>> runningCampaigns() async {
    final rows = await db.from('campaigns').select().eq('state', 'running').order('created_at', ascending: true);
    final result = <Campaign>[];
    for (final r in rows) {
      final logs = await db
          .from('delivery_logs')
          .select()
          .eq('campaign_id', r['id'] as String)
          .eq('status', 'pending')
          .order('position', ascending: true);
      result.add(campaignFromRow(r, logs.map(logFromRow).toList()));
    }
    return result;
  }

  Future<CampaignState?> campaignState(String campaignId) async {
    final row = await db.from('campaigns').select('state').eq('id', campaignId).maybeSingle();
    return row == null ? null : _enum(CampaignState.values, row['state']);
  }

  /// True once every message of the campaign has a final result. A campaign
  /// whose messages have not arrived yet is never reported as finished.
  Future<bool> allLogsFinished(String campaignId) async {
    final open = await db
        .from('delivery_logs')
        .select('id')
        .eq('campaign_id', campaignId)
        .inFilter('status', ['pending', 'sending'])
        .limit(1);
    if (open.isNotEmpty) return false;
    final any = await db.from('delivery_logs').select('id').eq('campaign_id', campaignId).limit(1);
    return any.isNotEmpty;
  }

  /// Claims a log for sending, atomically: the update only lands
  /// while the log is still `pending`, and the caller learns whether
  /// IT won the claim. Two gateway phones signed into the same account
  /// (or a restarted gateway racing its old self) can therefore never
  /// send the same message twice — the loser sees false and skips it.
  /// Unlike [updateLog] this writes the real `sending` status — the
  /// gateway phone owns that transition.
  Future<bool> claimLog(String logId) async {
    final rows = await db
        .from('delivery_logs')
        .update({'status': 'sending'})
        .eq('id', logId)
        .eq('status', 'pending')
        .select('id');
    return rows.isNotEmpty;
  }

  /// SMS units actually sent today (local calendar day), counting each
  /// delivered log by its campaign's segment count — the same unit the
  /// daily limit is measured in. The gateway uses this to enforce the
  /// limit on the sending side, not just warn about it in the panel.
  Future<int> sentSmsToday() async {
    final now = DateTime.now();
    final startUtc = DateTime(now.year, now.month, now.day).toUtc().toIso8601String();
    var total = 0;
    for (var from = 0; ; from += _page) {
      final rows = await db
          .from('delivery_logs')
          .select('campaigns(segments)')
          .eq('status', 'sent')
          .gte('sent_at', startUtc)
          .range(from, from + _page - 1);
      for (final r in rows) {
        final segs = ((r['campaigns'] as Map?)?['segments'] as num?)?.toInt() ?? 1;
        total += segs < 1 ? 1 : segs;
      }
      if (rows.length < _page) break;
    }
    return total;
  }

  /// Logs left `sending` by a gateway that died mid-send. The SMS may
  /// already have gone out, so they are marked unconfirmed — never re-sent.
  Future<void> closeInterruptedSends() async {
    final rows = await db.from('campaigns').select('id').eq('state', 'running');
    if (rows.isEmpty) return;
    await db
        .from('delivery_logs')
        .update({'status': 'unconfirmed', 'reason': null, 'sent_at': DateTime.now().toUtc().toIso8601String()})
        .inFilter('campaign_id', [for (final r in rows) r['id'] as String])
        .eq('status', 'sending');
  }

  Future<void> completeCampaign(String campaignId) => db
      .from('campaigns')
      .update({'state': 'completed', 'pause_reason': null, 'finished_at': DateTime.now().toUtc().toIso8601String()})
      .eq('id', campaignId)
      .eq('state', 'running');

  /// Heartbeat from the gateway phone: liveness, device identity and
  /// the phone's real battery (read fresh by the phone on every beat).
  /// Pair code / signal / SIM number are deliberately not written —
  /// the phone does not genuinely report them, so no stale values.
  Future<void> gatewayHeartbeat({
    required bool connected,
    String? deviceName,
    String? model,
    String? operator,
    int? battery,
    bool? charging,
    DisconnectReason? disconnectReason,
    String? ownerId,
    bool clearOwner = false,
    String? deviceId,
    String? simNumber,
    bool releaseNumber = false,
  }) async {
    final values = <String, dynamic>{
      'connected': connected,
      'last_seen': DateTime.now().toUtc().toIso8601String(),
      if (deviceName != null) 'device_name': deviceName,
      if (model != null) 'model': model,
      if (operator != null && operator.isNotEmpty) 'operator': operator,
      if (battery != null) 'battery': battery,
      if (charging != null) 'charging': charging,
      'disconnect_reason': connected ? null : disconnectReason?.name,
      // Single-gateway ownership: the running gateway stamps its token
      // on the row; a disconnect by the owner clears it.
      if (ownerId != null) 'owner_id': ownerId,
      if (clearOwner) 'owner_id': null,
      // Which phone is the gateway, and the number it sends from. Kept
      // when the connection is merely lost, so another phone never takes
      // over by itself.
      if (deviceId != null) 'device_id': deviceId,
      if (simNumber != null) 'sim_number': simNumber,
      // Disconnected on purpose: no number stays behind.
      if (releaseNumber) ...releasedNumber,
    };
    try {
      await db.from('gateway').update(values).eq('id', 1);
    } catch (_) {
      // A database that hasn't run the owner migration yet would
      // reject the whole heartbeat — retry without the token so
      // liveness still lands exactly as before.
      values
        ..remove('owner_id')
        ..remove('device_id');
      await db.from('gateway').update(values).eq('id', 1);
    }
  }

  /// The gateway row without a sending number or phone.
  static const releasedNumber = <String, dynamic>{'sim_number': '', 'operator': '', 'device_id': null};

  /// False once [number] has been deleted from the account. True when that
  /// cannot be known (database without the sender table).
  Future<bool> senderExists(String number) async {
    try {
      final rows = await db.from('sender_numbers').select('id').eq('number', number).limit(1);
      return rows.isNotEmpty;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST205' || e.code == '42P01') return true;
      rethrow;
    }
  }

  // ───────────────────────── Row mapping ─────────────────────────

  static DateTime _t(Object? v) => DateTime.parse(v as String).toLocal();
  static DateTime? _tn(Object? v) => v == null ? null : _t(v);

  static T? _enum<T extends Enum>(List<T> values, Object? name) =>
      name == null ? null : values.where((e) => e.name == name).firstOrNull;

  static Group groupFromRow(Map<String, dynamic> r) => Group(
    id: r['id'] as String,
    name: r['name'] as String,
    colorIndex: (r['color_index'] as num?)?.toInt() ?? 0,
    createdAt: _t(r['created_at']),
  );

  static Map<String, dynamic> groupToRow(Group g) => {
    'id': g.id,
    'name': g.name,
    'color_index': g.colorIndex,
    'created_at': g.createdAt.toUtc().toIso8601String(),
  };

  static Contact contactFromRow(Map<String, dynamic> r) => Contact(
    id: r['id'] as String,
    name: r['name'] as String,
    phone: r['phone'] as String,
    groupId: r['group_id'] as String?,
    note: (r['note'] as String?) ?? '',
    createdAt: _t(r['created_at']),
  );

  static Map<String, dynamic> contactToRow(Contact c) => {
    'id': c.id,
    'name': c.name,
    'phone': c.phone,
    'group_id': c.groupId,
    'note': c.note,
    'created_at': c.createdAt.toUtc().toIso8601String(),
  };

  static DeliveryLog logFromRow(Map<String, dynamic> r) => DeliveryLog(
    id: r['id'] as String,
    campaignId: r['campaign_id'] as String,
    contactId: r['contact_id'] as String?,
    name: r['name'] as String,
    phone: r['phone'] as String,
    status: _enum(DeliveryStatus.values, r['status']) ?? DeliveryStatus.pending,
    reason: _enum(FailReason.values, r['reason']),
    time: _tn(r['sent_at']),
    gatewayDevice: r['gateway_device'] as String?,
    simSlot: (r['sim_slot'] as num?)?.toInt(),
    senderNumber: r['sender_number'] as String?,
    errorCode: r['error_code'] as String?,
  );

  static Map<String, dynamic> logToRow(DeliveryLog l, int position) => {
    'id': l.id,
    'campaign_id': l.campaignId,
    'contact_id': l.contactId,
    'name': l.name,
    'phone': l.phone,
    'status': l.status == DeliveryStatus.sending ? 'pending' : l.status.name,
    'reason': l.reason?.name,
    'sent_at': l.time?.toUtc().toIso8601String(),
    'position': position,
    'gateway_device': l.gatewayDevice,
    'sim_slot': l.simSlot,
    'sender_number': l.senderNumber,
    'error_code': l.errorCode,
  };

  static Campaign campaignFromRow(Map<String, dynamic> r, List<DeliveryLog> logs) {
    final c = Campaign(
      id: r['id'] as String,
      message: r['message'] as String,
      createdAt: _t(r['created_at']),
      audience: Audience(
        _enum(AudienceKind.values, r['audience_kind']) ?? AudienceKind.all,
        name: r['audience_name'] as String?,
        count: (r['audience_count'] as num?)?.toInt() ?? 0,
      ),
      segments: (r['segments'] as num?)?.toInt() ?? 1,
      logs: logs,
      state: _enum(CampaignState.values, r['state']) ?? CampaignState.completed,
      finishedAt: _tn(r['finished_at']),
    );
    c.pauseReason = _enum(PauseReason.values, r['pause_reason']);
    return c;
  }

  static Map<String, dynamic> campaignToRow(Campaign c) => {
    'id': c.id,
    'message': c.message,
    'audience_kind': c.audience.kind.name,
    'audience_name': c.audience.name,
    'audience_count': c.audience.count,
    'segments': c.segments,
    'state': c.state.name,
    'pause_reason': c.pauseReason?.name,
    'created_at': c.createdAt.toUtc().toIso8601String(),
    'finished_at': c.finishedAt?.toUtc().toIso8601String(),
  };

  static Map<String, dynamic> logResult(DeliveryLog l) => {
    'status': l.status.name,
    'reason': l.reason?.name,
    'sent_at': l.time?.toUtc().toIso8601String(),
    'gateway_device': l.gatewayDevice,
    'sim_slot': l.simSlot,
    'sender_number': l.senderNumber,
    'error_code': l.errorCode,
  };

  static Map<String, dynamic> campaignStateRow(Campaign c) => {
    'state': c.state.name,
    'pause_reason': c.pauseReason?.name,
    'finished_at': c.finishedAt?.toUtc().toIso8601String(),
  };

  static Map<String, dynamic> activityToRow(Activity a, String id) => {
    'id': id,
    'event': a.event.name,
    'args': a.args,
    'created_at': a.time.toUtc().toIso8601String(),
  };

  static Map<String, dynamic> settingsToRow(AppSettings s) => {
    'daily_limit': s.dailyLimit,
    'package_remaining': s.packageRemaining,
    'delay_seconds': s.delaySeconds,
    'test_mode': s.testMode,
    'sim_slot': s.simSlot,
    'updated_at': DateTime.now().toUtc().toIso8601String(),
  };

  static Map<String, dynamic> gatewayToRow(GatewayInfo g) => {
    'connected': g.connected,
    'device_name': g.deviceName,
    'model': g.model,
    'sim_number': g.simNumber,
    'operator': g.operator,
    'signal': g.signal,
    'battery': g.battery,
    'charging': g.charging,
    'last_seen': g.lastSeen.toUtc().toIso8601String(),
    'pair_code': g.pairCode,
    'disconnect_reason': g.disconnectReason?.name,
  };

  static Activity? activityFromRow(Map<String, dynamic> r) {
    final event = _enum(ActivityEvent.values, r['event']);
    if (event == null) return null;
    return Activity(event, _t(r['created_at']), List<String>.from((r['args'] as List?) ?? const []));
  }

  static void applySettings(AppSettings s, Map<String, dynamic> r) {
    s
      ..dailyLimit = (r['daily_limit'] as num).toInt()
      ..packageRemaining = (r['package_remaining'] as num).toInt()
      // Older saved rows can still hold the retired slow default (20s);
      // clamp into the fast range so sending stays quick.
      ..delaySeconds = (r['delay_seconds'] as num).toInt().clamp(0, 5)
      ..testMode = r['test_mode'] as bool
      // Tolerant: a row from an un-migrated database has no sim_slot
      // key at all — that means "phone default".
      ..simSlot = (r['sim_slot'] as num?)?.toInt() ?? -1;
  }

  /// Applies a campaigns-row update (realtime) to a loaded campaign —
  /// e.g. the gateway phone marking it completed.
  static void applyCampaignUpdate(Campaign c, Map<String, dynamic> r) {
    final state = _enum(CampaignState.values, r['state']);
    if (state != null) c.state = state;
    c
      ..pauseReason = _enum(PauseReason.values, r['pause_reason'])
      ..finishedAt = _tn(r['finished_at']);
  }

  static void applyGateway(GatewayInfo g, Map<String, dynamic> r) {
    g
      ..connected = r['connected'] as bool
      ..deviceName = r['device_name'] as String
      ..model = r['model'] as String
      ..simNumber = r['sim_number'] as String
      ..operator = r['operator'] as String
      ..signal = (r['signal'] as num).toInt()
      ..battery = (r['battery'] as num).toInt()
      ..charging = r['charging'] as bool
      ..lastSeen = _t(r['last_seen'])
      ..pairCode = r['pair_code'] as String
      ..disconnectReason = _enum(DisconnectReason.values, r['disconnect_reason']);
  }
}
