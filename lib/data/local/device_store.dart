import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models.dart';

/// What belongs to this phone only: its identity, the number it sends from,
/// and the last copy of the account data for opening the app offline.
class DeviceStore {
  DeviceStore._();

  static const _idKey = 'device_id';
  static const _senderKey = 'active_sender';
  static const _setupKey = 'gateway_setup_dismissed';
  static String _snapshotKey(String userId) => 'snapshot_v1_$userId';

  /// A stable random id for this installation.
  static Future<String> deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_idKey);
    if (id == null) {
      id = const Uuid().v4();
      await prefs.setString(_idKey, id);
    }
    return id;
  }

  /// The sender number (and SIM) this phone sends from, per account.
  static Future<SenderNumber?> loadSender(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('${_senderKey}_$userId');
      return raw == null ? null : SenderNumber.fromRow(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSender(String userId, SenderNumber? sender) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '${_senderKey}_$userId';
      if (sender == null) {
        await prefs.remove(key);
      } else {
        await prefs.setString(key, jsonEncode(sender.toRow()));
      }
    } catch (_) {
      // Not persisted — the choice applies until the app closes.
    }
  }

  /// "Not now" on the first-run phone setup.
  static Future<bool> setupDismissed() async {
    try {
      return (await SharedPreferences.getInstance()).getBool(_setupKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> dismissSetup() async {
    try {
      await (await SharedPreferences.getInstance()).setBool(_setupKey, true);
    } catch (_) {}
  }

  static Future<Map<String, dynamic>?> loadSnapshot(String userId) async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_snapshotKey(userId));
      return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveSnapshot(String userId, Map<String, dynamic>? data) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (data == null) {
        await prefs.remove(_snapshotKey(userId));
      } else {
        await prefs.setString(_snapshotKey(userId), jsonEncode(data));
      }
    } catch (_) {
      // Storage full / unavailable — offline opening just won't have data.
    }
  }
}
