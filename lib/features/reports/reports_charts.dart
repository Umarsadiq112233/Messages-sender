part of 'reports_screen.dart';

// Status colours (validated for colour-blind readers). They always come with
// an icon or a written label and count, never colour alone.
const _chartSent = Color(0xFF0E9F6E);
const _chartFailed = Color(0xFFC81E2B);
const _chartUnconfirmed = Color(0xFFE7A008);
const _grid = Color(0xFFEDF0F6);
const _axisText = TextStyle(color: Color(0xFF69728A), fontSize: 10.5, fontWeight: FontWeight.w600);

/// The counts of one slice of the report.
class _Tally {
  int sent = 0;
  int failed = 0;
  int unconfirmed = 0;
  int get total => sent + failed + unconfirmed;

  void add(DeliveryLog l) {
    switch (l.status) {
      case DeliveryStatus.sent:
        sent++;
      case DeliveryStatus.failed:
        failed++;
      case DeliveryStatus.unconfirmed:
        unconfirmed++;
      case DeliveryStatus.pending || DeliveryStatus.sending:
        break;
    }
  }
}

enum _Step { hour, day, week, month }

class _Bucket {
  _Bucket(this.start);
  final DateTime start;
  final tally = _Tally();
}

/// Groups messages by hour, day, week or month — whichever keeps the chart
/// readable for the time the messages cover. [from] and [to] widen the span
/// (e.g. the whole week, including quiet days). At most the latest 31 bars.
(_Step, List<_Bucket>) _bucketsOf(List<DeliveryLog> rows, {DateTime? from, DateTime? to}) {
  final times = [for (final l in rows) l.time!]..sort();
  if (times.isEmpty) return (_Step.day, const []);
  var first = from != null && from.isBefore(times.first) ? from : times.first;
  final last = to != null && to.isAfter(times.last) ? to : times.last;
  final days = last.dateOnly.difference(first.dateOnly).inHours ~/ 24 + 1;
  final step = days <= 1
      ? _Step.hour
      : days <= 31
      ? _Step.day
      : days <= 217
      ? _Step.week
      : _Step.month;

  DateTime floor(DateTime t) => switch (step) {
    _Step.hour => DateTime(t.year, t.month, t.day, t.hour),
    _Step.day => t.dateOnly,
    _Step.week => DateTime(t.year, t.month, t.day - (t.weekday - 1)),
    _Step.month => DateTime(t.year, t.month),
  };
  // Calendar arithmetic, so a clock change never shifts a bucket.
  DateTime next(DateTime t) => switch (step) {
    _Step.hour => DateTime(t.year, t.month, t.day, t.hour + 1),
    _Step.day => DateTime(t.year, t.month, t.day + 1),
    _Step.week => DateTime(t.year, t.month, t.day + 7),
    _Step.month => DateTime(t.year, t.month + 1),
  };

  first = floor(first);
  // A single busy hour still gets some context around it.
  if (step == _Step.hour) {
    final earliest = DateTime(last.year, last.month, last.day, math.max(0, last.hour - 5));
    if (earliest.isBefore(first)) first = earliest;
  }
  final buckets = <DateTime, _Bucket>{};
  for (var t = first; !t.isAfter(last); t = next(t)) {
    buckets[t] = _Bucket(t);
  }
  for (final l in rows) {
    buckets[floor(l.time!)]?.tally.add(l);
  }
  final all = buckets.values.toList();
  return (step, all.length > 31 ? all.sublist(all.length - 31) : all);
}

