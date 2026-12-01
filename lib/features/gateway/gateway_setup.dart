import 'package:flutter/material.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/phone.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/form_fields.dart';
import '../../data/app_store.dart';
import '../../data/local/device_store.dart';
import '../../data/models.dart';
import '../../data/remote/sms_channel.dart';
import '../../l10n/l10n.dart';

/// Opens "set up this phone": SMS permission → sending SIM → sender number
/// → connect. Only meaningful on the Android phone that sends.
Future<void> showGatewaySetup(BuildContext context, {bool firstRun = false}) => Navigator.of(
  context,
  rootNavigator: true,
).push<void>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => GatewaySetupScreen(firstRun: firstRun)));

/// "SIM 1 · Jazz", or the phone's default SIM.
String simName(BuildContext context, int slot, String carrier) {
  if (slot < 0) return carrier.isEmpty ? context.l10n.simPhoneDefault : carrier;
  return carrier.isEmpty ? context.l10n.simSlot(slot + 1) : context.l10n.simSlotCarrier(slot + 1, carrier);
}

/// Offers the setup once, right after the first sign-in on a sending phone.
class GatewayOnboarding extends StatefulWidget {
  const GatewayOnboarding({super.key, required this.child});
  final Widget child;

  @override
  State<GatewayOnboarding> createState() => _GatewayOnboardingState();
}

