part of 'reports_screen.dart';

const _blue = Color(0xFF0B55D9);
const _ink = Color(0xFF0B1743);
const _line = Color(0xFFDDE3F0);
const _soft = Color(0xFFF3F6FD);

const _headerGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [Color(0xFF0D5BE3), Color(0xFF0846BF)],
);

TextDirection _dir(String text) => RegExp(r'[؀-ۿ]').hasMatch(text) ? TextDirection.rtl : TextDirection.ltr;

// ─────────────────────────────── Shared ───────────────────────────────

class _ExportButton extends StatelessWidget {
  const _ExportButton({required this.onPressed, required this.loading, this.onDark = false});
  final VoidCallback onPressed;
  final bool loading;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    return FilledButton.icon(
      onPressed: loading ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: onDark ? const Color(0xFF1A66E8) : _blue,
        disabledBackgroundColor: onDark ? const Color(0xFF1A66E8) : _blue,
        foregroundColor: Colors.white,
        disabledForegroundColor: Colors.white70,
        minimumSize: const Size(0, 42),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          fontFamily: 'Inter',
          fontFamilyFallback: AppText.fontFallback,
        ),
      ),
      icon: loading
          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
          : const Icon(AppIcons.fileDownloadOutlined, size: 20),
      label: Text(context.l10n.rptExportCsv),
    );
  }
}

