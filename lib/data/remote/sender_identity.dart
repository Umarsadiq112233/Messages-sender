import 'package:shared_preferences/shared_preferences.dart';

/// This phone's own sending-SIM numbers, typed in once by the phone's
/// owner on the Gateway screen and stored ONLY on this device (never
/// in Supabase): several phones share one panel account, and each
/// phone's SIM number is different, so a shared setting would stamp
/// the wrong sender on other phones' messages.
///
/// One number per SIM slot choice (-1 = the phone's default SIM,
/// 0 = SIM 1, 1 = SIM 2), matching the sim_slot the gateway sends
/// with. Android cannot reliably report a SIM's own phone number,
/// which is why the number is typed in by hand — and why a slot with
/// nothing saved stamps no sender number at all, never a guess.
class SenderIdentity {
  SenderIdentity._();

  static String _key(int simSlot) => 'sender_number_slot_$simSlot';

  /// The number saved on this device for [simSlot], or null when the
  /// owner has not typed one in for that slot.
  static Future<String?> loadNumber(int simSlot) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_key(simSlot))?.trim();
      return (v == null || v.isEmpty) ? null : v;
    } catch (_) {
      return null;
    }
  }

  /// Saves (or, for an empty value, clears) this device's number for
  /// [simSlot].
  static Future<void> saveNumber(int simSlot, String number) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = number.trim();
      if (v.isEmpty) {
        await prefs.remove(_key(simSlot));
      } else {
        await prefs.setString(_key(simSlot), v);
      }
    } catch (_) {
      // Not persisted (e.g. tests) — this session's behavior is unchanged.
    }
  }
}
