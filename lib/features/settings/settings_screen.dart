import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_animate/flutter_animate.dart';

import '../../core/theme/app_icons.dart';
import '../../app/shell/app_shell.dart';
import '../../core/layout/responsive.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_dialogs.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/badges.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/form_fields.dart';
import '../../data/app_store.dart';
import '../../data/remote/sms_channel.dart';
import '../../l10n/l10n.dart';
import '../gateway/gateway_setup.dart';
import '../../core/utils/phone.dart';

import 'package:go_router/go_router.dart';

import '../language/language_picker.dart';

/// Screen 11 — Settings. Every section has its own Save + toast.
/// Mobile: accordion. Desktop: two columns of section cards.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _open = 0;

  @override
  Widget build(BuildContext context) {
    final sections = <({String title, String subtitle, IconData icon, Color color, Widget body})>[
      (
        title: context.l10n.language,
        subtitle: context.l10n.languageSub,
        icon: AppIcons.languageRounded,
        color: AppColors.cyan,
        body: const LanguagePicker(),
      ),
      (
        title: context.l10n.secPackage,
        subtitle: context.l10n.secPackageSub,
        icon: AppIcons.smsRounded,
        color: AppColors.primary,
        body: const _LimitsSection(),
      ),
      (
        title: context.l10n.secSending,
        subtitle: context.l10n.secSendingSub,
        icon: AppIcons.sendRounded,
        color: AppColors.teal,
        body: const _SendingSection(),
      ),
      (
        title: context.l10n.account,
        subtitle: context.l10n.secAccountSub,
        icon: AppIcons.manageAccountsRounded,
        color: AppColors.violet,
        body: const _AccountSection(),
      ),
      if (!context.readStore.isLive)
        (
          title: context.l10n.secDemo,
          subtitle: context.l10n.secDemoSub,
          icon: AppIcons.storageRounded,
          color: AppColors.orange,
          body: const _DemoSection(),
        ),
    ];

    if (context.isMobile) {
      return PageScroll(
        children: [
          PageHeader(title: context.l10n.navSettings, subtitle: context.l10n.settingsSub),
          const SizedBox(height: 18),
          for (var i = 0; i < sections.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _Accordion(
                title: sections[i].title,
                subtitle: sections[i].subtitle,
                icon: sections[i].icon,
                color: sections[i].color,
                open: _open == i,
                onTap: () => setState(() => _open = _open == i ? -1 : i),
                child: sections[i].body,
              ),
            ).enterItem(context, i),
          const SizedBox(height: 8),
          const _AboutCard().enterItem(context, sections.length),
        ],
      );
    }

    Widget card(int i) => SectionCard(
      title: sections[i].title,
      subtitle: sections[i].subtitle,
      icon: sections[i].icon,
      iconColor: sections[i].color,
      child: sections[i].body,
    );

    return PageScroll(
      children: [
        PageHeader(title: context.l10n.navSettings, subtitle: context.l10n.settingsSubDesktop),
        const SizedBox(height: 24),
        SplitLayout(
          startFlex: 1,
          endFlex: 1,
          gap: 22,
          minWidth: 760,
          start: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              card(0).enter(context, index: 1),
              const SizedBox(height: 22),
              card(1).enter(context, index: 2),
              const SizedBox(height: 22),
              card(2).enter(context, index: 3),
            ],
          ),
          end: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              card(3).enter(context, index: 3),
              const SizedBox(height: 22),
              if (sections.length > 4) ...[card(4).enter(context, index: 4), const SizedBox(height: 22)],
              const _AboutCard().enter(context, index: 5),
            ],
          ),
        ),
      ],
    );
  }
}

class _Accordion extends StatelessWidget {
  const _Accordion({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.open,
    required this.onTap,
    required this.child,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final bool open;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: open ? color.withValues(alpha: .4) : AppColors.border),
        boxShadow: open ? AppShadows.lifted : AppShadows.card,
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  IconTile(icon: icon, color: color, size: 44, filled: open),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: AppText.h3),
                        const SizedBox(height: 2),
                        Text(subtitle, style: AppText.caption),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? .5 : 0,
                    duration: const Duration(milliseconds: 320),
                    curve: Motion.emphasized,
                    child: const Icon(AppIcons.expandMoreRounded, color: AppColors.textMuted),
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 380),
            sizeCurve: Motion.emphasized,
            firstCurve: Curves.easeOut,
            secondCurve: Curves.easeIn,
            crossFadeState: open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: Column(children: [const Divider(), const SizedBox(height: 16), child]),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────── A. Package / limit ───────────────────────────

class _LimitsSection extends StatefulWidget {
  const _LimitsSection();

  @override
  State<_LimitsSection> createState() => _LimitsSectionState();
}

class _LimitsSectionState extends State<_LimitsSection> {
  late int _limit = AppStore.instance.settings.dailyLimit;
  late final _package = TextEditingController(text: '${AppStore.instance.settings.packageRemaining}');
  bool _saving = false;

  @override
  void dispose() {
    _package.dispose();
    super.dispose();
  }

  int get _pkg => int.tryParse(_package.text) ?? 0;

