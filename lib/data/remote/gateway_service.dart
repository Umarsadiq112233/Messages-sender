import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/utils/phone.dart';
import '../models.dart';
import 'sms_channel.dart';
import 'supabase_repo.dart';

/// What the gateway needs from the app that hosts it.
abstract interface class GatewayHost {
  /// The number and SIM this phone sends from.
  SenderNumber? get activeSender;
  String get deviceId;
  AppSettings get settings;

  /// Running campaigns created on this phone. They are sent straight from
  /// the device, so they work without internet.
  List<Campaign> get localCampaigns;

  /// SMS units sent today according to the data on this phone.
  int get todaySentSms;

  /// True while a newly added sender number is still waiting to upload.
  bool senderNotUploaded(String senderId);

  /// True while the message has not reached the database at all.
  bool neverUploaded(String logId);

  /// False once the campaign was paused or stopped on this phone.
  bool mayContinue(String campaignId);

  /// Saves a message's new state on the device and queues it for upload.
  Future<void> record(Campaign campaign, DeliveryLog log);

  /// Every message of a local campaign has its result.
  void finishLocal(String campaignId);

  /// Uploads waiting results; true when nothing is left.
  Future<bool> upload();
}

/// The Android gateway: runs inside this same app on the phone whose SIM
/// sends the SMS. It sends the moment work arrives ([kick]) and one message
/// after another without any pause, and records each real radio result with
/// the sender number.
///
/// It also heartbeats the `gateway` row (connected / last_seen / phone name /
/// sender number / battery) so every panel shows the live gateway.
class GatewayService {
  GatewayService(this._repo, this._host);

  final SupabaseRepo _repo;
  final GatewayHost _host;
  final SmsChannel _channel = const SmsChannel();

  /// Fallback only — new messages are normally announced through [kick].
  static const _pollInterval = Duration(seconds: 2);
  static const _heartbeatEvery = Duration(seconds: 5);
  static const _netTimeout = Duration(seconds: 8);

  Timer? _timer;
  bool _running = false;
  bool _tickBusy = false;
  bool _again = false;

  /// This run's gateway-ownership token, stamped on the gateway row.
  String? _sessionId;

  /// True for a manual Connect: this phone takes the gateway over.
  bool _claiming = false;

  /// True once a heartbeat of this run has reached the database.
  bool _confirmed = false;
  bool get confirmed => _confirmed;
  DateTime? _lastBeat;

  /// Called when another phone has taken over as the gateway.
  void Function(String? deviceName)? onTakenOver;

  /// Called when this phone's sender number was deleted from the account.
  void Function()? onSenderRemoved;
  Map<String, String> _info = const {};
  int? _battery;
  bool _charging = false;

  String? get deviceName => _info['name'];
  String? get deviceModel => _info['model'];
  int? get batteryLevel => _battery;
  bool get batteryCharging => _charging;
  bool get isRunning => _running;

  /// Starts sending from this phone. False when this device cannot send,
  /// no sender number is set up, the SMS permission is denied, or (for
  /// auto-connect) another phone is the chosen gateway.
  ///
  /// [claimOwnership] is true for a manual Connect. Auto-connect passes
  /// false and never takes the gateway away from another phone — even one
  /// that is switched off right now.
  Future<bool> start({bool claimOwnership = true}) async {
    // A browser can never be the gateway.
    if (kIsWeb) return false;
    if (_running) {
      if (claimOwnership) _claiming = true;
      await _beat(force: true);
      kick();
      return true;
    }
    if (!SmsChannel.isSupported || _host.activeSender == null) return false;
    if (!await _channel.requestPermission()) return false;
    if (!claimOwnership) {
      try {
        final row = await _repo.gateway().timeout(_netTimeout);
        final device = row?['device_id'] as String?;
        if (device != null && device != _host.deviceId) return false;
      } catch (_) {
        // Offline — ownership is checked again once the internet is back.
      }
    }
    _info = await _channel.deviceInfo();
    _sessionId = '${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(0x7fffffff)}';
    _claiming = claimOwnership;
    _confirmed = false;
    _lastBeat = null;
    _running = true;
    await _closeInterrupted();
    await _beat(force: true);
    // E.g. the sender number no longer exists on the account.
    if (!_running) return false;
    _timer = Timer.periodic(_pollInterval, (_) => kick());
    kick();
    return true;
  }