class _BlueButton extends StatelessWidget {
  const _BlueButton({required this.label, required this.onPressed, this.icon});
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: _blue,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[Icon(icon, size: 21), const SizedBox(width: 8)],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.status);
  final DeliveryStatus status;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      DeliveryStatus.sent => (const Color(0xFFCFF3DC), const Color(0xFF0B7A3B)),
      DeliveryStatus.failed => (const Color(0xFFFFDADD), const Color(0xFFC8101E)),
      DeliveryStatus.unconfirmed => (const Color(0xFFFFE6B8), const Color(0xFF8F5200)),
      _ => (AppColors.pendingSoft, AppColors.pending),
    };
    return Container(
      constraints: const BoxConstraints(minWidth: 56),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Text(
        context.l10n.deliveryStatus(status),
        textAlign: TextAlign.center,
        maxLines: 1,
        style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _NoResults extends StatelessWidget {
  const _NoResults({required this.onClear});
  final VoidCallback onClear;

  static const _art =
      '<svg viewBox="0 0 140 110" xmlns="http://www.w3.org/2000/svg">'
      '<rect x="30" y="8" width="66" height="86" rx="8" fill="#D6E4FF"/>'
      '<path d="M43 28h38M43 42h40M43 56h22" stroke="#7FA6F5" stroke-width="6" stroke-linecap="round"/>'
      '<circle cx="88" cy="66" r="20" fill="#EEF4FF" stroke="#0B55D9" stroke-width="7"/>'
      '<path d="M103 82l17 17" stroke="#0B55D9" stroke-width="9" stroke-linecap="round"/>'
      '<path d="M10 40l11 5M8 58h12M14 76l9-6" stroke="#FFC53D" stroke-width="4" stroke-linecap="round"/>'
      '<circle cx="116" cy="22" r="4" fill="#B8CEFF"/>'
      '</svg>';

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
      child: Column(
        children: [
          SvgPicture.string(_art, width: 150, height: 118, excludeFromSemantics: true),
          const SizedBox(height: 18),
          Text(
            context.l10n.rptNoResults,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _ink, fontSize: 20, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            context.l10n.rptNoResultsMsg,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF3D4766), fontSize: 15, height: 1.45),
          ),
          const SizedBox(height: 28),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: OutlinedButton(
              onPressed: onClear,
              style: OutlinedButton.styleFrom(
                foregroundColor: _blue,
                side: const BorderSide(color: _blue, width: 1.4),
                minimumSize: const Size.fromHeight(48),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: Text(
                context.l10n.rptClearFilters,
                style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────── Mobile ───────────────────────────────

/// "Reports" + range summary. Tapping it opens the filters.
class _Heading extends StatelessWidget {
  const _Heading({required this.subtitle, required this.color, required this.onTap});
  final String subtitle;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      hint: context.l10n.filters,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.navReports,
                    style: TextStyle(color: color, fontSize: 28, fontWeight: FontWeight.w800, height: 1.15),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(color: color.withValues(alpha: .9), fontSize: 14)),
                ],
              ),
            ),
            Icon(AppIcons.tuneRounded, color: color.withValues(alpha: .9), size: 22),
          ],
        ),
      ),
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.rows, required this.status, required this.onSelect});
  final List<DeliveryLog> rows;
  final _Status status;
  final ValueChanged<_Status> onSelect;

  @override
  Widget build(BuildContext context) {
    int count(DeliveryStatus s) => rows.where((l) => l.status == s).length;
    Widget card(_Status s, String label, int value, IconData icon, Color color, Color bg) {
      final selected = status == s && s != _Status.all;
      final labelColor = s == _Status.all ? _ink : color;
      return Expanded(
        child: Semantics(
          button: true,
          selected: status == s,
          child: GestureDetector(
            // Tapping the active card again shows everything.
            onTap: () => onSelect(status == s ? _Status.all : s),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              height: 62,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: selected ? color : color.withValues(alpha: .14), width: selected ? 1.6 : 1),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: s == _Status.all ? const Color(0xFFE3ECFF) : color,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, size: 21, color: s == _Status.all ? _blue : Colors.white),
                    ),
                    const SizedBox(width: 9),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          style: TextStyle(color: labelColor, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          Fmt.number(value),
                          style: const TextStyle(color: _ink, fontSize: 18, fontWeight: FontWeight.w800, height: 1.15),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        card(_Status.all, context.l10n.total, rows.length, AppIcons.barChartRounded, _blue, Colors.white),
        const SizedBox(width: 8),
        card(
          _Status.sent,
          context.l10n.statusSent,
          count(DeliveryStatus.sent),
          AppIcons.checkRounded,
          const Color(0xFF0E9F4F),
          const Color(0xFFF0FBF4),
        ),
        const SizedBox(width: 8),
        card(
          _Status.failed,
          context.l10n.statusFailed,
          count(DeliveryStatus.failed),
          AppIcons.closeRounded,
          const Color(0xFFDC1F2E),
          const Color(0xFFFFF1F2),
        ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title, required this.action, required this.onAction});
  final String title;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 6, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(color: _ink, fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(foregroundColor: _blue),
            child: Row(
              children: [
                Text(action, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                const Icon(AppIcons.chevronRightRounded, size: 20),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CampaignStrip extends StatelessWidget {
  const _CampaignStrip({required this.campaigns, required this.failedOnly, required this.onSelect});
  final List<Campaign> campaigns;
  final bool failedOnly;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          for (var i = 0; i < campaigns.length; i++) ...[
            if (i > 0) const SizedBox(width: 10),
            SizedBox(
              width: 216,
              child: _CampaignCard(
                campaign: campaigns[i],
                // The latest campaign is highlighted.
                highlighted: i == 0,
                barColor: failedOnly ? _blue : null,
                onTap: () => onSelect(campaigns[i].id),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CampaignCard extends StatelessWidget {
  const _CampaignCard({required this.campaign, required this.onTap, this.highlighted = false, this.barColor});
  final Campaign campaign;
  final VoidCallback onTap;
  final bool highlighted;
  final Color? barColor;

  @override
  Widget build(BuildContext context) {
    final c = campaign;
    final rate = c.total == 0 ? 0.0 : c.sent / c.total;
    final bar = barColor ?? (c.failed > 0 && !highlighted ? const Color(0xFFF7B52C) : const Color(0xFF22A862));
    return Material(
      color: highlighted ? const Color(0xFFEAF1FF) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: highlighted ? const Color(0xFF9DBBF5) : _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Icon(AppIcons.calendarMonthOutlined, size: 22, color: _ink),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          Fmt.dateTime(c.createdAt),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: highlighted ? _blue : _ink,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: _dir(c.title),
                          style: const TextStyle(color: _ink, fontSize: 13, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: barColor != null && c.total > 0 ? c.done / c.total : rate,
                  minHeight: 6,
                  color: bar,
                  backgroundColor: const Color(0xFFD9DFEC),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                context.l10n.sentFailed(c.sent, c.failed),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _ink, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CampaignPanel extends StatelessWidget {
  const _CampaignPanel({
    required this.campaign,
    required this.onClose,
    required this.onRetry,
    this.margin = const EdgeInsets.only(top: 10),
  });
  final Campaign campaign;
  final VoidCallback onClose;
  final VoidCallback? onRetry;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final c = campaign;
    Widget stat(String label, int value, Color color, Color bg) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: color.withValues(alpha: .16)),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(color: color, fontSize: 13, fontWeight: FontWeight.w700),
            ),
            Text(
              Fmt.number(value),
              style: TextStyle(color: color == _blue ? _ink : color, fontSize: 19, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
    Widget meta(IconData icon, String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: _ink),
        const SizedBox(width: 6),
        Flexible(
          child: Text(text, style: const TextStyle(color: _ink, fontSize: 12.5)),
        ),
      ],
    );

    return Container(
      margin: margin,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20), bottom: Radius.circular(14)),
        boxShadow: [BoxShadow(color: Color(0x1A0B1743), blurRadius: 18, offset: Offset(0, 2))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(4)),
            ),
          ),
          const SizedBox(height: 6),
          _SheetHeader(icon: AppIcons.campaignRounded, title: context.l10n.rptCampaignDetail, onClose: onClose),
          const SizedBox(height: 4),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              meta(AppIcons.peopleOutlineRounded, context.l10n.rptAudience(Fmt.number(c.total))),
              meta(AppIcons.calendarTodayOutlined, Fmt.dateTime(c.createdAt)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(12)),
            child: Text(
              c.message,
              textAlign: TextAlign.center,
              textDirection: _dir(c.message),
              style: const TextStyle(color: _ink, fontSize: 14.5, height: 1.6),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              stat(context.l10n.total, c.total, _blue, Colors.white),
              const SizedBox(width: 10),
              stat(context.l10n.statusSent, c.sent, const Color(0xFF0B7A3B), const Color(0xFFF0FBF4)),
              const SizedBox(width: 10),
              stat(context.l10n.statusFailed, c.failed, const Color(0xFFC8101E), const Color(0xFFFFF1F2)),
            ],
          ),
          const SizedBox(height: 14),
          _BlueButton(label: context.l10n.rptRetryFailed, icon: AppIcons.syncRounded, onPressed: onRetry),
        ],
      ),
    );
  }
}

class _FailedBand extends StatelessWidget {
  const _FailedBand();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFFFE9EB),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Text(
        context.l10n.rptFailedDeliveries,
        style: const TextStyle(color: Color(0xFFC8101E), fontSize: 15.5, fontWeight: FontWeight.w800),
      ),
    );
  }
}

/// The sender stamp of a log as one line — "device · SIM n · number",
/// with "—" for any part the gateway did not stamp. Empty when the log
/// carries no stamp at all (sent before the stamp existed, or not sent
/// by a gateway), so unstamped rows keep their old look.
String _senderLine(BuildContext context, DeliveryLog l) {
  if (l.gatewayDevice == null && l.simSlot == null && l.senderNumber == null) return '';
  final sim = l.simSlot == null
      ? '—'
      : (l.simSlot! < 0 ? context.l10n.simPhoneDefault : context.l10n.simSlot(l.simSlot! + 1));
  return '${l.gatewayDevice ?? '—'} · $sim · ${l.senderNumber ?? '—'}';
}

class _LogTile extends StatelessWidget {
  const _LogTile({
    super.key,
    required this.log,
    required this.message,
    required this.showNumber,
    required this.showReason,
    required this.divider,
  });
  final DeliveryLog log;
  final String message;
  final bool showNumber;
  final bool showReason;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final l = log;
    final reason = showReason && l.reason != null ? context.l10n.failReason(l.reason!) : null;
    final third = showReason ? reason : message;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          border: divider ? const Border(bottom: BorderSide(color: Color(0xFFE9EDF5))) : null,
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(color: Color(0xFFE3ECFF), shape: BoxShape.circle),
              child: const Icon(AppIcons.personRounded, color: _blue, size: 23),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _ink, fontSize: 14.5, fontWeight: FontWeight.w700),
                  ),
                  if (showNumber) Text(Phone.format(l.phone), style: const TextStyle(color: _ink, fontSize: 13.5)),
                  if (third != null && third.isNotEmpty)
                    Text(
                      third,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: _dir(third),
                      style: TextStyle(
                        color: showReason ? const Color(0xFFC8101E) : const Color(0xFF3D4766),
                        fontSize: 13,
                      ),
                    ),
                  if (_senderLine(context, l).isNotEmpty)
                    Text(
                      '${context.l10n.senderLabel}: ${_senderLine(context, l)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.textMuted, fontSize: 12.5),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(Fmt.time(l.time!), style: const TextStyle(color: _ink, fontSize: 12.5)),
                // Older messages also show their day.
                if (!l.time!.isSameDay(DateTime.now()))
                  Text(Fmt.dateShort(l.time!), style: const TextStyle(color: AppColors.textMuted, fontSize: 12)),
              ],
            ),
            const SizedBox(width: 10),
            _Badge(l.status),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────────── Bottom sheets ─────────────────────────────

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.icon, required this.title, this.onClose});
  final IconData icon;
  final String title;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, color: _blue, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(color: _ink, fontSize: 18, fontWeight: FontWeight.w800),
          ),
        ),
        IconButton(
          icon: const Icon(AppIcons.closeRounded),
          color: _ink,
          tooltip: context.l10n.close,
          onPressed: onClose ?? () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _SheetLabel extends StatelessWidget {
  const _SheetLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: const TextStyle(color: _ink, fontSize: 15.5, fontWeight: FontWeight.w800),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.selected, required this.onTap, this.minWidth = 0});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? _blue : Colors.white,
        shape: StadiumBorder(side: BorderSide(color: selected ? _blue : _line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: minWidth),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(color: selected ? Colors.white : _ink, fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────── Tablet / desktop ───────────────────────────

class _PillMenu<T> extends StatelessWidget {
  const _PillMenu({
    required this.label,
    required this.tooltip,
    required this.items,
    required this.onSelected,
    this.enabled = true,
  });
  final String label;
  final String tooltip;
  final List<(T, String)> items;
  final ValueChanged<T> onSelected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      enabled: enabled,
      tooltip: tooltip,
      offset: const Offset(0, 50),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final (value, text) in items) PopupMenuItem<T>(value: value, height: 44, child: Text(text)),
      ],
      child: Container(
        height: 44,
        constraints: const BoxConstraints(minWidth: 150, maxWidth: 340),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: enabled ? Colors.white : _soft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _ink, fontSize: 14.5, fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: 12),
            const Icon(AppIcons.keyboardArrowDownRounded, color: _ink, size: 22),
          ],
        ),
      ),
    );
  }
}