/// The three graphs of the report: delivery status, messages over time and
/// why messages failed. [wide] puts the first two side by side.
class _Analytics extends StatelessWidget {
  const _Analytics({required this.rows, this.from, this.to, this.wide = false});
  final List<DeliveryLog> rows;
  final DateTime? from;
  final DateTime? to;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final tally = _Tally();
    for (final l in rows) {
      tally.add(l);
    }
    final (step, buckets) = _bucketsOf(rows, from: from, to: to);
    final donut = _StatusCard(tally: tally);
    final trend = _TrendCard(step: step, buckets: buckets);
    final reasons = tally.failed > 0 ? _ReasonsCard(rows: rows) : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (wide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 2, child: donut),
              const SizedBox(width: 16),
              Expanded(flex: 3, child: trend),
            ],
          )
        else ...[
          donut,
          const SizedBox(height: 12),
          trend,
        ],
        if (reasons != null) ...[const SizedBox(height: 12), reasons],
      ],
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard({required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _line),
        boxShadow: const [BoxShadow(color: Color(0x0D0B1743), blurRadius: 16, offset: Offset(0, 6))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: const TextStyle(color: _ink, fontSize: 14.5, fontWeight: FontWeight.w800),
          ),
          if (subtitle != null) Text(subtitle!, style: const TextStyle(color: Color(0xFF69728A), fontSize: 11.5)),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

/// Donut of sent / failed / not confirmed, with the success rate inside.
class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.tally});
  final _Tally tally;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final total = tally.total;
    // Rounded down: 100% only when every message was sent.
    final rate = total == 0 ? 0 : (tally.sent * 100 / total).floor();
    final parts = [
      (l.statusSent, tally.sent, _chartSent, AppIcons.checkCircleRounded),
      (l.statusFailed, tally.failed, _chartFailed, AppIcons.cancelRounded),
      (l.statusUnconfirmed, tally.unconfirmed, _chartUnconfirmed, AppIcons.errorRounded),
    ];

    return _ChartCard(
      title: l.rptDeliveryStatus,
      child: Row(
        children: [
          SizedBox(
            width: 124,
            height: 124,
            child: Stack(
              alignment: Alignment.center,
              children: [
                ExcludeSemantics(
                  child: PieChart(
                    PieChartData(
                      startDegreeOffset: -90,
                      sectionsSpace: 2,
                      centerSpaceRadius: 44,
                      sections: [
                        if (total == 0) PieChartSectionData(value: 1, color: _grid, radius: 16, showTitle: false),
                        for (final (_, n, color, _) in parts)
                          if (n > 0)
                            PieChartSectionData(value: n.toDouble(), color: color, radius: 16, showTitle: false),
                      ],
                    ),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$rate%',
                      style: const TextStyle(color: _ink, fontSize: 23, height: 1.15, fontWeight: FontWeight.w800),
                    ),
                    SizedBox(
                      width: 70,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(l.rptSuccess, style: _axisText),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              children: [
                for (final (label, n, color, icon) in parts)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        Icon(icon, size: 17, color: color),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          Fmt.number(n),
                          style: const TextStyle(color: _ink, fontSize: 14, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Stacked columns: messages per hour, day, week or month. Tap a column for
/// its numbers.
class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.step, required this.buckets});
  final _Step step;
  final List<_Bucket> buckets;

  String _axisLabel(_Bucket b) => switch (step) {
    _Step.hour => DateFormat('ha', Fmt.locale).format(b.start).toLowerCase(),
    _Step.day => buckets.length <= 7 ? Fmt.weekday(b.start) : '${b.start.day}',
    _Step.week => Fmt.dateShort(b.start),
    _Step.month => DateFormat('MMM', Fmt.locale).format(b.start),
  };

  String _fullLabel(_Bucket b) => switch (step) {
    _Step.hour => Fmt.time(b.start),
    _Step.day => '${Fmt.weekday(b.start)}, ${Fmt.dateShort(b.start)}',
    _Step.week => '${Fmt.dateShort(b.start)} +7',
    _Step.month => DateFormat('MMM y', Fmt.locale).format(b.start),
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final peak = buckets.fold(0, (n, b) => math.max(n, b.tally.total));
    // Four gridlines at most, on whole numbers.
    final raw = peak / 4;
    var unit = 1.0;
    while (unit * 10 < raw) {
      unit *= 10;
    }
    final interval = [1, 2, 5, 10].map((m) => m * unit).firstWhere((v) => v >= raw, orElse: () => 10 * unit);
    final maxY = math.max(1, (peak / interval).ceil()) * interval;

    Widget key(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
        ),
        const SizedBox(width: 5),
        Text(label, style: _axisText),
      ],
    );

    return _ChartCard(
      title: l.rptTrend,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Time runs left to right in every language.
          Directionality(
            textDirection: TextDirection.ltr,
            child: SizedBox(
              height: 170,
              child: LayoutBuilder(
                builder: (context, box) {
                  final count = math.max(1, buckets.length);
                  final slot = (box.maxWidth - 34) / count;
                  final width = (slot * .6).clamp(3.0, 22.0);
                  // Label only as many columns as fit.
                  final every = math.max(1, (36 / slot).ceil());
                  return BarChart(
                    BarChartData(
                      minY: 0,
                      maxY: maxY.toDouble(),
                      alignment: BarChartAlignment.spaceAround,
                      borderData: FlBorderData(show: false),
                      gridData: FlGridData(
                        drawVerticalLine: false,
                        horizontalInterval: interval.toDouble(),
                        getDrawingHorizontalLine: (_) => const FlLine(color: _grid, strokeWidth: 1),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(),
                        rightTitles: const AxisTitles(),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 32,
                            interval: interval.toDouble(),
                            getTitlesWidget: (v, meta) => SideTitleWidget(
                              meta: meta,
                              child: Text(meta.formattedValue, style: _axisText),
                            ),
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 24,
                            getTitlesWidget: (v, meta) {
                              final i = v.toInt();
                              // Counted from the latest column, so it is always named.
                              if (i < 0 || i >= buckets.length || (buckets.length - 1 - i) % every != 0) {
                                return const SizedBox.shrink();
                              }
                              return SideTitleWidget(
                                meta: meta,
                                child: Text(_axisLabel(buckets[i]), style: _axisText),
                              );
                            },
                          ),
                        ),
                      ),
                      barTouchData: BarTouchData(
                        touchExtraThreshold: const EdgeInsets.symmetric(horizontal: 8, vertical: 170),
                        touchTooltipData: BarTouchTooltipData(
                          fitInsideHorizontally: true,
                          fitInsideVertically: true,
                          getTooltipColor: (_) => _ink,
                          getTooltipItem: (group, _, _, _) {
                            final b = buckets[group.x];
                            return BarTooltipItem(
                              '${_fullLabel(b)}\n',
                              const TextStyle(color: Colors.white70, fontSize: 11.5),
                              children: [
                                TextSpan(
                                  text: [
                                    '${l.statusSent}: ${b.tally.sent}',
                                    '${l.statusFailed}: ${b.tally.failed}',
                                    if (b.tally.unconfirmed > 0) '${l.statusUnconfirmed}: ${b.tally.unconfirmed}',
                                  ].join('\n'),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                      barGroups: [
                        for (final (i, b) in buckets.indexed) BarChartGroupData(x: i, barRods: [_rod(b.tally, width)]),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 14,
            runSpacing: 4,
            children: [
              key(_chartSent, l.statusSent),
              key(_chartFailed, l.statusFailed),
              key(_chartUnconfirmed, l.statusUnconfirmed),
            ],
          ),
        ],
      ),
    );
  }

  BarChartRodData _rod(_Tally t, double width) {
    var y = 0.0;
    final stack = <BarChartRodStackItem>[];
    for (final (n, color) in [(t.sent, _chartSent), (t.failed, _chartFailed), (t.unconfirmed, _chartUnconfirmed)]) {
      if (n == 0) continue;
      // A thin white line separates the segments.
      stack.add(BarChartRodStackItem(y, y + n, color, borderSide: const BorderSide(color: Colors.white, width: 1)));
      y += n;
    }
    return BarChartRodData(
      toY: y,
      width: width,
      color: Colors.transparent,
      rodStackItems: stack,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
    );
  }
}

/// Why messages failed, most common first.
class _ReasonsCard extends StatelessWidget {
  const _ReasonsCard({required this.rows});
  final List<DeliveryLog> rows;

  static const _shown = 5;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final counts = <String, int>{};
    for (final log in rows.where((x) => x.status == DeliveryStatus.failed)) {
      final reason = log.reason == null ? l.rptOtherReason : l.failReason(log.reason!);
      counts[reason] = (counts[reason] ?? 0) + 1;
    }
    var list = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    if (list.length > _shown) {
      final rest = list.skip(_shown - 1).fold(0, (n, e) => n + e.value);
      list = [...list.take(_shown - 1), MapEntry(l.rptOtherReason, rest)];
    }
    final total = counts.values.fold(0, (a, b) => a + b);
    final top = list.fold(1, (n, e) => math.max(n, e.value));

    return _ChartCard(
      title: l.rptFailReasons,
      subtitle: '${Fmt.number(total)} ${l.statusFailed}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, e) in list.indexed) ...[
            if (i > 0) const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(
                    e.key,
                    style: const TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${Fmt.number(e.value)}  ·  ${(e.value * 100 / total).round()}%',
                  style: const TextStyle(color: _ink, fontSize: 12, fontWeight: FontWeight.w800),
                ),
              ],
            ),
            const SizedBox(height: 5),
            LinearProgressIndicator(
              value: e.value / top,
              minHeight: 7,
              color: _chartFailed,
              backgroundColor: _grid,
              borderRadius: BorderRadius.circular(4),
            ),
          ],
        ],
      ),
    );
  }
}

/// Phone switch between the graphs and the message list.
class _ViewSwitch extends StatelessWidget {
  const _ViewSwitch({required this.graphs, required this.onChanged});
  final bool graphs;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget tab(bool value, IconData icon, String label) {
      final on = graphs == value;
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(value),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              height: 40,
              decoration: BoxDecoration(
                color: on ? _blue : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 17, color: on ? Colors.white : _ink),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: on ? Colors.white : _ink, fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: [
          tab(true, AppIcons.barChartRounded, context.l10n.rptGraphs),
          tab(false, AppIcons.formatListBulletedRounded, context.l10n.rptMessagesTab),
        ],
      ),
    );
  }
}