  /// Looks for work right now.
  void kick() {
    if (!_running) return;
    if (_tickBusy) {
      _again = true;
    } else {
      unawaited(_tick());
    }
  }

  /// Stops sending and marks the gateway disconnected.
  Future<void> stop({DisconnectReason reason = DisconnectReason.byUser}) async {
    if (!_running) return;
    _halt();
    try {
      await _heartbeat(false, reason: reason).timeout(_netTimeout);
    } catch (_) {
      // Offline — panels notice the stale last_seen anyway.
    }
  }

  void _halt() {
    _running = false;
    _again = false;
    _timer?.cancel();
    _timer = null;
  }

  /// A send that was cut off (app closed mid-send) may have gone out, so it
  /// is marked unconfirmed and never sent a second time.
  Future<void> _closeInterrupted() async {
    for (final c in _host.localCampaigns) {
      for (final log in c.logs.where((l) => l.status == DeliveryStatus.sending).toList()) {
        _stamp(log);
        log
          ..status = DeliveryStatus.unconfirmed
          ..time = DateTime.now();
        await _host.record(c, log);
      }
    }
    try {
      // Results saved offline go up first, so they are not overwritten.
      if (await _host.upload().timeout(_netTimeout)) {
        await _repo.closeInterruptedSends().timeout(_netTimeout);
      }
    } catch (_) {
      // Offline — nothing in the database can be sent twice meanwhile.
    }
  }

  /// False (and the service stops) when another phone is the gateway now.
  Future<bool> _checkOwnership() async {
    final row = await _repo.gateway().timeout(_netTimeout);
    final owner = row?['owner_id'] as String?;
    final device = row?['device_id'] as String?;
    if (owner == null || owner == _sessionId || device == _host.deviceId) return true;
    // A manual Connect made offline claims the gateway once it can.
    if (_claiming && !_confirmed) return true;
    _halt();
    onTakenOver?.call(row?['device_name'] as String?);
    return false;
  }

  Future<void> _beat({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _lastBeat != null && now.difference(_lastBeat!) < _heartbeatEvery) return;
    _lastBeat = now;
    try {
      if (!await _checkOwnership()) return;
      if (!await _checkSender()) return;
      await _heartbeat(true).timeout(_netTimeout);
      _confirmed = true;
    } catch (_) {
      // Offline — keep sending what is on the phone.
    }
  }

  /// A number deleted from the account must never send again: the gateway
  /// stops itself and takes the number off the database row.
  Future<bool> _checkSender() async {
    final sender = _host.activeSender;
    if (sender != null) {
      if (_host.senderNotUploaded(sender.id)) return true;
      if (await _repo.senderExists(sender.number).timeout(_netTimeout)) return true;
    }
    _halt();
    try {
      await _heartbeat(false, reason: DisconnectReason.byUser).timeout(_netTimeout);
    } finally {
      onSenderRemoved?.call();
    }
    return false;
  }

  Future<void> _heartbeat(bool connected, {DisconnectReason? reason}) async {
    final b = await _channel.batteryStatus();
    if (b != null) {
      _battery = b.level;
      _charging = b.charging;
    }
    final sender = _host.activeSender;
    await _repo.gatewayHeartbeat(
      connected: connected,
      deviceName: _info['name'],
      model: _info['model'],
      operator: sender == null || sender.carrier.isEmpty ? _info['operator'] : sender.carrier,
      battery: _battery,
      charging: _battery == null ? null : _charging,
      disconnectReason: reason,
      ownerId: connected ? _sessionId : null,
      clearOwner: !connected,
      deviceId: connected ? _host.deviceId : null,
      simNumber: connected ? sender?.number : null,
      releaseNumber: !connected && reason == DisconnectReason.byUser,
    );
  }

  /// Records which phone, SIM and number handled [log].
  void _stamp(DeliveryLog log) {
    final s = _host.activeSender;
    log
      ..gatewayDevice = deviceName
      ..simSlot = s?.simSlot
      ..senderNumber = s?.number;
  }