class _GatewayOnboardingState extends State<GatewayOnboarding> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _offer());
  }

  Future<void> _offer() async {
    if (!mounted || !SmsChannel.isSupported) return;
    final store = context.readStore;
    if (!store.isLive || store.activeSender != null) return;
    if (await DeviceStore.setupDismissed() || !mounted) return;
    await showGatewaySetup(context, firstRun: true);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class GatewaySetupScreen extends StatefulWidget {
  const GatewaySetupScreen({super.key, this.firstRun = false});
  final bool firstRun;

  @override
  State<GatewaySetupScreen> createState() => _GatewaySetupScreenState();
}

class _GatewaySetupScreenState extends State<GatewaySetupScreen> {
  static const _channel = SmsChannel();

  final _number = TextEditingController();
  List<SimInfo> _sims = const [];
  bool _smsAllowed = false;
  bool _busy = false;
  int _slot = -1;

  /// The chosen saved number; null while typing a new one.
  String? _savedId;
  String? _error;

  @override
  void initState() {
    super.initState();
    final current = context.readStore.activeSender;
    _savedId = current?.id;
    _slot = current?.simSlot ?? -1;
    _refresh();
  }

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool ask = false}) async {
    var allowed = await _channel.hasPermission();
    if (ask) {
      allowed = await _channel.requestPermission();
      await _channel.requestPhoneStatePermission();
    }
    final sims = await _channel.listSims();
    if (!mounted) return;
    setState(() {
      _smsAllowed = allowed;
      _sims = sims;
      // With SIMs listed, one of them must be chosen explicitly.
      if (sims.isNotEmpty && !sims.any((s) => s.slot == _slot)) {
        _slot = sims.length == 1 ? sims.first.slot : -1;
      }
    });
  }

  String get _carrier => _sims.where((s) => s.slot == _slot).firstOrNull?.carrier ?? '';

  Future<void> _finish() async {
    final store = context.readStore;
    final l = context.l10n;
    if (_sims.isNotEmpty && _slot < 0) {
      setState(() => _error = l.setupPickSim);
      return;
    }
    var sender = store.senders.where((s) => s.id == _savedId).firstOrNull;
    if (sender == null) {
      final problem = Phone.issue(_number.text);
      if (problem != null) {
        setState(() => _error = l.phoneIssue(problem));
        return;
      }
    }
    setState(() => _error = null);
    final number = sender?.number ?? Phone.normalize(_number.text);
    final sim = simName(context, _slot, _carrier);

    // Confirmation before anything is saved.
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.setupConfirmTitle),
        content: Text(l.setupConfirmMsg(Phone.format(number), sim)),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(l.setupConfirmYes)),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    sender ??= store.addSender(number, simSlot: _slot, carrier: _carrier);
    if (sender == null) {
      setState(() {
        _busy = false;
        _error = l.setupLimit(SenderNumber.maxPerAccount);
      });
      return;
    }
    await store.useSender(sender.onSim(simSlot: _slot, carrier: _carrier));
    final connected = await store.connectGateway();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!connected) {
      setState(() => _error = l.setupConnectFailed);
      return;
    }
    final device = store.gateway.deviceName;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        icon: const Icon(AppIcons.checkCircleRounded, color: AppColors.success, size: 56),
        title: Text(l.gwConnectedTitle, textAlign: TextAlign.center),
        content: Text(
          l.setupDoneMsg(device.isEmpty ? '—' : device, sim, Phone.format(number)),
          textAlign: TextAlign.center,
        ),
        actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(l.setupDoneButton))],
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete(SenderNumber s) async {
    final l = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l.setupDeleteTitle),
        content: Text(l.setupDeleteMsg(Phone.format(s.number))),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text(l.confirmDelete)),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    context.readStore.removeSender(s);
    if (_savedId == s.id) setState(() => _savedId = null);
  }

  Future<void> _skip() async {
    await DeviceStore.dismissSetup();
    if (mounted) Navigator.of(context).pop();
  }

  Widget _step(int n, String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: AppColors.primary,
                child: Text(
                  '$n',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: AppText.h3)),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );

  Widget _option({
    required bool selected,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
    Widget? trailing,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: selected ? AppColors.primaryTint : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: selected ? AppColors.primary : AppColors.border, width: selected ? 1.6 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        selected: selected,
        leading: Icon(
          selected ? AppIcons.radioButtonCheckedRounded : AppIcons.radioButtonOffRounded,
          color: selected ? AppColors.primary : AppColors.textMuted,
        ),
        title: Text(title, style: AppText.bodyStrong),
        subtitle: subtitle == null || subtitle.isEmpty ? null : Text(subtitle, style: AppText.caption),
        trailing: trailing,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final l = context.l10n;
    final typing = _savedId == null || !store.senders.any((s) => s.id == _savedId);
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text(l.setupTitle),
        actions: [if (widget.firstRun) TextButton(onPressed: _busy ? null : _skip, child: Text(l.setupLater))],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(l.setupIntro, style: AppText.bodyMuted),
                const SizedBox(height: 14),
                if (!store.databaseReady) ...[
                  InfoBanner(tone: BannerTone.danger, message: l.databaseNotReady),
                  const SizedBox(height: 14),
                ],
                _step(1, l.setupStepPermission, [
                  if (_smsAllowed)
                    InfoBanner(tone: BannerTone.success, message: l.setupAllowed)
                  else
                    AppButton(
                      label: l.setupAllow,
                      icon: AppIcons.smsRounded,
                      expand: true,
                      onPressed: () => _refresh(ask: true),
                    ),
                ]),
                _step(2, l.setupStepSim, [
                  for (final sim in _sims)
                    _option(
                      selected: _slot == sim.slot,
                      title: simName(context, sim.slot, sim.carrier),
                      subtitle: sim.number,
                      onTap: () => setState(() => _slot = sim.slot),
                    ),
                  if (_sims.isEmpty) ...[
                    Text(l.setupNoSimList, style: AppText.caption),
                    const SizedBox(height: 8),
                    AppButton(
                      label: l.loadSims,
                      icon: AppIcons.simCardRounded,
                      variant: AppButtonVariant.outline,
                      onPressed: () => _refresh(ask: true),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(l.setupSimHint, style: AppText.caption),
                ]),
                _step(3, l.setupStepNumber(store.senders.length, SenderNumber.maxPerAccount), [
                  for (final s in store.senders)
                    _option(
                      selected: _savedId == s.id,
                      title: Phone.format(s.number),
                      subtitle: [s.carrier, s.deviceName].where((x) => x.isNotEmpty).join(' · '),
                      onTap: () => setState(() => _savedId = s.id),
                      trailing: IconButton(
                        icon: const Icon(AppIcons.deleteOutlineRounded),
                        tooltip: l.confirmDelete,
                        onPressed: () => _delete(s),
                      ),
                    ),
                  if (store.canAddSender) ...[
                    if (store.senders.isNotEmpty)
                      _option(selected: typing, title: l.setupNewNumber, onTap: () => setState(() => _savedId = null)),
                    if (typing)
                      AppTextField(
                        label: l.setupNumberLabel,
                        controller: _number,
                        hint: '03XX-XXXXXXX',
                        icon: AppIcons.phoneIphoneRounded,
                        keyboardType: TextInputType.phone,
                        inputFormatters: [PkPhoneInputFormatter()],
                        onSubmitted: (_) => _finish(),
                      ),
                  ] else
                    Text(l.setupLimit(SenderNumber.maxPerAccount), style: AppText.caption),
                ]),
                if (_error != null) ...[
                  InfoBanner(tone: BannerTone.danger, message: _error!),
                  const SizedBox(height: 12),
                ],
                AppButton(
                  label: l.setupConnect,
                  icon: AppIcons.linkRounded,
                  size: AppButtonSize.lg,
                  expand: true,
                  loading: _busy,
                  onPressed: _smsAllowed
                      ? _finish
                      : () => AppToast.warning(l.failNoPermission, title: l.setupStepPermission),
                ),
                const SizedBox(height: 12),
                Text(l.keepPhoneOn, style: AppText.caption, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
