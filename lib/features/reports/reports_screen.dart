import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../../core/theme/app_icons.dart';
import '../../core/layout/responsive.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/export/file_export.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/phone.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/common.dart';
import '../../data/app_store.dart';
import '../../data/models.dart';
import '../../l10n/l10n.dart';

part 'reports_widgets.dart';
part 'reports_charts.dart';

enum _Status { all, sent, failed }

enum _Range { today, week, month, all, custom }

/// Screen 10 — Reports / History + export for the client.
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, this.campaignId});
  final String? campaignId;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  static const _pageSize = 10;
  static const _step = 20;

  late String? _campaignId = widget.campaignId;
  _Status _status = _Status.all;
  _Range _range = _Range.week;
  DateTimeRange? _custom;
  int _page = 0;
  int _visible = _step;
  bool _exporting = false;

  /// Phone: the graphs, or the message list.
  bool _graphs = true;

  @override
  void didUpdateWidget(covariant ReportsScreen old) {
    super.didUpdateWidget(old);
    if (old.campaignId != widget.campaignId) {
      setState(() {
        _campaignId = widget.campaignId;
        _page = 0;
        _visible = _step;
      });
    }
  }

  DateTimeRange? get _dates {
    final now = DateTime.now();
    final today = now.dateOnly;
    return switch (_range) {
      _Range.today => DateTimeRange(start: today, end: now),
      _Range.week => DateTimeRange(start: today.subtract(const Duration(days: 6)), end: now),
      _Range.month => DateTimeRange(start: today.subtract(const Duration(days: 29)), end: now),
      _Range.all => null,
      _Range.custom => _custom,
    };
  }

  String _labelFor(_Range r, DateTimeRange? custom) => switch (r) {
    _Range.today => context.l10n.today,
    _Range.week => context.l10n.rptThisWeek,
    _Range.month => context.l10n.rptThisMonth,
    _Range.all => context.l10n.rptAllTime,
    _Range.custom =>
      custom == null ? context.l10n.rptCustomRange : '${Fmt.dateShort(custom.start)} – ${Fmt.dateShort(custom.end)}',
  };

  String get _rangeLabel => _labelFor(_range, _custom);

  /// Logs matching date, or one whole campaign when [campaignId] is given
  /// (status is applied separately).
  List<DeliveryLog> _base(AppStore store, String? campaignId) {
    final dates = campaignId != null ? null : _dates;
    final end = dates == null ? null : DateTime(dates.end.year, dates.end.month, dates.end.day, 23, 59, 59);
    final logs = <DeliveryLog>[];
    for (final c in store.campaigns) {
      if (campaignId != null && c.id != campaignId) continue;
      for (final l in c.logs) {
        if (l.time == null ||
            (l.status != DeliveryStatus.sent &&
                l.status != DeliveryStatus.failed &&
                l.status != DeliveryStatus.unconfirmed))
          continue;
        if (dates != null && (l.time!.isBefore(dates.start) || l.time!.isAfter(end!))) continue;
        logs.add(l);
      }
    }
    logs.sort((a, b) => b.time!.compareTo(a.time!));
    return logs;
  }

  List<DeliveryLog> _apply(List<DeliveryLog> base) => switch (_status) {
    _Status.all => base,
    _Status.sent => base.where((l) => l.status == DeliveryStatus.sent).toList(),
    _Status.failed => base.where((l) => l.status == DeliveryStatus.failed).toList(),
  };

  void _setCampaign(String? id) => setState(() {
    _campaignId = id;
    _page = 0;
    _visible = _step;
  });

  Future<void> _export(List<DeliveryLog> rows, AppStore store) async {
    if (rows.isEmpty) {
      AppToast.warning(context.l10n.exportEmpty, title: context.l10n.emptyReport);
      return;
    }
    setState(() => _exporting = true);
    String esc(String v) => '"${v.replaceAll('"', '""').replaceAll('\n', ' ')}"';
    final b = StringBuffer('\uFEFF${context.l10n.csvHeader}\n');
    for (final l in rows) {
      final c = store.campaignById(l.campaignId);
      b.writeln(
        [
          esc(Fmt.date(l.time!)),
          esc(Fmt.time(l.time!)),
          esc(l.name),
          esc(Phone.format(l.phone)),
          esc(c?.message ?? ''),
          esc(
            l.status == DeliveryStatus.sent
                ? context.l10n.statusSent
                : (l.status == DeliveryStatus.unconfirmed ? context.l10n.statusUnconfirmed : context.l10n.statusFailed),
          ),
          esc(l.reason == null ? '' : context.l10n.failReason(l.reason!)),
          esc(c == null ? '' : context.l10n.audience(c.audience)),
          esc(l.gatewayDevice ?? ''),
          esc(l.simSlot == null ? '' : context.l10n.simSlot(l.simSlot! + 1)),
          esc(l.senderNumber ?? ''),
        ].join(','),
      );
    }
    final now = DateTime.now();
    final name =
        'paigham-report-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.csv';
    final ok = await FileExport.save(
      fileName: name,
      bytes: Uint8List.fromList(utf8.encode(b.toString())),
      mimeType: 'text/csv;charset=utf-8',
    );
    if (!mounted) return;
    setState(() => _exporting = false);
    if (ok) {
      AppToast.success(context.l10n.exportDone(name, rows.length), title: context.l10n.reportExported);
    } else {
      AppToast.error(context.l10n.exportFailed);
    }
  }

  void _setStatus(_Status s) => setState(() {
    _status = s;
    _page = 0;
    _visible = _step;
  });

  void _setRange(_Range r, [DateTimeRange? custom]) => setState(() {
    _range = r;
    if (custom != null) _custom = custom;
    _page = 0;
    _visible = _step;
  });

  Future<DateTimeRange?> _askRange(DateTimeRange? initial) {
    final now = DateTime.now();
    return showDateRangePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now,
      initialDateRange: initial ?? DateTimeRange(start: now.subtract(const Duration(days: 6)), end: now),
      helpText: context.l10n.pickRange,
      saveText: context.l10n.apply,
    );
  }

  Future<void> _pickRange(_Range r) async {
    if (r != _Range.custom) return _setRange(r);
    final picked = await _askRange(_custom);
    if (picked != null && mounted) _setRange(r, picked);
  }

  void _clearFilters() => setState(() {
    _status = _Status.all;
    _range = _Range.all;
    _campaignId = null;
    _page = 0;
    _visible = _step;
  });

  void _retry(Campaign c) {
    final n = context.readStore.retryFailed(c);
    if (n == null) return;
    AppToast.success(context.l10n.retryQueued(n.total), title: context.l10n.retrying);
    context.go('/queue');
  }

  /// Finished campaigns, plus the selected one even while it is still sending.
  List<Campaign> _campaignChoices(AppStore store) =>
      store.campaigns.where((c) => !c.isActive || c.id == _campaignId).toList();

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final rows = _apply(_base(store, _campaignId));
    return context.isMobile ? _mobile(store, rows) : _wide(store, rows);
  }

  // ═══════════════════════════════ Mobile ═══════════════════════════════

  Widget _mobile(AppStore store, List<DeliveryLog> rows) {
    final campaign = _campaignId == null ? null : store.campaignById(_campaignId!);
    // The headline numbers describe the date range, even with a campaign open.
    final overview = _apply(_base(store, null));
    final empty = rows.isEmpty && campaign == null;
    final failedOnly = _status == _Status.failed;
    final shown = rows.take(_visible).toList();
    final strip = _campaignChoices(store).where((c) => !failedOnly || c.failed > 0).take(8).toList();
    final subtitle = context.l10n.rptRecords(_rangeLabel, overview.length);

    final stats = _Stats(rows: overview, status: _status, onSelect: _setStatus);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: DecoratedBox(
        decoration: const BoxDecoration(gradient: _headerGradient),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (campaign != null) ...[
                          IconButton(
                            icon: const Icon(AppIcons.arrowBackRounded),
                            color: Colors.white,
                            iconSize: 26,
                            tooltip: context.l10n.backTooltip,
                            onPressed: () => _setCampaign(null),
                          ),
                          const SizedBox(width: 4),
                        ],
                        const Expanded(
                          child: Text(
                            AppInfo.name,
                            style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!empty)
                          _ExportButton(onDark: true, loading: _exporting, onPressed: () => _export(rows, store)),
                      ],
                    ),
                    if (!empty)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 8, top: 8),
                        child: _Heading(subtitle: subtitle, color: Colors.white, onTap: () => _openFilters(store)),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Material(
                color: Colors.white,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                clipBehavior: Clip.antiAlias,
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: RefreshIndicator(
                          color: _blue,
                          onRefresh: store.refresh,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.only(bottom: 16),
                            children: [
                              if (empty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                                  child: _Heading(subtitle: subtitle, color: _ink, onTap: () => _openFilters(store)),
                                ),
                              Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 0), child: stats),
                              if (!empty)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 2),
                                  child: _ViewSwitch(graphs: _graphs, onChanged: (v) => setState(() => _graphs = v)),
                                ),
                              if (empty)
                                _NoResults(onClear: _clearFilters)
                              else if (campaign != null)
                                _CampaignPanel(
                                  campaign: campaign,
                                  onClose: () => _setCampaign(null),
                                  onRetry: campaign.failed > 0 && store.activeCampaign == null
                                      ? () => _retry(campaign)
                                      : null,
                                )
                              else if (!_graphs && strip.isNotEmpty) ...[
                                _SectionTitle(
                                  title: context.l10n.rptCampaigns,
                                  action: context.l10n.rptSeeAll,
                                  onAction: () => _openAllCampaigns(store),
                                ),
                                _CampaignStrip(campaigns: strip, failedOnly: failedOnly, onSelect: _setCampaign),
                              ],
                              if (!empty) const SizedBox(height: 10),
                              if (_graphs && rows.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  child: _Analytics(
                                    rows: rows,
                                    from: campaign == null ? _dates?.start : null,
                                    to: campaign == null ? _dates?.end : null,
                                  ),
                                ),
                              if (!_graphs && failedOnly && shown.isNotEmpty) const _FailedBand(),
                              if (rows.isEmpty && !empty)
                                Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    context.l10n.rptNoResults,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(color: AppColors.textMuted, fontSize: 15),
                                  ),
                                ),
                              for (var i = 0; i < (_graphs ? 0 : shown.length); i++)
                                _LogTile(
                                  key: ValueKey('r-${shown[i].id}-$_status-$_campaignId-$_range'),
                                  log: shown[i],
                                  message: store.campaignById(shown[i].campaignId)?.title ?? '',
                                  showNumber: campaign == null,
                                  showReason: failedOnly,
                                  divider: i < shown.length - 1,
                                ).enterItem(context, i % _step),
                            ],
                          ),
                        ),
                      ),
                      if (!_graphs && shown.length < rows.length)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: _BlueButton(
                            label: context.l10n.rptLoadMore,
                            icon: failedOnly ? null : AppIcons.syncRounded,
                            onPressed: () => setState(() => _visible += _step),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Bottom sheet — choices are applied only when "Apply" is pressed.
  Future<void> _openFilters(AppStore store) async {
    var range = _range;
    var custom = _custom;
    var status = _status;
    var campaignId = _campaignId;
    final choices = _campaignChoices(store);

    final apply = await _sheet<bool>(
      (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SheetHeader(icon: AppIcons.filterAltOutlined, title: context.l10n.filters),
            const SizedBox(height: 12),
            _SheetLabel(context.l10n.rptDateRange),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final r in _Range.values)
                  _Choice(
                    label: _labelFor(r, custom),
                    selected: range == r,
                    onTap: () async {
                      if (r == _Range.custom) {
                        final picked = await _askRange(custom);
                        if (picked == null || !ctx.mounted) return;
                        custom = picked;
                      }
                      setLocal(() => range = r);
                    },
                  ),
              ],
            ),
            const SizedBox(height: 18),
            _SheetLabel(context.l10n.status),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (s, label) in _statusItems)
                  _Choice(label: label, selected: status == s, minWidth: 92, onTap: () => setLocal(() => status = s)),
              ],
            ),
            const SizedBox(height: 18),
            _SheetLabel(context.l10n.campaign),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                border: Border.all(color: _line),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Icon(AppIcons.campaignOutlined, color: _blue, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        // '' stands for "all campaigns".
                        value: campaignId ?? '',
                        isExpanded: true,
                        icon: const Icon(AppIcons.keyboardArrowDownRounded, color: _ink),
                        style: const TextStyle(
                          color: _ink,
                          fontSize: 15,
                          fontFamily: 'Inter',
                          fontFamilyFallback: AppText.fontFallback,
                        ),
                        onChanged: (v) => setLocal(() => campaignId = v == '' ? null : v),
                        items: [
                          DropdownMenuItem(value: '', child: Text(context.l10n.rptAllCampaigns)),
                          for (final c in choices)
                            DropdownMenuItem(
                              value: c.id,
                              child: Text(
                                '${Fmt.dateShort(c.createdAt)} · ${c.title}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            _BlueButton(label: context.l10n.apply, onPressed: () => Navigator.of(ctx).pop(true)),
          ],
        ),
      ),
    );
    if (apply != true || !mounted) return;
    setState(() {
      _range = range;
      _custom = custom;
      _status = status;
      _campaignId = campaignId;
      _page = 0;
      _visible = _step;
    });
  }

  Future<void> _openAllCampaigns(AppStore store) async {
    final choices = _campaignChoices(store);
    final id = await _sheet<String>(
      (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(icon: AppIcons.campaignOutlined, title: context.l10n.rptCampaigns),
          const SizedBox(height: 8),
          for (final c in choices)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _CampaignCard(campaign: c, onTap: () => Navigator.of(ctx).pop(c.id)),
            ),
        ],
      ),
    );
    if (id != null && mounted) _setCampaign(id);
  }

  Future<T?> _sheet<T>(WidgetBuilder builder) => showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Colors.white,
    barrierColor: const Color(0x99061742),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (ctx) => SafeArea(
      top: false,
      child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), child: builder(ctx)),
    ),
  );

  List<(_Status, String)> get _statusItems => [
    (_Status.all, context.l10n.allShort),
    (_Status.sent, context.l10n.statusSent),
    (_Status.failed, context.l10n.statusFailed),
  ];

  // ═══════════════════════════ Tablet / desktop ═══════════════════════════

  Widget _wide(AppStore store, List<DeliveryLog> rows) {
    final campaign = _campaignId == null ? null : store.campaignById(_campaignId!);
    final pages = math.max(1, (rows.length / _pageSize).ceil());
    final page = _page.clamp(0, pages - 1);
    final slice = rows.skip(page * _pageSize).take(_pageSize).toList();

    return ColoredBox(
      color: const Color(0xFFFBFCFF),
      child: PageScroll(
        onRefresh: store.refresh,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.navReports,
                  style: const TextStyle(color: _ink, fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -.6),
                ),
              ),
              _ExportButton(loading: _exporting, onPressed: () => _export(rows, store)),
            ],
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 20,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _PillMenu<_Range>(
                label: campaign == null ? _rangeLabel : context.l10n.campaignDates,
                tooltip: context.l10n.rptDateRange,
                enabled: campaign == null,
                items: [for (final r in _Range.values) (r, _labelFor(r, _custom))],
                onSelected: _pickRange,
              ),
              _Segments(items: _statusItems, value: _status, onChanged: _setStatus),
              _PillMenu<String>(
                label: context.l10n.rptCampaignFilter(campaign?.title ?? context.l10n.rptAllCampaigns),
                tooltip: context.l10n.campaign,
                items: [
                  ('', context.l10n.rptAllCampaigns),
                  for (final c in _campaignChoices(store)) (c.id, '${Fmt.dateShort(c.createdAt)} · ${c.title}'),
                ],
                onSelected: (id) => _setCampaign(id.isEmpty ? null : id),
              ),
            ],
          ).enter(context, index: 1),
          const SizedBox(height: 18),
          if (campaign != null) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: _CampaignPanel(
                  campaign: campaign,
                  margin: EdgeInsets.zero,
                  onClose: () => _setCampaign(null),
                  onRetry: campaign.failed > 0 && store.activeCampaign == null ? () => _retry(campaign) : null,
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],
          if (rows.isEmpty)
            _NoResults(onClear: _clearFilters)
          else ...[
            LayoutBuilder(
              builder: (context, box) => _Analytics(
                rows: rows,
                from: campaign == null ? _dates?.start : null,
                to: campaign == null ? _dates?.end : null,
                wide: box.maxWidth >= 760,
              ),
            ),
            const SizedBox(height: 18),
            _ReportTable(
              rows: slice,
              messageOf: (l) => store.campaignById(l.campaignId)?.title ?? '',
              onMessage: (l) => _setCampaign(l.campaignId),
            ).enter(context, index: 2),
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Text(
                  context.l10n.rptShowing(page * _pageSize + 1, page * _pageSize + slice.length, rows.length),
                  style: const TextStyle(color: _ink, fontSize: 14.5),
                ),
                _Pager(page: page, pages: pages, onPage: (p) => setState(() => _page = p)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