  Future<void> _tick() async {
    if (!_running || _tickBusy) return;
    _tickBusy = true;
    try {
      do {
        _again = false;
        await _beat();
        if (!_running) return;
        // This phone's own campaigns first: they need no internet.
        for (final c in _host.localCampaigns) {
          await _sendCampaign(c, local: true);
          if (!_running) return;
        }
        // Then campaigns created on other devices.
        final localIds = {for (final c in _host.localCampaigns) c.id};
        final remote = await _repo.runningCampaigns().timeout(_netTimeout);
        for (final c in remote.where((c) => !localIds.contains(c.id))) {
          await _sendCampaign(c, local: false);
          if (!_running) return;
        }
      } while (_again && _running);
    } catch (_) {
      // Network hiccup — the next poll retries; waiting messages are safe.
    } finally {
      _tickBusy = false;
    }
  }

  Future<void> _fail(Campaign c, DeliveryLog log, FailReason reason) async {
    _stamp(log);
    log
      ..status = DeliveryStatus.failed
      ..reason = reason
      ..time = DateTime.now();
    await _host.record(c, log);
  }

  Future<void> _sendCampaign(Campaign c, {required bool local}) async {
    final sender = _host.activeSender;
    if (sender == null) return;
    final waiting = c.logs.where((l) => l.status == DeliveryStatus.pending).toList();
    final segments = c.segments < 1 ? 1 : c.segments;

    // Conditions that would make every message fail: say exactly why.
    FailReason? blocked;
    if (waiting.isNotEmpty) {
      if (!await _channel.hasPermission()) {
        blocked = FailReason.noPermission;
      } else if (!await _channel.simAvailable(simSlot: sender.simSlot)) {
        blocked = FailReason.noSim;
      }
    }

    // The database knows what other devices sent; offline use this phone's data.
    final limit = _host.settings.dailyLimit;
    var sentToday = 0;
    if (limit > 0) {
      sentToday = _host.todaySentSms;
      try {
        sentToday = max(sentToday, await _repo.sentSmsToday().timeout(_netTimeout));
      } catch (_) {}
    }

    for (final log in waiting) {
      if (!_running) return;
      if (!_host.mayContinue(c.id)) return;
      if (!local) {
        // Paused or stopped on another device since the fetch.
        if (await _repo.campaignState(c.id).timeout(_netTimeout) != CampaignState.running) return;
      }
      final stop =
          blocked ??
          (!Phone.isValid(log.phone) ? FailReason.notExist : null) ??
          (limit > 0 && sentToday + segments > limit ? FailReason.limitReached : null);

      // Claim the message in the database so it can never be sent twice. A
      // campaign that only exists on this phone needs no claim.
      if (!(local && _host.neverUploaded(log.id))) {
        try {
          if (!await _repo.claimLog(log.id).timeout(_netTimeout)) continue;
        } catch (_) {
          if (!local) return; // Wait for the internet.
        }
      }
      if (stop != null) {
        await _fail(c, log, stop);
        continue;
      }

      // Saved as "sending" first: if the app dies now it is not re-sent.
      log.status = DeliveryStatus.sending;
      if (local) await _host.record(c, log);
      final res = await _channel.sendResult(log.phone, c.message, simSlot: sender.simSlot);
      if (res.ok) sentToday += segments;
      _stamp(log);
      log
        // No answer from the radio is not proof of failure.
        ..status = res.ok
            ? DeliveryStatus.sent
            : (res.code == 'timeout' ? DeliveryStatus.unconfirmed : DeliveryStatus.failed)
        ..reason = res.failReason
        ..errorCode = res.ok ? null : res.code
        ..time = DateTime.now();
      await _host.record(c, log);
      await _beat();
    }
    if (!_running) return;
    if (local) {
      _host.finishLocal(c.id);
    } else {
      try {
        if (await _repo.allLogsFinished(c.id).timeout(_netTimeout)) await _repo.completeCampaign(c.id);
      } catch (_) {
        // The next tick retries.
      }
    }
  }
}
