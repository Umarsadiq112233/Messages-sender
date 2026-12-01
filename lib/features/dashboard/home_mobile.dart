import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_icons.dart';
import '../../core/motion/motion.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/phone.dart';
import '../../core/widgets/brand.dart';
import '../../data/app_store.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';

const _blue = Color(0xFF2953CE);
const _ink = Color(0xFF1F2740);
const _muted = Color(0xFF7A8398);
const _line = Color(0xFFEAEDF4);
const _bg = Color(0xFFF5F7FB);
const _tint = Color(0xFFEDF3FD);
const _track = Color(0xFFE9EDF7);
const _green = Color(0xFF3B7F55);
const _greenSoft = Color(0xFFE9F6EE);
const _red = Color(0xFFC2504A);
const _redSoft = Color(0xFFFBEFEE);
const _amber = Color(0xFFA87A32);
const _amberSoft = Color(0xFFFDF5E2);

/// Left to right, so the status-bar strip and the header join without a seam.
const _headerGradient = LinearGradient(
  colors: [Color(0xFF2A51C4), Color(0xFF2E5AD0), Color(0xFF4474E0)],
  stops: [0, .55, 1],
);

const _shadow = [BoxShadow(color: Color(0x0D1F2740), blurRadius: 16, offset: Offset(0, 6))];

/// Mobile Home screen: greeting header, today's usage card, gateway card,
/// quick actions and recent activity.
class HomeMobile extends StatelessWidget {
  const HomeMobile({super.key});

  /// Newest campaigns shown under "Recent Activity".
  static const _recentCount = 6;

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final online = store.gatewayOnline;
    final now = DateTime.now();