class _Segments extends StatelessWidget {
  const _Segments({required this.items, required this.value, required this.onChanged});
  final List<(_Status, String)> items;
  final _Status value;
  final ValueChanged<_Status> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _line),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (s, label) in items)
            _Choice(label: label, selected: value == s, minWidth: 80, onTap: () => onChanged(s)),
        ],
      ),
    );
  }
}

class _ReportTable extends StatelessWidget {
  const _ReportTable({required this.rows, required this.messageOf, required this.onMessage});
  final List<DeliveryLog> rows;
  final String Function(DeliveryLog) messageOf;
  final ValueChanged<DeliveryLog> onMessage;

  /// Narrower windows scroll the table sideways.
  static const _minWidth = 920.0;

  Widget _cell(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
    child: Align(alignment: AlignmentDirectional.centerStart, child: child),
  );

  Widget _text(String text, {Color color = _ink, FontWeight? weight, TextDirection? direction}) => Text(
    text,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    textDirection: direction,
    style: TextStyle(color: color, fontSize: 14.5, fontWeight: weight),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: math.max(box.maxWidth, _minWidth),
          child: Table(
            columnWidths: const {
              0: FlexColumnWidth(2),
              1: FlexColumnWidth(1.8),
              2: FlexColumnWidth(2.8),
              3: FlexColumnWidth(1.9),
              4: FlexColumnWidth(1.7),
              5: FlexColumnWidth(2.4),
            },
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder.all(color: _line, borderRadius: BorderRadius.circular(10)),
            children: [
              TableRow(
                decoration: const BoxDecoration(
                  color: _soft,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                ),
                children: [
                  for (final h in [
                    l10n.rptColDateTime,
                    l10n.rptColNumber,
                    l10n.rptColMessage,
                    l10n.rptColStatus,
                    l10n.rptColReason,
                    l10n.senderLabel,
                  ])
                    _cell(_text(h, weight: FontWeight.w700)),
                ],
              ),
              for (final l in rows)
                TableRow(
                  key: ValueKey('d-${l.id}'),
                  children: [
                    _cell(_text(Fmt.tableDateTime(l.time!))),
                    _cell(Tooltip(message: l.name, child: _text(Phone.format(l.phone)))),
                    _cell(
                      Tooltip(
                        message: l10n.campaignTooltip,
                        child: InkWell(
                          onTap: () => onMessage(l),
                          child: _text(messageOf(l), direction: _dir(messageOf(l))),
                        ),
                      ),
                    ),
                    _cell(_Badge(l.status)),
                    _cell(
                      _text(
                        l.reason == null ? '-' : l10n.failReason(l.reason!),
                        color: l.reason == null ? _ink : const Color(0xFFC8101E),
                      ),
                    ),
                    _cell(_text(_senderLine(context, l).isEmpty ? '—' : _senderLine(context, l))),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Pager extends StatelessWidget {
  const _Pager({required this.page, required this.pages, required this.onPage});
  final int page;
  final int pages;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    // A window of five page numbers around the current one.
    final int maxFirst = math.max(0, pages - 5);
    final int first = (page - 2).clamp(0, maxFirst);
    final last = math.min(pages, first + 5);

    Widget button({required Widget child, required String tooltip, VoidCallback? onTap, bool active = false}) =>
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 8),
          child: Tooltip(
            message: tooltip,
            child: Material(
              color: active ? _blue : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
                side: BorderSide(color: active ? _blue : _line),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: onTap,
                child: SizedBox.square(dimension: 38, child: Center(child: child)),
              ),
            ),
          ),
        );

    Widget arrow(IconData icon, String tooltip, int target) {
      final ok = target >= 0 && target < pages;
      return button(
        tooltip: tooltip,
        onTap: ok ? () => onPage(target) : null,
        child: Icon(icon, size: 22, color: ok ? _ink : AppColors.disabledFg),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        arrow(AppIcons.chevronLeftRounded, context.l10n.prev, page - 1),
        for (var i = first; i < last; i++)
          button(
            tooltip: context.l10n.pageOf(i + 1, pages),
            active: i == page,
            onTap: () => onPage(i),
            child: Text(
              '${i + 1}',
              style: TextStyle(color: i == page ? Colors.white : _ink, fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        arrow(AppIcons.chevronRightRounded, context.l10n.next, page + 1),
      ],
    );
  }
}