  bool _dirty(AppStore s) => _limit != s.settings.dailyLimit || _pkg != s.settings.packageRemaining;

  Future<void> _save() async {
    setState(() => _saving = true);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    context.readStore.saveLimits(dailyLimit: _limit, packageRemaining: _pkg);
    setState(() => _saving = false);
    AppToast.success(context.l10n.limitsSavedMsg(_limit, _pkg), title: context.l10n.limitsSavedTitle);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldLabel(context.l10n.dailyLimit),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: NumberStepper(
            value: _limit,
            min: 10,
            max: 5000,
            step: 10,
            onChanged: (v) => setState(() => _limit = v),
          ),
        ),
        const SizedBox(height: 8),
        Text(context.l10n.dailyLimitHint, style: AppText.caption),
        const SizedBox(height: 18),
        AppTextField(
          label: context.l10n.packageRemaining,
          controller: _package,
          icon: AppIcons.smsOutlined,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          helperText: context.l10n.packageHelper,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 18),
        Align(
          alignment: context.isMobile ? Alignment.center : Alignment.centerRight,
          child: AppButton(
            label: context.l10n.save,
            icon: AppIcons.checkRounded,
            expand: context.isMobile,
            loading: _saving,
            onPressed: _dirty(store) ? _save : null,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────── B. Sending ───────────────────────────

class _SendingSection extends StatelessWidget {
  const _SendingSection();

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final l = context.l10n;
    final sender = store.activeSender;
    final test = store.settings.testMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBanner(icon: AppIcons.boltRounded, message: l.instantSending),
        const SizedBox(height: 14),
        // The simulated queue exists in demo mode only; live always sends.
        if (!store.isLive) ...[
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.testModeLabel(test ? l.on : l.off), style: AppText.bodyStrong),
              subtitle: Text(test ? l.testModeOnSub : l.testModeOffSub, style: AppText.caption),
              value: test,
              onChanged: store.saveTestMode,
            ),
          ),
          const SizedBox(height: 14),
        ],
        FieldLabel(l.senderTitle),
        const SizedBox(height: 6),
        Text(
          sender == null
              ? l.senderNotSet
              : '${Phone.format(sender.number)} · ${simName(context, sender.simSlot, sender.carrier)}',
          style: AppText.body,
        ),
        const SizedBox(height: 10),
        AppButton(
          label: SmsChannel.isSupported ? l.senderChange : l.openGateway,
          icon: AppIcons.simCardRounded,
          variant: AppButtonVariant.outline,
          expand: context.isMobile,
          onPressed: SmsChannel.isSupported ? () => showGatewaySetup(context) : () => context.go('/gateway'),
        ),
      ],
    );
  }
}

// ─────────────────────────── C. Account ───────────────────────────

class _AccountSection extends StatefulWidget {
  const _AccountSection();

