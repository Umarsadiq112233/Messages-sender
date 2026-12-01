import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_icons.dart';
import '../../core/layout/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/phone.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/sms_counter.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/badges.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/mobile_ui.dart';
import '../../data/app_store.dart';
import '../../data/models.dart';
import '../../data/remote/sms_channel.dart';
import '../../l10n/l10n.dart';
import '../gateway/gateway_setup.dart';

enum _To { all, group, selected }

/// Draft survives navigating away and back.
String _draft = '';

/// Screen 8 — Compose & Send SMS (the heart of the panel).
///
/// Chat-style layout, like the phone's own Messages app: header, a
/// recipient card, the message as a chat bubble with a one-line summary
/// under it, and the message box pinned to the bottom. Text is kept to
/// a minimum — this is read on a phone.
class ComposeScreen extends StatefulWidget {
  const ComposeScreen({super.key, this.initialMode});

  /// `all` | `selected` | `group:<id>`
  final String? initialMode;

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  late final _msg = TextEditingController(text: _draft);
  late _To _to;
  String? _groupId;
  bool _sending = false;
  bool _connecting = false;

  /// SIMs present in this device (Android gateway phone only; empty
  /// elsewhere — the SIM 1 / SIM 2 choices below still work, the
  /// choice is a shared setting the gateway phone re-reads per SMS).

  List<(String, String)> _templates(AppLocalizations l) => [
    (l.tplSaleTitle, l.tplSale),
    (l.tplPaymentTitle, l.tplPayment),
    (l.tplClassTitle, l.tplClass),
    (l.tplEidTitle, l.tplEid),
  ];

  @override
  void initState() {
    super.initState();
    _applyMode(widget.initialMode);
  }

  @override
  void didUpdateWidget(covariant ComposeScreen old) {
    super.didUpdateWidget(old);
    if (old.initialMode != widget.initialMode) setState(() => _applyMode(widget.initialMode));
  }

  void _applyMode(String? mode) {
    final store = AppStore.instance;
    _groupId ??= store.groups.firstOrNull?.id;
    if (mode == 'selected') {
      _to = _To.selected;
    } else if (mode != null && mode.startsWith('group:')) {
      _to = _To.group;
      _groupId = mode.substring(6);
    } else if (mode == 'all') {
      _to = _To.all;
    } else {
      _to = store.selectedContacts.isNotEmpty ? _To.selected : _To.all;
    }
  }

  @override
  void dispose() {
    _draft = _msg.text;
    _msg.dispose();
    super.dispose();
  }

  /// The group actually in effect: the chosen one while it still
  /// exists, otherwise the first group. [_groupId] on its own goes
  /// stale — the chosen group can be deleted on the Groups screen, or
  /// the groups can finish loading (live mode) after this screen first
  /// built — and group mode then silently targeted nobody: the chips
  /// showed nothing selected and the recipient count stayed 0 even
  /// though groups with numbers existed.
  String? _effectiveGroupId(AppStore store) {
    final chosen = _groupId;
    if (chosen != null && store.groupById(chosen) != null) return chosen;
    return store.groups.firstOrNull?.id;
  }

  List<Contact> _recipients(AppStore store) => switch (_to) {
    _To.all => store.contacts,
    _To.group => store.contacts.where((c) => c.groupId == _effectiveGroupId(store)).toList(),
    _To.selected => store.selectedContacts,
  };

  Audience _audience(AppStore store) => switch (_to) {
    _To.all => const Audience(AudienceKind.all),
    _To.group => Audience(AudienceKind.group, name: store.groupById(_effectiveGroupId(store))?.name ?? '-'),
    // Count the actual recipient list, not the raw id set, so the
    // audience recorded on the campaign always matches who got the SMS.
    _To.selected => Audience(AudienceKind.selected, count: store.selectedContacts.length),
  };

  String? _blockReason(AppStore store, int count, SmsCount sms) {
    if (_msg.text.trim().isEmpty) return context.l10n.blockNoMessage;
    if (count == 0) return context.l10n.blockNoRecipients;
    if (!store.gatewayOnline) return context.l10n.blockGateway;
    if (store.activeCampaign != null) return context.l10n.blockRunning;
    // Daily limit fully used: sending would only queue messages the
    // gateway must refuse. (A partially-used limit still warns below
    // and the gateway fails just the overflow, with the reason shown.)
    final remainingToday = store.todayRemaining;
    if (remainingToday != null && remainingToday <= 0) {
      return context.l10n.dailyLimitUsedUp;
    }
    // The package block only applies when a package balance has
    // actually been entered in Settings. packageRemaining is 0 when it
    // was never set (the database default), and blocking on that made
    // every campaign unsendable.
    if (store.settings.packageRemaining > 0 && count * sms.segments > store.settings.packageRemaining) {
      return context.l10n.blockPackage;
    }
    return null;
  }