    // Counted in SMS units, the same unit as the daily limit.
    final sent = store.todaySentSms;
    final remaining = store.todayRemaining; // null = no limit set
    final limit = store.settings.dailyLimit;
    final used = remaining == null ? 0.0 : (sent / limit).clamp(0.0, 1.0);
    final failed = store.allLogs
        .where((l) => l.status == DeliveryStatus.failed && l.time != null && l.time!.isSameDay(now))
        .length;
    // Messages still waiting to be sent.
    final pending = store.campaigns.where((c) => c.isActive).fold(0, (n, c) => n + c.pending);
    final gateway = store.gateway;
    // The SIM slot of the number the gateway sends from, when it is known.
    final slot =
        (store.activeSender?.number == gateway.simNumber ? store.activeSender : null)?.simSlot ??
        store.senders.where((x) => x.number == gateway.simNumber).firstOrNull?.simSlot ??
        -1;
    final recent = store.campaigns.where((c) => c.logs.isNotEmpty).take(_recentCount).toList();
    final top = MediaQuery.paddingOf(context).top;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: ColoredBox(
        color: _bg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Stays blue behind the status bar while the page scrolls.
            Container(
              height: top,
              decoration: const BoxDecoration(gradient: _headerGradient),
            ),
            Expanded(
              child: RefreshIndicator(
                color: _blue,
                onRefresh: store.refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  // Room for the raised Send button of the bottom bar.
                  padding: const EdgeInsets.only(bottom: 32),
                  children: [
                    _Header(online: online, name: store.displayName, date: Fmt.headerDate(now)),
                    // The card sits slightly over the blue header.
                    Transform.translate(
                      offset: const Offset(0, -12),
                      child: _TodayCard(
                        sent: sent,
                        pending: pending,
                        failed: failed,
                        used: used,
                        limitReached: remaining == 0,
                      ).enter(context, index: 1),
                    ),
                    if (!online) const _OfflineBanner(),
                    _GatewayCard(gateway: gateway, simSlot: slot).enter(context, index: 2),
                    if (store.offline || store.pendingUploads > 0)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                        child: Text(
                          store.pendingUploads > 0
                              ? context.l10n.pendingUploads(store.pendingUploads)
                              : context.l10n.offlineData,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: _amber, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    const _QuickActions().enter(context, index: 3),
                    if (recent.isEmpty)
                      const _EmptyActivity().enter(context, index: 4)
                    else ...[
                      const _RecentHeader(),
                      _Card(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Column(
                          children: [
                            for (var i = 0; i < recent.length; i++)
                              _ActivityRow(campaign: recent[i], divider: i < recent.length - 1).enterItem(context, i),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// White rounded card with a hairline border and a soft shadow.
class _Card extends StatelessWidget {
  const _Card({required this.child, this.padding = const EdgeInsets.all(12), this.onTap});
  final Widget child;
  final EdgeInsets padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: _shadow),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: _line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: padding, child: child),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.online, required this.name, required this.date});
  final bool online;
  final String name;
  final String date;

  @override
  Widget build(BuildContext context) {
    final status = online ? context.l10n.homeGatewayConnected : context.l10n.gatewayOffline;
    final dot = online ? const Color(0xFF7EE2A0) : const Color(0xFFFF9C96);
    final soft = Colors.white.withValues(alpha: .82);
    return Container(
      decoration: const BoxDecoration(
        gradient: _headerGradient,
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(17, 16, 14, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(AppIcons.sendOutlined, color: Colors.white, size: 28),
              const SizedBox(width: 10),
              const Text(
                AppInfo.name,
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -.5),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Material(
                    color: Colors.white.withValues(alpha: .10),
                    shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .26))),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => context.go('/gateway'),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 7, 11, 7),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 13,
                              height: 13,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(color: dot.withValues(alpha: .25), shape: BoxShape.circle),
                              child: DecoratedBox(
                                decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                status,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 26),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${context.l10n.homeHi(name)} 👋',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 21,
                        height: 1.25,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.4,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(context.l10n.homeOverview, style: TextStyle(color: soft, fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                date,
                style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Today at a glance: sent, still in the queue, failed, and the share of
/// the daily limit used.
class _TodayCard extends StatelessWidget {
  const _TodayCard({
    required this.sent,
    required this.pending,
    required this.failed,
    required this.used,
    required this.limitReached,
  });
  final int sent;
  final int pending;
  final int failed;
  final double used;
  final bool limitReached;

  Widget _column(IconData icon, Color color, Color soft, String label, int value, String caption) => Expanded(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: soft, borderRadius: BorderRadius.circular(9)),
              child: Icon(icon, color: color, size: 16),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _muted, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            Fmt.number(value),
            style: const TextStyle(
              color: _ink,
              fontSize: 26,
              height: 1.15,
              fontWeight: FontWeight.w800,
              letterSpacing: -.8,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          caption,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: _muted, fontSize: 11),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final accent = limitReached ? _amber : _blue;
    const separator = Padding(
      padding: EdgeInsets.symmetric(horizontal: 10),
      child: SizedBox(height: 88, child: VerticalDivider(width: 1, thickness: 1, color: _line)),
    );
    return _Card(
      padding: const EdgeInsets.all(13),
      onTap: () => context.go('/reports'),
      child: Column(
        children: [
          Row(
            children: [
              _column(AppIcons.sendRounded, _blue, _tint, l.statusSent, sent, l.today),
              separator,
              _column(AppIcons.scheduleRounded, _amber, _amberSoft, l.statusPending, pending, l.homeInQueue),
              separator,
              _column(AppIcons.closeRounded, _red, _redSoft, l.statusFailed, failed, l.today),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 13),
            child: Divider(height: 1, thickness: 1, color: _line),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  l.homeProgress,
                  style: const TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  limitReached ? l.homeLimitReached : l.homeCompleted((used * 100).floor()),
                  textAlign: TextAlign.end,
                  style: TextStyle(color: accent, fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              // Even 0–1% shows a dot at the start of the bar.
              value: used < .018 ? .018 : used,
              minHeight: 5,
              color: used == 0 ? _track : accent,
              backgroundColor: _track,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ],
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: _amberSoft,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFF7C566)),
      ),
      child: Row(
        children: [
          const Icon(AppIcons.warningRounded, color: Color(0xFFE08600), size: 28),
          const SizedBox(width: 10),
          // Shrinks rather than breaking the two written lines.
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                context.l10n.homeOfflineBanner,
                style: const TextStyle(color: _ink, fontSize: 12.5, height: 1.35, fontWeight: FontWeight.w600),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            onPressed: () => context.go('/gateway'),
            style: FilledButton.styleFrom(
              backgroundColor: _blue,
              foregroundColor: Colors.white,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              shape: const StadiumBorder(),
            ),
            child: Text(
              context.l10n.homeOpenGateway,
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// The sending phone: SIM and operator, number, battery and last heartbeat.
class _GatewayCard extends StatelessWidget {
  const _GatewayCard({required this.gateway, required this.simSlot});
  final GatewayInfo gateway;

  /// 0 / 1 = SIM 1 / SIM 2; -1 = unknown or the phone's default.
  final int simSlot;

  @override
  Widget build(BuildContext context) {
    final sim = simSlot < 0 ? 'SIM' : context.l10n.simSlot(simSlot + 1);
    final operator = gateway.operator.trim();
    final number = gateway.simNumber.isEmpty ? context.l10n.senderNotSet : Phone.format(gateway.simNumber);
    final seen = gateway.lastSeen;
    // Epoch = no gateway phone has ever reported.
    final time = seen.year < 2000 ? '—' : (seen.isSameDay(DateTime.now()) ? Fmt.time(seen) : Fmt.dateShort(seen));
    final battery = gateway.charging || gateway.battery > 50 ? _green : (gateway.battery > 10 ? _amber : _red);

    return _Card(
      onTap: () => context.go('/gateway'),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: _tint, borderRadius: BorderRadius.circular(13)),
            child: const Icon(AppIcons.simCardOutlined, color: _blue, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  operator.isEmpty ? sim : '$sim · $operator',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _ink, fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  number,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 12.5),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    gateway.charging ? AppIcons.batteryChargingFullRounded : AppIcons.battery5BarRounded,
                    size: 14,
                    color: battery,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    '${gateway.battery}%',
                    style: TextStyle(color: battery, fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(context.l10n.homeLastActive(time), style: const TextStyle(color: _muted, fontSize: 11.5)),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -.3),
  );
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    Widget tile(IconData icon, String label, String path, {bool primary = false}) => Expanded(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: primary ? const [BoxShadow(color: Color(0x332953CE), blurRadius: 14, offset: Offset(0, 6))] : null,
        ),
        child: Material(
          color: primary ? _blue : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: primary ? _blue : _line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => context.go(path),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(3, 13, 3, 12),
              child: Column(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: primary ? Colors.white.withValues(alpha: .16) : _tint,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 19, color: primary ? Colors.white : _blue),
                  ),
                  const SizedBox(height: 11),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      label,
                      maxLines: 1,
                      style: TextStyle(color: primary ? Colors.white : _ink, fontSize: 12, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 18, 14, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionTitle(l.homeQuickActions),
          const SizedBox(height: 12),
          Row(
            children: [
              tile(AppIcons.sendRounded, l.navSend, '/send', primary: true),
              const SizedBox(width: 8),
              tile(AppIcons.contactsOutlined, l.homeContacts, '/numbers'),
              const SizedBox(width: 8),
              tile(AppIcons.groupsOutlined, l.navGroups, '/groups'),
              const SizedBox(width: 8),
              tile(AppIcons.trackChangesOutlined, l.homeQueue, '/queue'),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecentHeader extends StatelessWidget {
  const _RecentHeader();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 4, 2),
      child: Row(
        children: [
          Expanded(child: _SectionTitle(context.l10n.homeRecent)),
          TextButton(
            onPressed: () => context.go('/reports'),
            style: TextButton.styleFrom(foregroundColor: _blue),
            child: Row(
              children: [
                Text(context.l10n.homeSeeAll, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                const SizedBox(width: 4),
                const Icon(AppIcons.arrowForwardRounded, size: 16),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One campaign: who it went to, the message, its overall status and time.
class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.campaign, required this.divider});
  final Campaign campaign;
  final bool divider;

  /// Anything still waiting wins; a mostly failed batch reads as failed.
  DeliveryStatus get _status {
    final c = campaign;
    if (c.pending > 0) return DeliveryStatus.pending;
    if (c.failed > c.sent && c.failed >= c.unconfirmed) return DeliveryStatus.failed;
    if (c.unconfirmed > 0) return DeliveryStatus.unconfirmed;
    return DeliveryStatus.sent;
  }

  @override
  Widget build(BuildContext context) {
    final c = campaign;
    final single = c.total == 1;
    final first = c.logs.first;
    final name = single
        ? (first.name.isEmpty ? Phone.format(first.phone) : first.name)
        : (c.audience.kind == AudienceKind.group ? c.audience.name ?? '' : context.l10n.audience(c.audience));
    final time = c.finishedAt ?? c.createdAt;
    final status = _status;
    final (bg, fg) = switch (status) {
      DeliveryStatus.sent => (_greenSoft, _green),
      DeliveryStatus.failed => (_redSoft, _red),
      DeliveryStatus.unconfirmed => (_amberSoft, _amber),
      _ => (_tint, _blue),
    };
    return InkWell(
      onTap: () => context.go('/reports?campaign=${c.id}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            border: divider ? const Border(bottom: BorderSide(color: _line)) : null,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: _tint, borderRadius: BorderRadius.circular(12)),
                child: Icon(single ? AppIcons.personRounded : AppIcons.groupsRounded, color: _blue, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _ink, fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      c.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _muted, fontSize: 12.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                constraints: const BoxConstraints(maxWidth: 92),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
                child: Text(
                  context.l10n.deliveryStatus(status),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: fg, fontSize: 11, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 50),
                child: Text(
                  time.isSameDay(DateTime.now()) ? Fmt.time(time) : Fmt.dateShort(time),
                  textAlign: TextAlign.end,
                  style: const TextStyle(color: _muted, fontSize: 11),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyActivity extends StatelessWidget {
  const _EmptyActivity();

  static const _art =
      '<svg viewBox="0 0 150 96" xmlns="http://www.w3.org/2000/svg">'
      '<path d="M18 52c-8 22 20 30 42 24M104 66c14 14 34 8 30-6" fill="none" stroke="#FFC861" stroke-width="2" '
      'stroke-dasharray="4 5" stroke-linecap="round"/>'
      '<rect x="40" y="14" width="64" height="68" rx="8" fill="#D6E4FF"/>'
      '<path d="M53 32h36M53 45h36M53 58h20" stroke="#7FA6F5" stroke-width="5" stroke-linecap="round"/>'
      '<path d="M130 28 84 48l17 8 5 18z" fill="#0B55D9"/>'
      '<path d="M101 56l29-28-24 46z" fill="#0846BF"/>'
      '</svg>';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: _Card(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
        child: Column(
          children: [
            SvgPicture.string(_art, width: 150, height: 96, excludeFromSemantics: true),
            const SizedBox(height: 10),
            Text(
              context.l10n.homeEmptyTitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.homeEmptyMsg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _muted, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () => context.go('/send'),
              style: FilledButton.styleFrom(
                backgroundColor: _blue,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(46),
                shape: const StadiumBorder(),
              ),
              child: Text(context.l10n.navSend, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }
}