  @override
  State<_AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends State<_AccountSection> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _show = false;
  bool _saving = false;
  String? _oldErr;
  String? _newErr;
  String? _confirmErr;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  int get _strength {
    final p = _new.text;
    var s = 0;
    if (p.length >= 8) s++;
    if (RegExp(r'[A-Z]').hasMatch(p) && RegExp(r'[a-z]').hasMatch(p)) s++;
    if (RegExp(r'\d').hasMatch(p)) s++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(p)) s++;
    return s;
  }

  Future<void> _save() async {
    setState(() {
      _oldErr = _old.text.isEmpty ? context.l10n.oldPasswordRequired : null;
      _newErr = _new.text.length < 6 ? context.l10n.min6 : null;
      _confirmErr = _confirm.text != _new.text ? context.l10n.passwordsMismatch : null;
    });
    if (_oldErr != null || _newErr != null || _confirmErr != null) return;
    setState(() => _saving = true);
    final ok = await context.readStore.changePassword(_old.text, _new.text);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      setState(() => _oldErr = context.l10n.oldPasswordWrong);
      AppToast.error(context.l10n.oldPasswordWrong, title: context.l10n.passwordNotChanged);
      return;
    }
    _old.clear();
    _new.clear();
    _confirm.clear();
    AppToast.success(context.l10n.loginWithNew, title: context.l10n.passwordChanged);
  }

  @override
  Widget build(BuildContext context) {
    final strength = _strength;
    final colors = [AppColors.danger, AppColors.danger, AppColors.warning, AppColors.success, AppColors.success];
    final labels = context.l10n.passwordStrengths;
    final eye = IconButton(
      tooltip: _show ? context.l10n.hide : context.l10n.show,
      onPressed: () => setState(() => _show = !_show),
      icon: Icon(_show ? AppIcons.visibilityOffOutlined : AppIcons.visibilityOutlined),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            InitialsAvatar(name: context.store.displayName, size: 44, color: AppColors.violet),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.store.displayName, style: AppText.bodyStrong),
                  Text(context.l10n.usernameLine, style: AppText.caption),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        const _NameForm(),
        const SizedBox(height: 18),
        const Divider(),
        const SizedBox(height: 18),
        AppTextField(
          label: context.l10n.oldPassword,
          controller: _old,
          obscure: !_show,
          icon: AppIcons.lockOutlineRounded,
          errorText: _oldErr,
          suffix: eye,
          onChanged: (_) => setState(() => _oldErr = null),
        ),
        const SizedBox(height: 14),
        AppTextField(
          label: context.l10n.newPassword,
          controller: _new,
          obscure: !_show,
          icon: AppIcons.lockResetRounded,
          errorText: _newErr,
          onChanged: (_) => setState(() => _newErr = null),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 250),
          child: _new.text.isEmpty
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Row(
                    children: [
                      for (var i = 0; i < 4; i++)
                        Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            height: 5,
                            margin: const EdgeInsets.only(right: 4),
                            decoration: BoxDecoration(
                              color: i < strength ? colors[strength] : AppColors.border,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      Text(
                        labels[strength],
                        style: AppText.caption.copyWith(color: colors[strength], fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 14),
        AppTextField(
          label: context.l10n.newPasswordAgain,
          controller: _confirm,
          obscure: !_show,
          icon: AppIcons.lockRounded,
          errorText: _confirmErr,
          onChanged: (_) => setState(() => _confirmErr = null),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 18),
        Align(
          alignment: context.isMobile ? Alignment.center : Alignment.centerRight,
          child: AppButton(
            label: context.l10n.changePassword,
            icon: AppIcons.keyRounded,
            expand: context.isMobile,
            loading: _saving,
            onPressed: _old.text.isEmpty && _new.text.isEmpty ? null : _save,
          ),
        ),
      ],
    );
  }
}

/// The name shown on Home and in the account menu.
class _NameForm extends StatefulWidget {
  const _NameForm();

  @override
  State<_NameForm> createState() => _NameFormState();
}

class _NameFormState extends State<_NameForm> {
  late final _name = TextEditingController(text: AppStore.instance.displayName);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final l = context.l10n;
    final name = _name.text.trim();
    if (name.isEmpty || name.length > AppStore.maxNameLength) {
      setState(() => _error = l.nameInvalid(AppStore.maxNameLength));
      return;
    }
    if (name == context.readStore.displayName || _saving) return;
    setState(() => _saving = true);
    final ok = await context.readStore.updateDisplayName(name);
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) {
      _name.text = name;
      FocusScope.of(context).unfocus();
      AppToast.success(context.l10n.nameSaved(name), title: context.l10n.displayName);
    } else {
      AppToast.error(context.l10n.nameNotSaved, title: context.l10n.displayName);
    }
  }

  @override
  Widget build(BuildContext context) {
    final unchanged = _name.text.trim() == context.store.displayName;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTextField(
          label: context.l10n.displayName,
          controller: _name,
          icon: AppIcons.personOutlineRounded,
          errorText: _error,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 12),
        Align(
          alignment: context.isMobile ? Alignment.center : Alignment.centerRight,
          child: AppButton(
            label: context.l10n.saveName,
            icon: AppIcons.checkRounded,
            expand: context.isMobile,
            loading: _saving,
            onPressed: unchanged ? null : _save,
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────── D. Demo data ───────────────────────────

class _DemoSection extends StatelessWidget {
  const _DemoSection();

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InfoBanner(tone: BannerTone.info, message: context.l10n.demoInfo),
        const SizedBox(height: 14),
        Text(
          context.l10n.demoCounts('${store.totalNumbers}', '${store.groups.length}', '${store.campaigns.length}'),
          style: AppText.caption,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            AppButton(
              label: context.l10n.loadSample,
              icon: AppIcons.refreshRounded,
              variant: AppButtonVariant.soft,
              onPressed: () {
                store.loadSample();
                AppToast.success(context.l10n.sampleLoadedMsg, title: context.l10n.sampleData);
              },
            ),
            AppButton(
              label: context.l10n.clearAll,
              icon: AppIcons.deleteSweepOutlined,
              variant: AppButtonVariant.dangerOutline,
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: context.l10n.clearAllTitle,
                  message: context.l10n.clearAllMsg,
                  confirmLabel: context.l10n.clearAllConfirm,
                  icon: AppIcons.deleteSweepOutlined,
                );
                if (!ok || !context.mounted) return;
                store.clearAll();
                AppToast.warning(context.l10n.clearedMsg, title: context.l10n.dataCleared);
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _AboutCard extends StatelessWidget {
  const _AboutCard();

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Row(
        children: [
          const LogoMark(size: 46),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${AppInfo.name} ${AppInfo.product}', style: AppText.h3),
                Text(context.l10n.versionLine(AppInfo.version), style: AppText.caption),
                const SizedBox(height: 6),
                context.readStore.isLive
                    ? Pill(label: context.l10n.modeLive, color: AppColors.success, dot: true, pulse: true)
                    : Pill(label: context.l10n.modeDemo, color: AppColors.warningDark, icon: AppIcons.scienceOutlined),
              ],
            ),
          ),
          AppButton(
            label: context.l10n.logout,
            icon: AppIcons.logoutRounded,
            variant: AppButtonVariant.dangerOutline,
            size: AppButtonSize.sm,
            onPressed: () => confirmLogout(context),
          ),
        ],
      ),
    ).animate().fadeIn();
  }
}
