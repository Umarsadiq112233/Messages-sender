import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/config/supabase_config.dart';
import '../core/utils/formatters.dart';
import '../core/utils/phone.dart';
import 'local/device_store.dart';
import 'local/outbox.dart';
import 'models.dart';
import 'remote/gateway_intent.dart';
import 'remote/gateway_service.dart';
import 'remote/sms_channel.dart';
import 'remote/supabase_repo.dart';
import 'sample_data.dart';

enum LoginResult { ok, wrongCredentials, network }

/// App state. Every screen talks only to this class.
///
/// * **Live mode** (Supabase key configured): data is loaded from Supabase
///   after login and every change is written through to the database
///   (in order, see [Outbox]). Gateway / queue updates arrive via realtime.
/// * **Demo mode** (no key): in-memory sample data, admin / admin123.
///
/// Sending (live): a campaign is saved on the device, uploaded when there is
/// internet, and sent immediately by the gateway phone (this same app on
/// Android) from its chosen sender number. Demo mode simulates the queue.
class AppStore extends ChangeNotifier with WidgetsBindingObserver implements GatewayHost {
  AppStore._() {
    if (!isLive) loadSample(notify: false);
    try {
      // So the gateway can reconnect itself when the app comes back to
      // the foreground (see didChangeAppLifecycleState).
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {
      // No binding (e.g. unit tests) — resume auto-connect just won't fire.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The gateway service only sends while the app process is alive; if
    // Android killed it in the background, reconnect on return — under
    // exactly the same conditions as the launch auto-connect.
    if (state != AppLifecycleState.resumed) return;
    unawaited(upload());
    if (offline && auth.value) unawaited(_loadRemote());
    _gatewayService?.kick();
    unawaited(_maybeAutoConnectGateway());
  }

  /// True when a Supabase key is configured.
  bool get isLive => SupabaseConfig.isConfigured;

  /// True when the gateway is connected AND its heartbeat is fresh.
  /// The stored `connected` flag alone can be stale-true: if the
  /// gateway phone dies, is swiped away or loses network, its
  /// disconnect write never happens and the row keeps claiming
  /// "connected" while nothing would actually send — the panel then
  /// happily enqueues campaigns that sit pending forever. In live
  /// mode the heartbeat (every 2s while the gateway runs) is the
  /// truth: no beat for a minute means not online. Demo mode has no
  /// real heartbeat, so there the flag alone decides.
  bool get gatewayOnline {
    // This phone is the gateway: it can send even without internet.
    if (_gatewayService?.isRunning ?? false) return true;
    if (!gateway.connected) return false;
    if (!isLive) return true;
    return DateTime.now().difference(gateway.lastSeen) < const Duration(seconds: 60);
  }

  SupabaseRepo? _repo;
  GatewayService? _gatewayService;
  RealtimeChannel? _channel;

  /// The gateway service for this device, once the backend is loaded.
  GatewayService? get _gateway {
    final repo = _repo;
    if (repo == null) return null;
    return _gatewayService ??= GatewayService(repo, this)
      ..onTakenOver = (_) {
        // Another phone took over as the gateway: this phone is no
        // longer the sender, and the UI must say so — not keep showing
        // a green "connected" for a gateway that will never send again.
        gateway
          ..connected = false
          ..disconnectReason = DisconnectReason.lostConnection;
        notifyListeners();
      }
      ..onSenderRemoved = () {
        _forgetActiveSender();
        gateway
          ..connected = false
          ..disconnectReason = DisconnectReason.byUser;
        _clearGatewayNumber();
        notifyListeners();
      };
  }

  /// Called when a write to Supabase fails (shown as a toast).
  void Function(Object error)? onSyncError;

  /// Session restore started at app launch; the splash waits for it.
  Future<void> boot = Future<void>.value();

  static final AppStore instance = AppStore._();

  // ───────────────────────── Auth ─────────────────────────
  /// Demo login (until the backend exists): admin / admin123
  static const demoUsername = 'admin';
  static const demoPassword = 'admin123';

  final auth = ValueNotifier<bool>(false);
  String _password = demoPassword;
  String displayName = 'Shakir';

  Future<LoginResult> login(String username, String password) async {
    if (!isLive) {
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      final ok = username.trim().toLowerCase() == demoUsername && password == _password;
      if (ok) auth.value = true;
      return ok ? LoginResult.ok : LoginResult.wrongCredentials;
    }
    try {
      await Supabase.instance.client.auth.signInWithPassword(
        email: SupabaseConfig.emailFor(username),
        password: password,
      );
    } on AuthException catch (e) {
      final wrong = e.code == 'invalid_credentials' || (e.statusCode == '400' && e.code == null);
      return wrong ? LoginResult.wrongCredentials : LoginResult.network;
    } catch (_) {
      return LoginResult.network;
    }
    if (!await _loadRemote() && !await _loadSaved()) return LoginResult.network;
    auth.value = true;
    return LoginResult.ok;
  }

  /// Restores a saved Supabase session (app reopened / page refreshed).
  Future<void> restore() async {
    if (!isLive || Supabase.instance.client.auth.currentSession == null) return;
    if (await _loadRemote() || await _loadSaved()) auth.value = true;
  }

  void logout() {
    auth.value = false;
    clearSelection();
    if (!isLive) return;
    _gatewayService?.stop(); // cancels its timer synchronously
    _stopTimer();
    _gatewayService = null;
    _channel?.unsubscribe();
    _channel = null;
    _snapshotTimer?.cancel();
    _snapshotTimer = null;
    _reconnect?.cancel();
    _remoteReload?.cancel();
    // Changes not yet uploaded stay saved and go up at the next sign-in.
    _outbox?.dispose();
    _outbox = null;
    if (_userId != null) unawaited(DeviceStore.saveSnapshot(_userId!, null));
    _userId = null;
    activeSender = null;
    senders.clear();
    _localIds.clear();
    offline = false;
    Supabase.instance.client.auth.signOut().ignore();
    groups.clear();
    contacts.clear();
    campaigns.clear();
    activities.clear();
    focusCampaign = null;
  }

  static const maxNameLength = 30;

  /// Saves the name shown in the app. Live mode keeps it on the account, so
  /// it needs internet; false when it could not be saved.
  Future<bool> updateDisplayName(String name) async {
    final n = name.trim();
    if (n.isEmpty || n.length > maxNameLength) return false;
    if (isLive) {
      try {
        await Supabase.instance.client.auth
            .updateUser(UserAttributes(data: {'display_name': n}))
            .timeout(const Duration(seconds: 15));
      } catch (_) {
        return false;
      }
    }
    displayName = n;
    notifyListeners();
    return true;
  }

  Future<bool> changePassword(String oldPassword, String newPassword) async {
    if (isLive) {
      final auth = Supabase.instance.client.auth;
      final email = auth.currentUser?.email;
      if (email == null) return false;
      try {
        await auth.signInWithPassword(email: email, password: oldPassword);
        await auth.updateUser(UserAttributes(password: newPassword));
      } catch (_) {
        return false;
      }
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (oldPassword != _password) return false;
      _password = newPassword;
    }
    _log(ActivityEvent.passwordChanged);
    notifyListeners();
    return true;
  }

  // ───────────────────────── Supabase sync ─────────────────────────

  /// Changes waiting for the internet (live mode only).
  Outbox? _outbox;
  int get pendingUploads => _outbox?.pending ?? 0;

  /// True while the screen shows the copy saved on this phone because the
  /// database could not be reached.
  bool offline = false;

  /// False when supabase/gateway_senders.sql still has to be run.
  bool databaseReady = true;

  String? _userId;
  String _deviceId = '';
  Timer? _snapshotTimer;
  Timer? _reconnect;
  Timer? _remoteReload;

  /// Running campaigns created on this gateway phone (sent from the device).
  final Set<String> _localIds = {};

  /// Saves a change on the device and uploads it (at once when online).
  Future<void> _write(DbOp op) => _outbox?.add(op) ?? Future<void>.value();

  void _writeSettings() => _write(DbOp.update('app_settings', 1, SupabaseRepo.settingsToRow(settings)));
  void _writeCampaign(Campaign c) => _write(DbOp.update('campaigns', c.id, SupabaseRepo.campaignStateRow(c)));
  void _writeLog(DeliveryLog l) => _write(DbOp.update('delivery_logs', l.id, SupabaseRepo.logResult(l)));

  /// Prepares the per-account device storage after sign-in.
  Future<void> _openAccount() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    final repo = _repo ??= SupabaseRepo(Supabase.instance.client);
    _deviceId = await DeviceStore.deviceId();
    // The name saved on the account (also if changed on another device).
    final meta = user.userMetadata;
    displayName = (meta?['display_name'] ?? meta?['name'] ?? user.email?.split('@').first ?? '').toString();
    if (_userId == user.id && _outbox != null) return;
    _outbox?.dispose();
    _userId = user.id;
    _outbox = Outbox(
      send: repo.apply,
      storageKey: 'outbox_v1_${user.id}',
      onChanged: notifyListeners,
      onRejected: (e) => onSyncError?.call(e),
    );
    await _outbox!.load();
    activeSender = await DeviceStore.loadSender(user.id);
  }

  Future<bool> _loadRemote() async {
    await _openAccount();
    final repo = _repo!;
    try {
      // Changes made offline go up first. While any are still waiting, the
      // phone's own data is the newest — never replace it with older rows.
      if (!await _outbox!.flush().timeout(const Duration(seconds: 25))) return false;
      final results = await Future.wait<Object?>([
        repo.groups(),
        repo.contacts(),
        repo.campaigns(),
        repo.activities(),
        repo.settings(),
        repo.gateway(),
        repo.senders(),
      ]).timeout(const Duration(seconds: 30));
      _stopTimer();
      groups
        ..clear()
        ..addAll(results[0]! as List<Group>);
      contacts
        ..clear()
        ..addAll(results[1]! as List<Contact>);
      // Campaigns still being sent from this phone keep their live objects.
      final mine = {for (final c in campaigns.where((c) => _localIds.contains(c.id))) c.id: c};
      final loaded = results[2]! as List<Campaign>;
      campaigns
        ..clear()
        ..addAll([for (final c in loaded) mine.remove(c.id) ?? c])
        ..addAll(mine.values)
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      activities
        ..clear()
        ..addAll(results[3]! as List<Activity>);
      if (results[4] case final Map<String, dynamic> row) SupabaseRepo.applySettings(settings, row);
      if (results[5] case final Map<String, dynamic> row) SupabaseRepo.applyGateway(gateway, row);
      final numbers = results[6] as List<SenderNumber>?;
      databaseReady = numbers != null;
      if (numbers != null) {
        senders
          ..clear()
          ..addAll(numbers);
        // Deleted on another device: this phone stops sending from it.
        final own = activeSender;
        if (own != null && !numbers.any((s) => s.number == own.number)) {
          unawaited(_gatewayService?.stop() ?? Future<void>.value());
          _forgetActiveSender();
        }
      }
      _afterLoad();
      offline = false;
      _reconnect?.cancel();
      _subscribeRealtime();
      notifyListeners();
      // The gateway phone should not need a manual Connect after every
      // app start / APK update.
      unawaited(_maybeAutoConnectGateway());
      return true;
    } catch (e) {
      if (e is PostgrestException && Outbox.isRefusal(e)) onSyncError?.call(e);
      return false;
    }
  }

  /// Rules that apply to freshly loaded data, online or saved.
  void _afterLoad() {
    // Live mode always sends real SMS, without any delay.
    settings
      ..testMode = false
      ..delaySeconds = 0;
    // A gateway row can be stale on the gateway phone itself (app killed):
    // trust the service running in this app instead.
    if (SmsChannel.isSupported && _gatewayService?.isRunning != true) gateway.connected = false;
    selectedIds.removeWhere((id) => contactById(id) == null);
    // A campaign whose messages are all final but still "running" would
    // block Compose for ever.
    for (final c in campaigns.where((c) => c.state == CampaignState.running)) {
      if (c.logs.isNotEmpty && c.pending == 0) _complete(c);
    }
    focusCampaign = activeCampaign ?? focusCampaign;
  }

  /// No internet at start: show the copy saved on this phone and keep trying.
  Future<bool> _loadSaved() async {
    await _openAccount();
    final id = _userId;
    final data = id == null ? null : await DeviceStore.loadSnapshot(id);
    if (data == null) return false;
    try {
      List<Map<String, dynamic>> rows(String key) => [
        for (final r in data[key] as List) Map<String, dynamic>.from(r as Map),
      ];
      groups
        ..clear()
        ..addAll(rows('groups').map(SupabaseRepo.groupFromRow));
      contacts
        ..clear()
        ..addAll(rows('contacts').map(SupabaseRepo.contactFromRow));
      campaigns
        ..clear()
        ..addAll([
          for (final c in rows('campaigns'))
            SupabaseRepo.campaignFromRow(c, [
              for (final l in c['logs'] as List) SupabaseRepo.logFromRow(Map<String, dynamic>.from(l as Map)),
            ]),
        ]);
      activities
        ..clear()
        ..addAll(rows('activities').map(SupabaseRepo.activityFromRow).whereType<Activity>());
      senders
        ..clear()
        ..addAll(rows('senders').map(SenderNumber.fromRow));
      SupabaseRepo.applySettings(settings, Map<String, dynamic>.from(data['settings'] as Map));
      SupabaseRepo.applyGateway(gateway, Map<String, dynamic>.from(data['gateway'] as Map));
      _localIds
        ..clear()
        ..addAll(List<String>.from(data['local'] as List));
    } catch (_) {
      return false;
    }
    offline = true;
    _afterLoad();
    _reconnect?.cancel();
    _reconnect = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (offline && auth.value) await _loadRemote();
    });
    notifyListeners();
    unawaited(_maybeAutoConnectGateway());
    return true;
  }

  /// The newest campaigns (and everything still unsent) kept for offline use.
  static const _savedCampaigns = 50;

  Future<void> _saveSnapshot() async {
    final id = _userId;
    if (id == null || !auth.value) return;
    final kept = [
      for (final (i, c) in campaigns.indexed)
        if (i < _savedCampaigns || _localIds.contains(c.id)) c,
    ];
    await DeviceStore.saveSnapshot(id, {
      'groups': groups.map(SupabaseRepo.groupToRow).toList(),
      'contacts': contacts.map(SupabaseRepo.contactToRow).toList(),
      'campaigns': [
        for (final c in kept)
          {
            ...SupabaseRepo.campaignToRow(c),
            'logs': [
              for (final (i, l) in c.logs.indexed) {...SupabaseRepo.logToRow(l, i), 'status': l.status.name},
            ],
          },
      ],
      'activities': [for (final a in activities) SupabaseRepo.activityToRow(a, _uuid.v4())],
      'senders': senders.map((s) => s.toRow()).toList(),
      'settings': SupabaseRepo.settingsToRow(settings),
      'gateway': SupabaseRepo.gatewayToRow(gateway),
      'local': _localIds.toList(),
    });
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    // Keep the offline copy close behind what the screen shows.
    if (isLive && auth.value && _snapshotTimer == null) {
      _snapshotTimer = Timer(const Duration(seconds: 2), () {
        _snapshotTimer = null;
        unawaited(_saveSnapshot());
      });
    }
  }

  /// Manual reload behind pull-to-refresh: re-runs the exact same
  /// full load used at login ([_loadRemote]) so every screen shows
  /// fresh database state. The returned future completes only when
  /// the load has finished (or failed — failures already surface via
  /// [onSyncError]'s toast inside [_loadRemote]). Demo mode has
  /// nothing remote to fetch, so it just settles briefly and
  /// re-notifies, which still gives the indicator honest work.
  Future<void> refresh() async {
    if (!isLive) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      notifyListeners();
      return;
    }
    await _loadRemote();
  }

  void _subscribeRealtime() {
    _channel?.unsubscribe();
    final client = Supabase.instance.client;
    _channel = client.channel('paigham-panel')
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'gateway',
        callback: (p) {
          SupabaseRepo.applyGateway(gateway, p.newRecord);
          notifyListeners();
        },
      )
      // New messages from any device: the gateway sends them at once.
      ..onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'delivery_logs',
        callback: (p) {
          _gatewayService?.kick();
          if (campaignById('${p.newRecord['campaign_id']}') != null) return;
          _remoteReload?.cancel();
          _remoteReload = Timer(const Duration(seconds: 2), () => unawaited(_loadRemote()));
        },
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'campaigns',
        callback: (p) {
          // State changes written by the gateway phone (e.g. completed
          // once every message has been sent).
          final c = campaigns.where((c) => c.id == p.newRecord['id']).firstOrNull;
          if (c == null || _localIds.contains(c.id)) return;
          SupabaseRepo.applyCampaignUpdate(c, p.newRecord);
          _gatewayService?.kick(); // e.g. resumed on another device
          notifyListeners();
        },
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.update,
        schema: 'public',
        table: 'delivery_logs',
        callback: (p) {
          // Updates from another device / the gateway app. Our own running
          // campaign is driven locally, so only final results are applied.
          final r = p.newRecord;
          final status = r['status'];
          if (status != 'sent' && status != 'failed' && status != 'unconfirmed') return;
          for (final c in campaigns) {
            if (c.id != r['campaign_id']) continue;
            final log = c.logs.where((l) => l.id == r['id']).firstOrNull;
            if (log == null ||
                log.status == DeliveryStatus.sent ||
                log.status == DeliveryStatus.failed ||
                log.status == DeliveryStatus.unconfirmed) {
              return;
            }
            final fresh = SupabaseRepo.logFromRow(r);
            log
              ..status = fresh.status
              ..reason = fresh.reason
              ..time = fresh.time
              ..gatewayDevice = fresh.gatewayDevice
              ..simSlot = fresh.simSlot
              ..senderNumber = fresh.senderNumber
              ..errorCode = fresh.errorCode;
            notifyListeners();
            return;
          }
        },
      )
      ..subscribe();
  }

  // ───────────────────────── Data ─────────────────────────
  final List<Group> groups = [];
  final List<Contact> contacts = [];
  final List<Campaign> campaigns = []; // newest first
  final List<Activity> activities = []; // newest first
  final Set<String> selectedIds = {};
  @override
  final AppSettings settings = AppSettings();
  late final GatewayInfo gateway = isLive
      // Real data only: filled in by the gateway phone.
      ? GatewayInfo(
          connected: false,
          deviceName: '',
          model: '',
          simNumber: '',
          operator: '',
          signal: 0,
          battery: 0,
          charging: false,
          lastSeen: DateTime.fromMillisecondsSinceEpoch(0),
          pairCode: '',
        )
      : GatewayInfo(
          connected: true,
          deviceName: 'Samsung Galaxy A14',
          model: 'SM-A145F · Android 14',
          simNumber: '03015550123',
          operator: 'Jazz',
          signal: 3,
          battery: 78,
          charging: true,
          lastSeen: DateTime.now(),
          pairCode: '482-913',
        );

  /// This account's sender numbers (at most [SenderNumber.maxPerAccount]).
  final List<SenderNumber> senders = [];

  /// The number and SIM this phone sends from.
  @override
  SenderNumber? activeSender;

  final _rng = Random();
  static const _uuid = Uuid();
  String _id(String prefix) => _uuid.v4();

  void loadSample({bool notify = true}) {
    if (isLive) return; // never overwrite the real database with samples
    _stopTimer();
    final s = SampleData.generate();
    groups
      ..clear()
      ..addAll(s.groups);
    contacts
      ..clear()
      ..addAll(s.contacts);
    campaigns
      ..clear()
      ..addAll(s.campaigns);
    activities
      ..clear()
      ..addAll(s.activities);
    selectedIds.clear();
    if (notify) notifyListeners();
  }

  void clearAll() {
    if (isLive) return;
    _stopTimer();
    groups.clear();
    contacts.clear();
    campaigns.clear();
    activities.clear();
    selectedIds.clear();
    notifyListeners();
  }

  void _log(ActivityEvent event, [List<String> args = const []]) {
    final a = Activity(event, DateTime.now(), args);
    activities.insert(0, a);
    _write(DbOp.insert('activities', [SupabaseRepo.activityToRow(a, _uuid.v4())]));
    if (activities.length > 60) activities.removeLast();
  }

  // ───────────────────────── Lookups ─────────────────────────
  Group? groupById(String? id) => id == null ? null : groups.where((g) => g.id == id).firstOrNull;
  Contact? contactById(String id) => contacts.where((c) => c.id == id).firstOrNull;
  int groupCount(String groupId) => contacts.where((c) => c.groupId == groupId).length;
  int get ungroupedCount => contacts.where((c) => c.groupId == null).length;

  Contact? findByPhone(String phone, {String? excludeId}) {
    final n = Phone.normalize(phone);
    return contacts.where((c) => c.phone == n && c.id != excludeId).firstOrNull;
  }

  List<DeliveryLog> logsForContact(String contactId) {
    final list = campaigns.expand((c) => c.logs).where((l) => l.contactId == contactId && l.time != null).toList()
      ..sort((a, b) => b.time!.compareTo(a.time!));
    return list;
  }

  Campaign? campaignById(String id) => campaigns.where((c) => c.id == id).firstOrNull;

  // ───────────────────────── Contacts ─────────────────────────
  Contact addContact({required String name, required String phone, String? groupId, String note = ''}) {
    final c = Contact(
      id: _id('c'),
      name: name.trim().isEmpty ? Phone.format(phone) : name.trim(),
      phone: Phone.normalize(phone),
      groupId: groupId,
      note: note.trim(),
      createdAt: DateTime.now(),
    );
    contacts.insert(0, c);
    _write(DbOp.insert('contacts', [SupabaseRepo.contactToRow(c)]));
    _log(ActivityEvent.contactAdded, [c.name, Phone.format(c.phone)]);
    notifyListeners();
    return c;
  }

  void updateContact(Contact c, {required String name, required String phone, String? groupId, String note = ''}) {
    c
      ..name = name.trim().isEmpty ? Phone.format(phone) : name.trim()
      ..phone = Phone.normalize(phone)
      ..groupId = groupId
      ..note = note.trim();
    _write(DbOp.update('contacts', c.id, SupabaseRepo.contactToRow(c)));
    _log(ActivityEvent.contactEdited, [c.name, Phone.format(c.phone)]);
    notifyListeners();
  }

  void deleteContacts(Iterable<String> ids) {
    final set = ids.toSet();
    final removed = contacts.where((c) => set.contains(c.id)).toList();
    if (removed.isEmpty) return;
    contacts.removeWhere((c) => set.contains(c.id));
    selectedIds.removeAll(set);
    _write(DbOp.delete('contacts', set.toList()));
    if (removed.length == 1) {
      _log(ActivityEvent.contactDeleted, [removed.first.name]);
    } else {
      _log(ActivityEvent.contactsDeleted, ['${removed.length}']);
    }
    notifyListeners();
  }

  ImportResult importRows(List<ImportRow> rows, String? groupId) {
    var added = 0;
    var dup = 0;
    var bad = 0;
    final now = DateTime.now();
    final fresh = <Contact>[];
    for (final r in rows) {
      switch (r.status) {
        case ImportRowStatus.invalid:
          bad++;
        case ImportRowStatus.duplicate:
          dup++;
        case ImportRowStatus.valid:
          if (findByPhone(r.phone) != null) {
            dup++;
            continue;
          }
          final c = Contact(
            id: _id('c'),
            name: r.name.isEmpty ? Phone.format(r.phone) : r.name,
            phone: r.phone,
            groupId: groupId,
            createdAt: now,
          );
          contacts.insert(0, c);
          fresh.add(c);
          added++;
      }
    }
    if (fresh.isNotEmpty) _write(DbOp.insert('contacts', fresh.map(SupabaseRepo.contactToRow).toList()));
    final g = groupById(groupId);
    _log(ActivityEvent.imported, ['$added', g?.name ?? '']);
    notifyListeners();
    return ImportResult(total: rows.length, added: added, duplicates: dup, invalid: bad);
  }

  // ───────────────────────── Groups ─────────────────────────
  Group createGroup(String name) {
    final g = Group(
      id: _id('g'),
      name: name.trim(),
      colorIndex: groups.isEmpty ? 0 : (groups.map((g) => g.colorIndex).reduce(max) + 1),
      createdAt: DateTime.now(),
    );
    groups.add(g);
    _write(DbOp.insert('groups', [SupabaseRepo.groupToRow(g)]));
    _log(ActivityEvent.groupCreated, [g.name]);
    notifyListeners();
    return g;
  }

  void renameGroup(Group g, String name) {
    final old = g.name;
    g.name = name.trim();
    _write(DbOp.update('groups', g.id, {'name': g.name}));
    _log(ActivityEvent.groupRenamed, [old, g.name]);
    notifyListeners();
  }

  void deleteGroup(Group g) {
    for (final c in contacts) {
      if (c.groupId == g.id) c.groupId = null;
    }
    groups.remove(g);
    _write(DbOp.delete('groups', [g.id]));
    _log(ActivityEvent.groupDeleted, [g.name]);
    notifyListeners();
  }

  bool groupNameExists(String name, {String? exceptId}) =>
      groups.any((g) => g.id != exceptId && g.name.toLowerCase() == name.trim().toLowerCase());

  // ───────────────────────── Selection ─────────────────────────
  void toggleSelect(String id) {
    if (!selectedIds.remove(id)) selectedIds.add(id);
    notifyListeners();
  }

  void setSelection(Iterable<String> ids, bool selected) {
    if (selected) {
      selectedIds.addAll(ids);
    } else {
      selectedIds.removeAll(ids);
    }
    notifyListeners();
  }

  void clearSelection() {
    if (selectedIds.isEmpty) return;
    selectedIds.clear();
    notifyListeners();
  }

  List<Contact> get selectedContacts => contacts.where((c) => selectedIds.contains(c.id)).toList();

  // ───────────────────────── Stats ─────────────────────────
  int get totalNumbers => contacts.length;

  Iterable<DeliveryLog> get allLogs => campaigns.expand((c) => c.logs);

  int get todaySent {
    final now = DateTime.now();
    return allLogs.where((l) => l.status == DeliveryStatus.sent && l.time != null && l.time!.isSameDay(now)).length;
  }

  /// SMS units actually sent today. Each delivered message counts by
  /// its campaign's segment count — the same unit the daily limit and
  /// the Compose total are measured in (a 2-segment message is 2 SMS).
  @override
  int get todaySentSms {
    final now = DateTime.now();
    var total = 0;
    for (final c in campaigns) {
      final segs = c.segments < 1 ? 1 : c.segments;
      for (final l in c.logs) {
        if (l.status == DeliveryStatus.sent && l.time != null && l.time!.isSameDay(now)) {
          total += segs;
        }
      }
    }
    return total;
  }

  /// SMS still available today under the daily limit:
  /// daily limit − SMS sent today, never below zero. A limit of 0 or
  /// less means no limit has been set and returns null (unlimited).
  int? get todayRemaining {
    final limit = settings.dailyLimit;
    if (limit <= 0) return null;
    return max(0, limit - todaySentSms);
  }

  int get totalSent => allLogs.where((l) => l.status == DeliveryStatus.sent).length;
  int get totalFailed => allLogs.where((l) => l.status == DeliveryStatus.failed).length;

  List<DayStat> last7Days() {
    final today = DateTime.now().dateOnly;
    return List.generate(7, (i) {
      final day = today.subtract(Duration(days: 6 - i));
      var sent = 0;
      var failed = 0;
      for (final l in allLogs) {
        if (l.time == null || !l.time!.isSameDay(day)) continue;
        if (l.status == DeliveryStatus.sent) sent++;
        if (l.status == DeliveryStatus.failed) failed++;
      }
      return DayStat(day, sent, failed);
    });
  }

  // ───────────────────────── Queue ─────────────────────────
  Timer? _timer;
  DateTime? nextSendAt;

  Campaign? get activeCampaign => campaigns.where((c) => c.isActive).firstOrNull;

  /// The campaign the Queue screen should show: the active one, else the
  /// most recent one finished in this session.
  Campaign? focusCampaign;
  Campaign? get queueCampaign => activeCampaign ?? focusCampaign;

  Campaign startCampaign({
    required List<Contact> recipients,
    required String message,
    required int segments,
    required Audience audience,
  }) {
    final cid = _id('cmp');
    final c = Campaign(
      id: cid,
      message: message,
      createdAt: DateTime.now(),
      audience: audience,
      segments: segments,
      logs: [
        for (final r in recipients)
          DeliveryLog(id: _id('l'), campaignId: cid, contactId: r.id, name: r.name, phone: r.phone),
      ],
    );
    campaigns.insert(0, c);
    focusCampaign = c;
    // Composed on the gateway phone: sent from here, internet or not.
    if (_gatewayService?.isRunning ?? false) _localIds.add(c.id);
    _write(DbOp.insert('campaigns', [SupabaseRepo.campaignToRow(c)]));
    _write(DbOp.insert('delivery_logs', [for (final (i, l) in c.logs.indexed) SupabaseRepo.logToRow(l, i)]));
    _log(ActivityEvent.campaignStarted, ['${c.total}']);
    notifyListeners();
    _scheduleNext(first: true);
    return c;
  }

  void pauseQueue({PauseReason? reason}) {
    final c = activeCampaign;
    if (c == null || c.state != CampaignState.running) return;
    _stopTimer();
    // A real send already with the radio finishes and records its result.
    if (!isLive) {
      for (final l in c.logs) {
        if (l.status == DeliveryStatus.sending) l.status = DeliveryStatus.pending;
      }
    }
    c
      ..state = CampaignState.paused
      ..pauseReason = reason;
    _writeCampaign(c);
    notifyListeners();
  }

  void resumeQueue() {
    final c = activeCampaign;
    if (c == null || c.state != CampaignState.paused) return;
    c
      ..state = CampaignState.running
      ..pauseReason = null;
    _writeCampaign(c);
    notifyListeners();
    _scheduleNext(first: true);
  }

  void stopQueue() {
    final c = activeCampaign;
    if (c == null) return;
    _stopTimer();
    for (final l in c.logs) {
      if (l.status == DeliveryStatus.pending || (!isLive && l.status == DeliveryStatus.sending)) {
        l
          ..status = DeliveryStatus.failed
          ..reason = FailReason.stopped
          ..time = DateTime.now();
        _writeLog(l);
      }
    }
    c
      ..state = CampaignState.stopped
      ..finishedAt = DateTime.now();
    _localIds.remove(c.id);
    _writeCampaign(c);
    _log(ActivityEvent.campaignStopped, ['${c.sent}', '${c.total - c.sent}']);
    notifyListeners();
  }

  /// Re-queues the failed numbers of [c] as a new campaign.
  Campaign? retryFailed(Campaign c) {
    final failed = c.logs.where((l) => l.status == DeliveryStatus.failed).toList();
    if (failed.isEmpty || activeCampaign != null) return null;
    final recipients = [
      for (final l in failed)
        contactById(l.contactId ?? '') ??
            Contact(id: l.contactId ?? _id('c'), name: l.name, phone: l.phone, createdAt: DateTime.now()),
    ];
    return startCampaign(
      recipients: recipients,
      message: c.message,
      segments: c.segments,
      audience: Audience(AudienceKind.retry, count: failed.length),
    );
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
    nextSendAt = null;
  }

  void _complete(Campaign c) {
    c
      ..state = CampaignState.completed
      ..finishedAt = c.finishedAt ?? DateTime.now();
    _localIds.remove(c.id);
    _writeCampaign(c);
  }

  void _scheduleNext({bool first = false}) {
    _timer?.cancel();
    final c = activeCampaign;
    if (c == null || c.state != CampaignState.running) {
      nextSendAt = null;
      return;
    }
    if (isLive) {
      // The gateway phone sends at once; results arrive through record()
      // (this phone) or realtime (another phone).
      _gatewayService?.kick();
      return;
    }
    // Demo mode: a simulated queue.
    final next = c.logs.where((l) => l.status == DeliveryStatus.pending).firstOrNull;
    if (next == null) {
      nextSendAt = null;
      _complete(c);
      _log(ActivityEvent.campaignCompleted, ['${c.sent}', '${c.failed}']);
      notifyListeners();
      return;
    }
    if (!gateway.connected) {
      pauseQueue(reason: PauseReason.gateway);
      return;
    }
    final wait = Duration(milliseconds: first ? 700 : 420);
    nextSendAt = DateTime.now().add(wait);
    notifyListeners();
    _timer = Timer(wait, () {
      next.status = DeliveryStatus.sending;
      notifyListeners();
      _timer = Timer(const Duration(milliseconds: 320), () {
        final fail = _rng.nextDouble() < .04;
        next
          ..status = fail ? DeliveryStatus.failed : DeliveryStatus.sent
          ..reason = fail ? SampleData.randomFailure(_rng) : null
          ..senderNumber = gateway.simNumber
          ..gatewayDevice = gateway.deviceName
          ..time = DateTime.now();
        _scheduleNext();
      });
    });
  }

  // ───────────────────────── Gateway host ─────────────────────────
  @override
  String get deviceId => _deviceId;

  @override
  List<Campaign> get localCampaigns => [
    // Oldest first.
    for (final c in campaigns.reversed)
      if (_localIds.contains(c.id) && c.state == CampaignState.running) c,
  ];

  @override
  bool mayContinue(String campaignId) =>
      campaignById(campaignId)?.state != CampaignState.paused &&
      campaignById(campaignId)?.state != CampaignState.stopped;

  @override
  bool senderNotUploaded(String senderId) => _outbox?.isUnsent('sender_numbers', senderId) ?? false;

  @override
  bool neverUploaded(String logId) => _outbox?.isUnsent('delivery_logs', logId) ?? false;

  @override
  Future<void> record(Campaign campaign, DeliveryLog log) async {
    // The screen's copy may be a newer object than the gateway's (reload).
    final shown = campaignById(campaign.id)?.logs.where((l) => l.id == log.id).firstOrNull;
    if (shown != null && !identical(shown, log)) {
      shown
        ..status = log.status
        ..reason = log.reason
        ..time = log.time
        ..gatewayDevice = log.gatewayDevice
        ..simSlot = log.simSlot
        ..senderNumber = log.senderNumber
        ..errorCode = log.errorCode;
    }
    // Saved on the device before anything else (also "sending", so a message
    // cut off by an app kill is never sent a second time).
    await _write(DbOp.update('delivery_logs', log.id, SupabaseRepo.logResult(log)));
    if (log.status == DeliveryStatus.sending) await _saveSnapshot();
    if (log.status == DeliveryStatus.sent) {
      final segments = campaign.segments < 1 ? 1 : campaign.segments;
      if (settings.packageRemaining > 0) {
        settings.packageRemaining = max(0, settings.packageRemaining - segments);
        _writeSettings();
      }
    }
    notifyListeners();
  }

  @override
  void finishLocal(String campaignId) {
    final c = campaignById(campaignId);
    if (c == null || c.state != CampaignState.running || c.pending > 0) return;
    _complete(c);
    _log(ActivityEvent.campaignCompleted, ['${c.sent}', '${c.failed}']);
    notifyListeners();
  }

  @override
  Future<bool> upload() => _outbox?.flush() ?? Future.value(true);

  // ───────────────────────── Settings ─────────────────────────
  void saveLimits({required int dailyLimit, required int packageRemaining}) {
    settings
      ..dailyLimit = dailyLimit
      ..packageRemaining = packageRemaining;
    _writeSettings();
    _log(ActivityEvent.limitsSaved, ['$dailyLimit', '$packageRemaining']);
    notifyListeners();
  }

  /// Demo mode's simulated queue on / off.
  void saveTestMode(bool testMode) {
    if (isLive) return;
    settings.testMode = testMode;
    _log(ActivityEvent.sendingSaved, ['0', testMode ? 'ON' : 'OFF']);
    notifyListeners();
  }

  // ───────────────────────── Sender numbers ─────────────────────────
  bool get canAddSender => senders.length < SenderNumber.maxPerAccount;

  /// Saves a confirmed sender number to the account. Null when the account
  /// already has three other numbers.
  SenderNumber? addSender(String number, {required int simSlot, required String carrier}) {
    final n = Phone.normalize(number);
    final existing = senders.where((s) => s.number == n).firstOrNull;
    if (existing != null) return existing;
    if (!canAddSender) return null;
    final s = SenderNumber(
      id: _uuid.v4(),
      number: n,
      simSlot: simSlot,
      carrier: carrier,
      deviceId: _deviceId,
      deviceName: gateway.deviceName,
      createdAt: DateTime.now(),
    );
    senders.add(s);
    _write(DbOp.insert('sender_numbers', [s.toRow()]));
    notifyListeners();
    return s;
  }

  void removeSender(SenderNumber s) {
    senders.removeWhere((x) => x.id == s.id);
    _write(DbOp.delete('sender_numbers', [s.id]));
    final own = activeSender?.number == s.number;
    // The gateway row must not keep a deleted number.
    if (gateway.simNumber == s.number) {
      _write(
        DbOp.update('gateway', 1, {
          'connected': false,
          'owner_id': null,
          'disconnect_reason': DisconnectReason.byUser.name,
          // A database without the latest migration has no device_id.
          ...{...SupabaseRepo.releasedNumber}..removeWhere((k, _) => k == 'device_id' && !databaseReady),
        }),
      );
      _clearGatewayNumber();
      gateway
        ..connected = false
        ..disconnectReason = DisconnectReason.byUser;
    }
    if (own) {
      unawaited(disconnectGateway(reason: DisconnectReason.byUser));
      _forgetActiveSender();
    }
    notifyListeners();
  }

  void _forgetActiveSender() {
    activeSender = null;
    if (_userId != null) unawaited(DeviceStore.saveSender(_userId!, null));
  }

  void _clearGatewayNumber() => gateway
    ..simNumber = ''
    ..operator = '';

  /// Chooses the number (and its SIM) this phone sends from.
  Future<void> useSender(SenderNumber s) async {
    activeSender = s;
    if (_userId != null) await DeviceStore.saveSender(_userId!, s);
    if (!isLive) gateway.simNumber = s.number;
    notifyListeners();
  }

  // ───────────────────────── Gateway ─────────────────────────
  bool _autoConnectBusy = false;

  /// Starts the real gateway with no user action when ALL of these hold:
  /// live mode on the Android gateway phone, signed in, Test Mode OFF,
  /// the gateway not already running, the user has not manually
  /// disconnected on this device ([GatewayIntent]), and the SEND_SMS
  /// permission is already granted. It never prompts and never toasts —
  /// without the permission, the Gateway screen's manual Connect runs
  /// the permission flow instead. Best-effort: any failure leaves the
  /// manual Connect path untouched.
  Future<void> _maybeAutoConnectGateway() async {
    if (_autoConnectBusy) return;
    _autoConnectBusy = true;
    try {
      if (!isLive || !SmsChannel.isSupported) return;
      if (Supabase.instance.client.auth.currentSession == null) return;
      if (activeSender == null) return;
      if (_gatewayService?.isRunning ?? false) return;
      if (!await GatewayIntent.load()) return;
      if (!await const SmsChannel().hasPermission()) return;
      await connectGateway(auto: true);
    } catch (_) {
      // Auto-connect must never break startup or resume.
    } finally {
      _autoConnectBusy = false;
    }
  }

  /// Connects the gateway. On the Android phone itself (live mode) this
  /// really starts the [GatewayService] — it asks for the SMS permission
  /// and begins sending queued messages from this phone's SIM; false is
  /// returned when the permission is denied.
  ///
  /// SECURITY: a gateway connection can only ever be claimed by the
  /// mobile app running on the physical phone itself. On web — and in
  /// live mode on any platform that cannot send SMS — there is NO
  /// connect at all: the old simulated fallback wrote connected=true
  /// (with invented signal/battery) straight into the shared gateway
  /// row, so anyone with the browser panel open could make every panel
  /// show a gateway as connected. The web panel is view-only for the
  /// gateway and never writes its row. The simulated connect below is
  /// reachable in demo mode only, where no database exists.
  ///
  /// [auto] is true for the silent auto-connect at launch/resume: it
  /// must not take the gateway over from another phone that is live
  /// right now (same account on several phones). A manual Connect
  /// always claims — that tap is the user choosing this phone.
  Future<bool> connectGateway({bool auto = false}) async {
    if (kIsWeb) return false;
    if (isLive && !SmsChannel.isSupported) return false;
    if (isLive && SmsChannel.isSupported) {
      final service = _gateway;
      if (service == null || !await service.start(claimOwnership: !auto)) return false;
      // Remember the intent on this device: connect by default at launch.
      unawaited(GatewayIntent.save(true));
      final sender = activeSender!;
      gateway
        ..connected = true
        ..disconnectReason = null
        ..simNumber = sender.number
        ..operator = sender.carrier
        ..lastSeen = DateTime.now();
      if (service.deviceName != null) gateway.deviceName = service.deviceName!;
      if (service.deviceModel != null) gateway.model = service.deviceModel!;
      // The service's first heartbeat already read the real battery.
      final level = service.batteryLevel;
      if (level != null) {
        gateway
          ..battery = level
          ..charging = service.batteryCharging;
      }
      _log(ActivityEvent.gatewayConnected, [gateway.deviceName]);
      notifyListeners();
      return true;
    }
    // Demo mode only (no Supabase configured): the simulated connect
    // is purely local — _push is a no-op without a database, so no
    // gateway row is ever written from here. Live mode can no longer
    // reach this point off the Android phone itself (guards above).
    await Future<void>.delayed(const Duration(milliseconds: 2200));
    gateway
      ..connected = true
      ..disconnectReason = null
      ..lastSeen = DateTime.now()
      ..signal = 3 + _rng.nextInt(2)
      ..battery = 60 + _rng.nextInt(38);
    _write(DbOp.update('gateway', 1, SupabaseRepo.gatewayToRow(gateway)));
    _log(ActivityEvent.gatewayConnected, [gateway.deviceName]);
    notifyListeners();
    return true;
  }

  Future<void> disconnectGateway({DisconnectReason reason = DisconnectReason.lostConnection}) async {
    // SECURITY: the web panel is view-only for the gateway — a browser
    // must never disconnect the real phone's gateway or write its row
    // (the old path pushed connected=false from the browser, knocking
    // the phone's gateway offline in the database). Same in live mode
    // on any platform that cannot itself be the gateway.
    if (kIsWeb) return;
    if (isLive && !SmsChannel.isSupported) return;
    // A manual disconnect is remembered on this device: the gateway
    // stays off across app restarts until the user connects again.
    if (reason == DisconnectReason.byUser) unawaited(GatewayIntent.save(false));
    if (isLive && SmsChannel.isSupported) {
      // Stops the polling loop and writes the disconnected heartbeat.
      await _gateway?.stop(reason: reason);
    }
    gateway
      ..connected = false
      ..disconnectReason = reason;
    if (isLive && reason == DisconnectReason.byUser) _clearGatewayNumber();
    _log(ActivityEvent.gatewayDisconnected);
    pauseQueue(reason: PauseReason.gateway);
    notifyListeners();
  }

  void regeneratePairCode() {
    // saveGateway writes the whole gateway row (connected included) —
    // never from the web panel, which is view-only for the gateway.
    if (kIsWeb) return;
    if (isLive && !SmsChannel.isSupported) return;
    final a = 100 + _rng.nextInt(900);
    final b = 100 + _rng.nextInt(900);
    gateway.pairCode = '$a-$b';
    _write(DbOp.update('gateway', 1, SupabaseRepo.gatewayToRow(gateway)));
    notifyListeners();
  }

  /// Sends the Gateway screen's test SMS. The result carries the real
  /// outcome: in real mode the radio's verdict (and its failure reason,
  /// e.g. low balance) from this phone's own SIM; in test mode the old
  /// simulated outcome (`code: 'sendFailed'` when not connected).
  Future<SmsSendResult> sendTestSms(String phone) async {
    if (isLive) {
      // Real mode: an actual SMS from this phone's own SIM (Android
      // only) — no provider and no separate gateway device involved.
      if (!SmsChannel.isSupported) return const SmsSendResult(ok: false, code: 'sendFailed');
      const channel = SmsChannel();
      if (!await channel.requestPermission()) {
        return const SmsSendResult(ok: false, code: 'noPermission');
      }
      final res = await channel.sendResult(
        phone,
        'Paigham test SMS — your SMS panel is working.',
        simSlot: activeSender?.simSlot ?? -1,
      );
      if (!res.ok) return res;
      _log(ActivityEvent.testSms, [Phone.format(phone)]);
      notifyListeners();
      return res;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (!gateway.connected) return const SmsSendResult(ok: false, code: 'sendFailed');
    _log(ActivityEvent.testSms, [Phone.format(phone)]);
    notifyListeners();
    return const SmsSendResult(ok: true, code: 'ok');
  }
}

/// Makes the store available to the widget tree; dependents rebuild on change.
class AppScope extends InheritedNotifier<AppStore> {
  const AppScope({super.key, required AppStore store, required super.child}) : super(notifier: store);

  static AppStore watch(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  static AppStore read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension StoreContext on BuildContext {
  /// Listen to the store (rebuild on change).
  AppStore get store => AppScope.watch(this);

  /// Read the store without listening (event handlers).
  AppStore get readStore => AppScope.read(this);
}