  /// "0300-1234567 · SIM 1 · Jazz" — the number the message goes out from,
  /// shown on the screen and in the confirm dialog.
  String _senderLabel(AppStore store) {
    final own = SmsChannel.isSupported ? store.activeSender : null;
    final number = own?.number ?? store.gateway.simNumber;
    if (number.isEmpty) return context.l10n.senderNotSet;
    final sim = own != null ? simName(context, own.simSlot, own.carrier) : store.gateway.operator;
    return [Phone.format(number), sim].where((x) => x.isNotEmpty).join(' · ');
  }

  /// Confirm dialog: recipients, total SMS and sending SIM, plus a
  /// short note when it matters (Test Mode, or not enough of today's
  /// limit for everyone). Confirming runs the existing send flow.
  Future<bool> _confirmSend(AppStore store, int recipientCount, int totalSms) async {
    final l = context.l10n;
    final testMode = store.settings.testMode;
    final remaining = store.todayRemaining;
    final result = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x990F172A),
      builder: (ctx) {
        Widget row(String label, String value) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: Row(
            children: [
              Text(label, style: const TextStyle(fontSize: 14.5, color: AppColors.textMuted)),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  value,
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        );
        return Dialog(
          backgroundColor: Colors.white,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.sendThisMessage, style: AppText.h3),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      children: [
                        row(l.recipients, Fmt.number(recipientCount)),
                        const Divider(height: 1),
                        row(l.totalSmsShort, Fmt.number(totalSms)),
                        const Divider(height: 1),
                        row(l.sendFrom, _senderLabel(store)),
                      ],
                    ),
                  ),
                  if (testMode)
                    _note(AppIcons.infoOutlineRounded, l.testModeConfirmNote, AppColors.primary, AppColors.primaryTint)
                  else if (remaining != null && totalSms > remaining)
                    _note(
                      AppIcons.warningAmberRounded,
                      l.onlyLeftTodayNote(Fmt.number(remaining)),
                      AppColors.warningDark,
                      AppColors.warningSoft,
                    ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: AppButton(
                          label: l.cancel,
                          variant: AppButtonVariant.outline,
                          onPressed: () => Navigator.of(ctx).pop(false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppButton(label: l.sendNow, onPressed: () => Navigator.of(ctx).pop(true)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    return result ?? false;
  }

  Widget _note(IconData icon, String text, Color color, Color background) => Container(
    margin: const EdgeInsets.only(top: 14),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(12)),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 19, color: color),
        const SizedBox(width: 9),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13.5, height: 1.4, color: color)),
        ),
      ],
    ),
  );

  /// Gateway-first guard: in live mode with Test Mode OFF, only the
  /// connected gateway phone can actually send. When it is not
  /// connected, say so up front and offer to open the Gateway screen
  /// instead of queueing messages into a void.
  Future<void> _showGatewayOfflineDialog() async {
    final l = context.l10n;
    final goGateway = await showDialog<bool>(
      context: context,
      barrierColor: const Color(0x990F172A),
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        insetPadding: const EdgeInsets.all(16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l.gatewayOffline, style: AppText.h3),
                const SizedBox(height: 10),
                Text(l.blockGateway, style: AppText.body.copyWith(color: AppColors.textMuted)),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: AppButton(
                        label: l.cancel,
                        variant: AppButtonVariant.outline,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppButton(label: l.openGateway, onPressed: () => Navigator.of(ctx).pop(true)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (goGateway == true && mounted) context.go('/gateway');
  }

  Future<void> _send() async {
    final store = context.readStore;
    // Gateway-first: never queue a real campaign while the sending
    // phone is disconnected — guide the user to connect it first.
    if (store.isLive && !store.settings.testMode && !store.gatewayOnline) {
      await _showGatewayOfflineDialog();
      return;
    }
    final recipients = _recipients(store);
    final sms = SmsCount.of(_msg.text);
    final total = recipients.length * sms.segments;
    final ok = await _confirmSend(store, recipients.length, total);
    if (!ok || !mounted) return;
    // The gateway may have dropped while the confirm dialog was open.
    if (store.isLive && !store.settings.testMode && !store.gatewayOnline) {
      AppToast.warning(context.l10n.blockGateway, title: context.l10n.gatewayOffline);
      return;
    }
    setState(() => _sending = true);
    store.startCampaign(
      recipients: recipients,
      message: _msg.text.trim(),
      segments: sms.segments,
      audience: _audience(store),
    );
    if (_to == _To.selected) store.clearSelection();
    _msg.clear();
    _draft = '';
    AppToast.success(context.l10n.queueCreated(recipients.length), title: context.l10n.sendingStarted);
    context.go('/queue');
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final mobile = context.isMobile;
    final recipients = _recipients(store);
    final sms = SmsCount.of(_msg.text);
    final reason = _blockReason(store, recipients.length, sms);
    if (mobile) return _mobileBody(context, store, recipients, sms, reason);
    const pad = 24.0;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: Column(
          children: [
            _header(context, store),
            if (!store.gatewayOnline) _gatewayWarning(context),
            // One scroll area: the card stays on top, the bubble and the
            // summary sit at the bottom, and small screens (or an open
            // keyboard) simply scroll.
            Expanded(
              child: LayoutBuilder(
                builder: (context, c) => SingleChildScrollView(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: c.maxHeight),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(pad, 12, pad, 12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _recipientCard(context, store, recipients),
                          ..._chatArea(context, store, recipients, sms),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _inputBar(context, store, recipients, sms, reason),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════ Phone layout ═══════════════════════════

  Widget _mobileBody(BuildContext context, AppStore store, List<Contact> recipients, SmsCount sms, String? reason) {
    final l = context.l10n;
    final online = store.gatewayOnline;
    return ColoredBox(
      color: MobileUi.bg,
      child: Column(
        children: [
          MobileHeader(
            title: l.newMessage,
            subtitle: AppInfo.name,
            action: Material(
              color: Colors.white.withValues(alpha: .14),
              shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .26))),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => context.go('/gateway'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: online ? const Color(0xFF7EE2A0) : const Color(0xFFFFC25C),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        online ? l.statusConnected : l.statusOffline,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                // The message box takes whatever height is left over.
                final used = 330 + (online ? 0 : 62) + (_to == _To.all ? 0 : 50);
                final lines = ((box.maxHeight - used) / 23).floor().clamp(2, 10);
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!online) ...[_mobileOffline(context, store), const SizedBox(height: 10)],
                      _addressCard(context, store, recipients),
                      const SizedBox(height: 10),
                      _messageCard(context, sms, lines),
                    ],
                  ),
                );
              },
            ),
          ),
          _sendBar(context, store, recipients, sms, reason),
        ],
      ),
    );
  }

  /// Phone not connected: one line, with the fix right on it.
  Widget _mobileOffline(BuildContext context, AppStore store) {
    final l = context.l10n;
    // On the sending phone with a number chosen, connect from here.
    final canConnect = SmsChannel.isSupported && store.activeSender != null;
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(12, 6, 6, 6),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF7C566)),
      ),
      child: Row(
        children: [
          const Icon(AppIcons.warningAmberRounded, color: AppColors.warningDark, size: 20),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              l.phoneNotConnected,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppColors.warningDark, fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: _connecting
                ? null
                : () async {
                    if (!canConnect) return context.go('/gateway');
                    setState(() => _connecting = true);
                    final ok = await store.connectGateway();
                    if (!mounted) return;
                    setState(() => _connecting = false);
                    if (!ok && context.mounted) context.go('/gateway');
                  },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.warningDark,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: Text(
              _connecting ? l.connecting : (canConnect ? l.connectNow : l.openGateway),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _label(String text) =>
      Text(text, style: const TextStyle(color: MobileUi.ink, fontSize: 14, fontWeight: FontWeight.w800));

  /// A small blue text button with an icon, e.g. "Change".
  Widget _action(IconData icon, String label, VoidCallback onTap) => Material(
    color: MobileUi.tint,
    borderRadius: BorderRadius.circular(10),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: MobileUi.blue),
            const SizedBox(width: 5),
            Text(label, style: const TextStyle(color: MobileUi.blue, fontSize: 12, fontWeight: FontWeight.w800)),
          ],
        ),
      ),
    ),
  );

  /// "From" (the sender number) and "To" (the recipients) in one card.
  Widget _addressCard(BuildContext context, AppStore store, List<Contact> recipients) {
    final l = context.l10n;
    final groupId = _effectiveGroupId(store);
    final own = SmsChannel.isSupported ? store.activeSender : null;
    final number = own?.number ?? store.gateway.simNumber;
    final sim = own != null ? simName(context, own.simSlot, own.carrier) : store.gateway.operator;
    void changeSim() => SmsChannel.isSupported ? showGatewaySetup(context) : context.go('/gateway');

    Widget tab(_To value, IconData icon, String label) {
      final on = _to == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() {
              _to = value;
              if (value == _To.group) _groupId ??= store.groups.firstOrNull?.id;
            }),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(
                color: on ? MobileUi.blue : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Icon(icon, size: 17, color: on ? Colors.white : MobileUi.muted),
                    const SizedBox(width: 6),
                    Text(
                      label,
                      style: TextStyle(
                        color: on ? Colors.white : MobileUi.muted,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return MobileCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // From
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: MobileUi.tint, borderRadius: BorderRadius.circular(12)),
                child: const Icon(AppIcons.simCardRounded, color: MobileUi.blue, size: 20),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [l.sendFrom, sim].where((x) => x.isNotEmpty).join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: MobileUi.muted, fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      number.isEmpty ? l.senderNotSet : Phone.format(number),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: MobileUi.ink, fontSize: 15.5, fontWeight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _action(AppIcons.syncRounded, l.changeShort, changeSim),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 11),
            child: Divider(height: 1, thickness: 1, color: MobileUi.line),
          ),
          // To
          Row(
            children: [
              Expanded(child: _label(l.recipients)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(color: MobileUi.tint, borderRadius: BorderRadius.circular(999)),
                child: Text(
                  Fmt.number(recipients.length),
                  style: const TextStyle(color: MobileUi.blue, fontSize: 13, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(color: MobileUi.bg, borderRadius: BorderRadius.circular(13)),
            child: Row(
              children: [
                tab(_To.all, AppIcons.contactsOutlined, l.all),
                tab(_To.group, AppIcons.groupsOutlined, l.group),
                tab(_To.selected, AppIcons.checkCircleOutlineRounded, l.modeSelected),
              ],
            ),
          ),
          if (_to == _To.group) ...[
            const SizedBox(height: 10),
            if (store.groups.isEmpty)
              Row(
                children: [
                  Expanded(child: _mutedLine(l.noGroupMade)),
                  _action(AppIcons.addRounded, l.makeGroup, () => context.go('/groups')),
                ],
              )
            else
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (i, g) in store.groups.indexed) ...[
                      if (i > 0) const SizedBox(width: 8),
                      MobileChip(
                        label: g.name,
                        count: Fmt.number(store.groupCount(g.id)),
                        selected: groupId == g.id,
                        onTap: () => setState(() => _groupId = g.id),
                      ),
                    ],
                  ],
                ),
              ),
          ],
          if (_to == _To.selected) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Text(
                    // Who was picked, by name.
                    recipients.isEmpty ? l.noneSelectedTitle : recipients.map((c) => c.name).join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: MobileUi.ink, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                _action(AppIcons.addRounded, l.chooseShort, () => context.go('/numbers')),
              ],
            ),
          ],
        ],
      ),
    );
  }

  void _useTemplate(String text) => setState(() {
    _msg.text = text;
    _msg.selection = TextSelection.collapsed(offset: text.length);
  });

  /// The message editor with its counter and ready-made templates.
  Widget _messageCard(BuildContext context, SmsCount sms, int lines) {
    final l = context.l10n;
    return MobileCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: _label(l.rptColMessage)),
              Text(
                '${l.charsCount(sms.characters)} · ${l.smsCount(sms.segments)}',
                style: const TextStyle(color: MobileUi.muted, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              if (_msg.text.isNotEmpty)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 10),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(_msg.clear),
                    child: Text(
                      l.clearMessage,
                      style: const TextStyle(color: MobileUi.blue, fontSize: 12, fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _msg,
            minLines: lines,
            maxLines: lines + 3,
            onChanged: (_) => setState(() {}),
            textDirection: _msg.text.isEmpty ? null : (_isRtl(_msg.text) ? TextDirection.rtl : TextDirection.ltr),
            style: const TextStyle(color: MobileUi.ink, fontSize: 15, height: 1.5),
            decoration: InputDecoration(
              hintText: l.composeInputHint,
              filled: true,
              fillColor: MobileUi.bg,
              contentPadding: const EdgeInsets.all(14),
              border: _fieldBorder(MobileUi.line),
              enabledBorder: _fieldBorder(MobileUi.line),
              focusedBorder: _fieldBorder(MobileUi.blue),
            ),
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final (i, (title, text)) in _templates(l).indexed) ...[
                  if (i > 0) const SizedBox(width: 8),
                  MobileChip(label: title, icon: AppIcons.descriptionOutlined, onTap: () => _useTemplate(text)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Pinned above the bottom bar: the totals, why sending is blocked, and Send.
  Widget _sendBar(
    BuildContext context,
    AppStore store,
    List<Contact> recipients,
    SmsCount sms,
    String? reason,
  ) {
    final l = context.l10n;
    final canSend = reason == null && !_sending;
    final total = recipients.length * sms.segments;
    final remaining = store.todayRemaining;
    final warning = _msg.text.trim().isNotEmpty && recipients.isNotEmpty;
    final facts = [
      l.summaryRecipients(Fmt.number(recipients.length)),
      l.summarySms(Fmt.number(total)),
      if (remaining != null) l.summaryLeftToday(Fmt.number(remaining)),
    ].join('  •  ');

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: MobileUi.line)),
      ),
      // The raised Send button of the bottom bar reaches into this space.
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 27),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            // A running campaign is one tap away.
            onTap: reason == l.blockRunning ? () => context.go('/queue') : null,
            child: Text(
              reason ?? facts,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: reason != null && warning ? AppColors.warningDark : MobileUi.muted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 6),
          FilledButton(
            onPressed: canSend ? _send : null,
            style: FilledButton.styleFrom(
              backgroundColor: MobileUi.blue,
              foregroundColor: Colors.white,
              disabledBackgroundColor: AppColors.disabledBg,
              disabledForegroundColor: AppColors.textMuted,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_sending)
                  const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                  )
                else
                  const Icon(AppIcons.sendRounded, size: 19),
                const SizedBox(width: 9),
                Text(l.navSend, style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════ Tablet / desktop ═══════════════════════════

  /// Send-icon mark, "New message" with the app name under it, and a
  /// live Connected / Offline pill driven by the same gatewayOnline
  /// check the rest of the panel uses. On phones this replaces the
  /// shell's top bar, so it also covers the status-bar inset.
  Widget _header(BuildContext context, AppStore store) {
    final online = store.gatewayOnline;
    final mobile = context.isMobile;
    return Container(
      decoration: mobile
          ? const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: AppColors.border)),
            )
          : null,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(mobile ? 16 : 24, mobile ? 10 : 18, mobile ? 16 : 24, mobile ? 10 : 0),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(12)),
                child: const Icon(AppIcons.sendRounded, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.l10n.newMessage,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      AppInfo.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: () => context.go('/gateway'),
                child: Pill(
                  label: online ? context.l10n.statusConnected : context.l10n.statusOffline,
                  color: online ? AppColors.successDark : AppColors.warningDark,
                  background: online ? AppColors.successSoft : AppColors.warningSoft,
                  dot: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Amber "phone not connected" strip with a direct way to the
  /// Gateway screen — sending stays blocked until the phone is back.
  Widget _gatewayWarning(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    color: AppColors.warningSoft,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(AppIcons.warningAmberRounded, size: 20, color: AppColors.warningDark),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.l10n.phoneNotConnected,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.warningDark),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: () => context.go('/gateway'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.warningDark,
            backgroundColor: Colors.white,
            side: const BorderSide(color: AppColors.warning),
            minimumSize: const Size(0, 40),
            padding: const EdgeInsets.symmetric(horizontal: 16),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: Text(context.l10n.openGateway, style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ],
    ),
  );

  /// All / Group / Selected, the mode's detail, one count line and the
  /// sending SIM — the same recipient count the summary and the send
  /// action use.
  Widget _recipientCard(BuildContext context, AppStore store, List<Contact> recipients) {
    final groupId = _effectiveGroupId(store);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        boxShadow: AppShadows.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedTabs<_To>(
            height: 48,
            value: _to,
            onChanged: (v) => setState(() {
              _to = v;
              if (v == _To.group) _groupId ??= store.groups.firstOrNull?.id;
            }),
            items: [
              (value: _To.all, label: context.l10n.all, icon: null),
              (value: _To.group, label: context.l10n.group, icon: null),
              (value: _To.selected, label: context.l10n.modeSelected, icon: null),
            ],
          ),
          if (_to == _To.group) ...[
            const SizedBox(height: 12),
            if (store.groups.isEmpty) ...[
              _mutedLine(context.l10n.noGroupMade),
              _linkButton(AppIcons.addRounded, context.l10n.makeGroup, () => context.go('/groups')),
            ] else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in store.groups)
                    _groupChip(
                      name: g.name,
                      count: store.groupCount(g.id),
                      selected: groupId == g.id,
                      onTap: () => setState(() => _groupId = g.id),
                    ),
                ],
              ),
          ],
          if (_to == _To.selected && recipients.isEmpty) ...[
            const SizedBox(height: 12),
            _mutedLine(context.l10n.noneSelectedTitle),
            _linkButton(AppIcons.storageRounded, context.l10n.chooseFromDatabase, () => context.go('/numbers')),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              const Icon(AppIcons.peopleOutlineRounded, size: 20, color: AppColors.textMuted),
              const SizedBox(width: 9),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: Fmt.number(recipients.length),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      // Plural-aware: "1 number will receive it".
                      TextSpan(text: context.l10n.willGoToSuffixFor(recipients.length)),
                    ],
                  ),
                  style: const TextStyle(fontSize: 14.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Divider(height: 1),
          const SizedBox(height: 12),
          _simRow(context, store),
        ],
      ),
    );
  }

  Widget _mutedLine(String text) => Text(text, style: const TextStyle(fontSize: 14, color: AppColors.textMuted));

  Widget _linkButton(IconData icon, String label, VoidCallback onTap) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
    ),
  );

  Widget _groupChip({required String name, required int count, required bool selected, required VoidCallback onTap}) {
    final fg = selected ? Colors.white : AppColors.text;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppColors.primary : Colors.white,
        shape: StadiumBorder(side: BorderSide(color: selected ? AppColors.primary : AppColors.borderStrong)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (selected) ...[
                  const Icon(AppIcons.checkRounded, size: 17, color: Colors.white),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: fg),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  Fmt.number(count),
                  style: TextStyle(fontSize: 13.5, color: selected ? Colors.white70 : AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The sender number; on the gateway phone it can be changed here.
  Widget _simRow(BuildContext context, AppStore store) {
    return Row(
      children: [
        Text('${context.l10n.sendFrom}:', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(width: 12),
        Expanded(
          child: Material(
            color: AppColors.surfaceAlt,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: AppColors.borderStrong),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: SmsChannel.isSupported ? () => showGatewaySetup(context) : () => context.go('/gateway'),
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _senderLabel(store),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const Icon(AppIcons.chevronRightRounded, size: 21, color: AppColors.textMuted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  bool _isRtl(String text) => RegExp(r'[؀-ۿ]').hasMatch(text);

  /// The message as a chat bubble (or a quiet placeholder) and one
  /// summary line: recipients, total SMS and left today.
  /// Returned as separate pieces so the page can space them out.
  List<Widget> _chatArea(BuildContext context, AppStore store, List<Contact> recipients, SmsCount sms) {
    final l = context.l10n;
    final total = recipients.length * sms.segments;
    // Remaining today = daily limit − SMS actually sent today (segment
    // weighted, real delivery results). Null when no limit is set.
    final remaining = store.todayRemaining;
    final text = _msg.text;
    final empty = text.trim().isEmpty;
    const muted = TextStyle(fontSize: 12.5, color: AppColors.textMuted);

    final facts = <Widget>[
      Text(l.summaryRecipients(Fmt.number(recipients.length)), style: muted),
      Text(l.summarySms(Fmt.number(total)), style: muted),
      if (remaining != null)
        Text(
          l.summaryLeftToday(Fmt.number(remaining)),
          style: remaining <= 0 ? muted.copyWith(color: AppColors.warningDark, fontWeight: FontWeight.w800) : muted,
        ),
    ];

    final summary = Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 4,
      children: [
        for (final (i, fact) in facts.indexed) ...[
          if (i > 0) const Text('•', style: TextStyle(fontSize: 12.5, color: AppColors.textSubtle)),
          fact,
        ],
      ],
    );

    if (empty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: AppColors.primaryTint, borderRadius: BorderRadius.circular(14)),
                child: const Icon(AppIcons.chatBubbleOutlineRounded, size: 24, color: AppColors.primary),
              ),
              const SizedBox(height: 12),
              Text(l.msgPreviewEmpty, textAlign: TextAlign.center, style: muted.copyWith(fontSize: 13.5)),
            ],
          ),
        ),
        summary,
      ];
    }

    return [
      Padding(
        padding: const EdgeInsets.only(top: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Container(
                constraints: BoxConstraints(maxWidth: context.isMobile ? 280 : 520),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadiusDirectional.only(
                    topStart: Radius.circular(18),
                    topEnd: Radius.circular(18),
                    bottomStart: Radius.circular(18),
                    bottomEnd: Radius.circular(4),
                  ),
                ),
                child: Text(
                  text,
                  textDirection: _isRtl(text) ? TextDirection.rtl : TextDirection.ltr,
                  style: const TextStyle(fontSize: 14.5, height: 1.55, color: Colors.white),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(l.smsPerNumberLong(sms.segments), textAlign: TextAlign.end, style: muted),
            const SizedBox(height: 12),
            summary,
          ],
        ),
      ),
    ];
  }

  /// Pinned to the bottom: one status line (why sending is blocked, and
  /// the character / SMS count), then templates, message box and send.
  Widget _inputBar(BuildContext context, AppStore store, List<Contact> recipients, SmsCount sms, String? reason) {
    final l = context.l10n;
    final canSend = reason == null && !_sending;
    // Once there is a message and someone to get it, whatever still
    // blocks sending needs fixing, so it reads as a warning.
    final warning = _msg.text.trim().isNotEmpty && recipients.isNotEmpty;
    final running = reason == l.blockRunning;
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          // On phones the raised Send tab of the bottom bar pokes up into
          // this area, so leave room under the message box.
          padding: EdgeInsets.fromLTRB(12, 10, 12, context.isMobile ? 22 : 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: reason == null
                        ? const SizedBox.shrink()
                        : GestureDetector(
                            // A running campaign is one tap away.
                            onTap: running ? () => context.go('/queue') : null,
                            child: Text(
                              reason,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: warning ? AppColors.warningDark : AppColors.textMuted,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '${l.charsCount(sms.characters)} · ${l.smsCount(sms.segments)}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  PopupMenuButton<String>(
                    tooltip: l.templates,
                    onSelected: (t) => setState(() {
                      _msg.text = t;
                      _msg.selection = TextSelection.collapsed(offset: t.length);
                    }),
                    itemBuilder: (_) => [
                      for (final (title, text) in _templates(l))
                        PopupMenuItem(
                          value: text,
                          height: 56,
                          child: SizedBox(
                            width: 280,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
                                Text(
                                  text,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppText.caption.copyWith(fontSize: 13),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.borderStrong),
                      ),
                      child: const Icon(AppIcons.descriptionOutlined, color: AppColors.primary, size: 21),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _msg,
                      minLines: 1,
                      maxLines: 2,
                      onChanged: (_) => setState(() {}),
                      textDirection: _msg.text.isEmpty
                          ? null
                          : (_isRtl(_msg.text) ? TextDirection.rtl : TextDirection.ltr),
                      style: const TextStyle(fontSize: 15, height: 1.4),
                      decoration: InputDecoration(
                        hintText: l.composeInputHint,
                        hintMaxLines: 1,
                        isDense: true,
                        filled: true,
                        fillColor: AppColors.surfaceAlt,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12.5),
                        border: _fieldBorder(AppColors.borderStrong),
                        enabledBorder: _fieldBorder(AppColors.borderStrong),
                        focusedBorder: _fieldBorder(AppColors.primary),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Semantics(
                    button: true,
                    enabled: canSend,
                    label: l.navSend,
                    child: Material(
                      color: canSend ? AppColors.primary : AppColors.disabledBg,
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: canSend ? _send : null,
                        child: SizedBox(
                          width: 48,
                          height: 48,
                          child: _sending
                              ? const Padding(
                                  padding: EdgeInsets.all(13),
                                  child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white),
                                )
                              : Icon(
                                  AppIcons.sendRounded,
                                  color: canSend ? Colors.white : AppColors.disabledFg,
                                  size: 22,
                                ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  OutlineInputBorder _fieldBorder(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(24),
    borderSide: BorderSide(color: color),
  );
}
