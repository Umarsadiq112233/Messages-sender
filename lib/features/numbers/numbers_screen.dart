import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_icons.dart';
import '../../core/layout/responsive.dart';
import '../../core/motion/motion.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/phone.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_card.dart';
import '../../core/widgets/app_dialogs.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/badges.dart';
import '../../core/widgets/common.dart';
import '../../core/widgets/form_fields.dart';
import '../../core/widgets/mobile_ui.dart';
import '../../data/app_store.dart';
import '../../data/models.dart';
import '../shared/shared_widgets.dart';
import '../../l10n/l10n.dart';

/// Screen 5 — Database / Numbers list (the most used screen).
/// Desktop/tablet: searchable, filterable, paginated table with bulk select.
/// Mobile: sticky search + group chips, contact cards, "Load more", floating
/// selection bar and an Add button.
class NumbersScreen extends StatefulWidget {
  const NumbersScreen({super.key, this.groupId, this.query});
  final String? groupId;
  final String? query;

  @override
  State<NumbersScreen> createState() => _NumbersScreenState();
}

enum _Sort { newest, oldest, nameAz }

class _NumbersScreenState extends State<NumbersScreen> {
  static const _pageSize = 10;
  static const _mobileChunk = 15;

  late final _search = TextEditingController(text: widget.query ?? '');
  late String? _group = widget.groupId;
  String _q = '';
  int _page = 0;
  int _visible = _mobileChunk;
  _Sort _sort = _Sort.newest;

  @override
  void initState() {
    super.initState();
    _q = widget.query ?? '';
  }

  @override
  void didUpdateWidget(covariant NumbersScreen old) {
    super.didUpdateWidget(old);
    if (old.groupId != widget.groupId || old.query != widget.query) {
      setState(() {
        _group = widget.groupId;
        _q = widget.query ?? '';
        _search.text = _q;
        _page = 0;
        _visible = _mobileChunk;
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<Contact> _filtered(AppStore store) {
    final q = _q.trim().toLowerCase();
    final qDigits = Phone.digits(q);
    final list = store.contacts.where((c) {
      if (_group == 'none' && c.groupId != null) return false;
      if (_group != null && _group != 'none' && c.groupId != _group) return false;
      if (q.isEmpty) return true;
      if (c.name.toLowerCase().contains(q)) return true;
      if (qDigits.length >= 2 && c.phone.contains(qDigits)) return true;
      return c.note.toLowerCase().contains(q);
    }).toList();
    switch (_sort) {
      case _Sort.newest:
        list.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      case _Sort.oldest:
        list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
      case _Sort.nameAz:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    return list;
  }

  void _setGroup(String? g) => setState(() {
    _group = g;
    _page = 0;
    _visible = _mobileChunk;
  });

  Future<void> _deleteOne(Contact c) async {
    final ok = await showConfirmDialog(
      context,
      title: context.l10n.deleteConfirmTitle,
      message: context.l10n.deleteConfirmMsg(c.name, Phone.format(c.phone)),
    );
    if (!ok || !mounted) return;
    context.readStore.deleteContacts([c.id]);
    AppToast.success(context.l10n.deletedOne(c.name), title: context.l10n.numberDeleted);
  }

  Future<void> _deleteSelected() async {
    final store = context.readStore;
    final n = store.selectedIds.length;
    final ok = await showConfirmDialog(
      context,
      title: context.l10n.deleteManyTitle(n),
      message: context.l10n.deleteManyMsg(n),
      confirmLabel: context.l10n.deleteManyConfirm(n),
    );
    if (!ok || !mounted) return;
    store.deleteContacts(store.selectedIds.toList());
    AppToast.success(context.l10n.deletedMany(n), title: context.l10n.deletedManyTitle);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store;
    final list = _filtered(store);
    return context.isMobile ? _mobile(context, store, list) : _wide(context, store, list);
  }

  // ═══════════════════════════ Desktop / tablet ═══════════════════════════

  Widget _wide(BuildContext context, AppStore store, List<Contact> list) {
    final pages = math.max(1, (list.length / _pageSize).ceil());
    final page = _page.clamp(0, pages - 1);
    final slice = list.skip(page * _pageSize).take(_pageSize).toList();
    final selected = store.selectedIds;
    final pageIds = slice.map((c) => c.id).toList();
    final allOnPage = pageIds.isNotEmpty && pageIds.every(selected.contains);
    final someOnPage = pageIds.any(selected.contains);
    final showDate = context.isDesktop;

    return PageScroll(
      onRefresh: store.refresh,
      children: [
        PageHeader(
          title: context.l10n.navDatabase,
          subtitle: context.l10n.numbersSummary(Fmt.number(store.totalNumbers), '${store.groups.length}'),
          actions: [
            AppButton(
              label: context.l10n.importAction,
              icon: AppIcons.uploadFileRounded,
              variant: AppButtonVariant.outline,
              onPressed: () => context.go('/numbers/import'),
            ),
            AppButton(
              label: context.l10n.navAddNumber,
              icon: AppIcons.personAddAlt1Rounded,
              onPressed: () => context.go('/numbers/add'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        AppCard(
          padding: EdgeInsets.zero,
          clip: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: SearchField(
                        controller: _search,
                        onChanged: (v) => setState(() {
                          _q = v;
                          _page = 0;
                        }),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(width: 230, child: _groupDropdown(store)),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 190,
                      child: AppDropdown<_Sort>(
                        label: context.l10n.sort,
                        showLabel: false,
                        value: _sort,
                        icon: AppIcons.sortRounded,
                        onChanged: (v) => setState(() => _sort = v ?? _Sort.newest),
                        items: [
                          DropdownMenuItem(value: _Sort.newest, child: Text(context.l10n.sortNewest)),
                          DropdownMenuItem(value: _Sort.oldest, child: Text(context.l10n.sortOldest)),
                          DropdownMenuItem(value: _Sort.nameAz, child: Text(context.l10n.sortName)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 320),
                curve: Motion.emphasized,
                child: selected.isEmpty
                    ? const SizedBox(width: double.infinity)
                    : _SelectionBar(
                        count: selected.length,
                        onClear: store.clearSelection,
                        onSend: () => context.go('/send?to=selected'),
                        onDelete: _deleteSelected,
                      ),
              ),
              Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: const BoxDecoration(
                  color: AppColors.surfaceAlt,
                  border: Border.symmetric(horizontal: BorderSide(color: AppColors.border)),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 40,
                      child: Checkbox(
                        tristate: true,
                        value: allOnPage ? true : (someOnPage ? null : false),
                        onChanged: (_) => store.setSelection(pageIds, !allOnPage),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(flex: 4, child: Text(context.l10n.colName, style: AppText.overline)),
                    Expanded(flex: 3, child: Text(context.l10n.colMobile, style: AppText.overline)),
                    Expanded(flex: 3, child: Text(context.l10n.colGroup, style: AppText.overline)),
                    if (showDate) Expanded(flex: 3, child: Text(context.l10n.colAdded, style: AppText.overline)),
                    SizedBox(
                      width: 100,
                      child: Text(context.l10n.colActions, textAlign: TextAlign.right, style: AppText.overline),
                    ),
                  ],
                ),
              ),
              if (slice.isEmpty)
                _empty(store)
              else
                for (var i = 0; i < slice.length; i++)
                  _TableRow(
                    key: ValueKey('$page-${slice[i].id}-$_q-$_group'),
                    contact: slice[i],
                    group: store.groupById(slice[i].groupId),
                    selected: selected.contains(slice[i].id),
                    showDate: showDate,
                    onSelect: () => store.toggleSelect(slice[i].id),
                    onEdit: () => context.go('/numbers/${slice[i].id}'),
                    onDelete: () => _deleteOne(slice[i]),
                  ).enterItem(context, i),
              if (list.isNotEmpty)
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 12, 16, 12),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: Row(
                    children: [
                      Text(
                        context.l10n.showingRange(page * _pageSize + 1, page * _pageSize + slice.length, list.length),
                        style: AppText.caption.copyWith(fontSize: 14.5),
                      ),
                      const Spacer(),
                      _Pager(page: page, pages: pages, onPage: (p) => setState(() => _page = p)),
                    ],
                  ),
                ),
            ],
          ),
        ).enter(context, index: 1),
      ],
    );
  }

  Widget _groupDropdown(AppStore store) => AppDropdown<String?>(
    label: context.l10n.group,
    showLabel: false,
    value: _group,
    icon: AppIcons.filterListRounded,
    onChanged: _setGroup,
    items: [
      DropdownMenuItem<String?>(value: null, child: Text(context.l10n.allGroups)),
      for (final g in store.groups)
        DropdownMenuItem<String?>(
          value: g.id,
          child: Row(
            children: [
              Icon(g.icon, size: 18, color: g.color),
              const SizedBox(width: 8),
              Expanded(child: Text(g.name, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      DropdownMenuItem<String?>(value: 'none', child: Text(context.l10n.noGroup)),
    ],
  );

  Widget _empty(AppStore store) {
    final searching = _q.isNotEmpty || _group != null;
    if (!searching) {
      return EmptyState(
        illustration: Illustrations.emptyGroups,
        title: context.l10n.dbEmptyTitle,
        message: context.l10n.dbEmptyMsg,
        action: Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.center,
          children: [
            AppButton(
              label: context.l10n.importAction,
              icon: AppIcons.uploadFileRounded,
              variant: AppButtonVariant.outline,
              onPressed: () => context.go('/numbers/import'),
            ),
            AppButton(
              label: context.l10n.navAddNumber,
              icon: AppIcons.personAddAlt1Rounded,
              onPressed: () => context.go('/numbers/add'),
            ),
          ],
        ),
      );
    }
    return EmptyState(
      illustration: Illustrations.emptySearch,
      title: context.l10n.noResultsTitle,
      message: _q.isEmpty ? context.l10n.noResultsGroup : context.l10n.noResultsQuery(_q),
      action: AppButton(
        label: context.l10n.clearFilter,
        icon: AppIcons.filterAltOffRounded,
        variant: AppButtonVariant.soft,
        onPressed: () => setState(() {
          _search.clear();
          _q = '';
          _group = null;
        }),
      ),
    );
  }

  // ═══════════════════════════ Mobile ═══════════════════════════

  Widget _mobile(BuildContext context, AppStore store, List<Contact> list) {
    final l = context.l10n;
    final shown = list.take(_visible).toList();
    final selected = store.selectedIds;
    final allSelected = list.isNotEmpty && list.every((c) => selected.contains(c.id));
    final chips = <(String?, String, int)>[
      (null, l.all, store.totalNumbers),
      for (final g in store.groups) (g.id, g.name, store.groupCount(g.id)),
      if (store.ungroupedCount > 0) ('none', l.noGroup, store.ungroupedCount),
    ];
    OutlineInputBorder noBorder() =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none);

    return ColoredBox(
      color: MobileUi.bg,
      child: Stack(
        children: [
          Column(
            children: [
              MobileHeader(
                title: l.navDatabase,
                subtitle: l.numbersSummary(Fmt.number(store.totalNumbers), '${store.groups.length}'),
                action: Material(
                  color: Colors.white.withValues(alpha: .14),
                  shape: StadiumBorder(side: BorderSide(color: Colors.white.withValues(alpha: .26))),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => context.go('/numbers/import'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(AppIcons.uploadFileRounded, color: Colors.white, size: 17),
                          const SizedBox(width: 6),
                          Text(
                            l.importAction,
                            style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                bottom: TextField(
                  controller: _search,
                  onChanged: (v) => setState(() {
                    _q = v;
                    _visible = _mobileChunk;
                  }),
                  textInputAction: TextInputAction.search,
                  style: const TextStyle(color: MobileUi.ink, fontSize: 14.5),
                  decoration: InputDecoration(
                    hintText: l.searchHint,
                    hintStyle: const TextStyle(color: MobileUi.muted, fontSize: 14),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    prefixIcon: const Icon(AppIcons.searchRounded, size: 19, color: MobileUi.blue),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(AppIcons.closeRounded, size: 17),
                            tooltip: l.clearFilter,
                            onPressed: () => setState(() {
                              _search.clear();
                              _q = '';
                            }),
                          ),
                    border: noBorder(),
                    enabledBorder: noBorder(),
                    focusedBorder: noBorder(),
                  ),
                ),
              ),
              SizedBox(
                height: 62,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  itemCount: chips.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) => MobileChip(
                    label: chips[i].$2,
                    count: Fmt.number(chips[i].$3),
                    selected: _group == chips[i].$1,
                    onTap: () => _setGroup(chips[i].$1),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(18, 0, 6, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        l.numbersFound(list.length),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: MobileUi.muted, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    PopupMenuButton<_Sort>(
                      tooltip: l.sort,
                      initialValue: _sort,
                      onSelected: (v) => setState(() => _sort = v),
                      itemBuilder: (_) => [
                        PopupMenuItem(value: _Sort.newest, child: Text(l.sortNewest)),
                        PopupMenuItem(value: _Sort.oldest, child: Text(l.sortOldest)),
                        PopupMenuItem(value: _Sort.nameAz, child: Text(l.sortName)),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.all(10),
                        child: Icon(AppIcons.sortRounded, size: 20, color: MobileUi.blue),
                      ),
                    ),
                    TextButton(
                      onPressed: list.isEmpty
                          ? null
                          : () => store.setSelection(list.map((c) => c.id), !allSelected),
                      style: TextButton.styleFrom(foregroundColor: MobileUi.blue),
                      child: Text(
                        allSelected ? l.clearSelection : l.selectAll,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  color: MobileUi.blue,
                  onRefresh: store.refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(14, 2, 14, selected.isEmpty ? 100 : 120),
                    children: [
                      if (list.isEmpty) _empty(store),
                      for (var i = 0; i < shown.length; i++)
                        Padding(
                          key: ValueKey('m-${shown[i].id}-$_group'),
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _ContactCard(
                            contact: shown[i],
                            group: store.groupById(shown[i].groupId),
                            selected: selected.contains(shown[i].id),
                            selectionMode: selected.isNotEmpty,
                            onSelect: () => store.toggleSelect(shown[i].id),
                            onSend: () {
                              store
                                ..clearSelection()
                                ..toggleSelect(shown[i].id);
                              context.go('/send?to=selected');
                            },
                            onEdit: () => context.go('/numbers/${shown[i].id}'),
                            onDelete: () => _deleteOne(shown[i]),
                          ),
                        ).enterItem(context, i % _mobileChunk),
                      if (shown.length < list.length)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: AppButton(
                            label: l.loadMore(list.length - shown.length),
                            icon: AppIcons.expandMoreRounded,
                            variant: AppButtonVariant.soft,
                            size: AppButtonSize.lg,
                            expand: true,
                            onPressed: () => setState(() => _visible += _mobileChunk),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          PositionedDirectional(
            start: 14,
            end: 14,
            bottom: 30,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: selected.isEmpty
                  ? Align(
                      key: const ValueKey('fab'),
                      alignment: AlignmentDirectional.bottomEnd,
                      child: _Fab(onTap: () => context.go('/numbers/add')),
                    )
                  : _MobileSelectionBar(
                      key: const ValueKey('bar'),
                      count: selected.length,
                      onClear: store.clearSelection,
                      onSend: () => context.go('/send?to=selected'),
                      onDelete: _deleteSelected,
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TableRow extends StatefulWidget {
  const _TableRow({
    super.key,
    required this.contact,
    required this.group,
    required this.selected,
    required this.showDate,
    required this.onSelect,
    required this.onEdit,
    required this.onDelete,
  });

  final Contact contact;
  final Group? group;
  final bool selected;
  final bool showDate;
  final VoidCallback onSelect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<_TableRow> createState() => _TableRowState();
}

class _TableRowState extends State<_TableRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.contact;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onEdit,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 66,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: widget.selected
                ? AppColors.primaryTint
                : _hover
                ? const Color(0xFFF8FAFF)
                : Colors.white,
            border: Border(
              bottom: const BorderSide(color: AppColors.border),
              left: BorderSide(color: widget.selected ? AppColors.primary : Colors.transparent, width: 3),
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: Checkbox(value: widget.selected, onChanged: (_) => widget.onSelect()),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 4,
                child: Row(
                  children: [
                    InitialsAvatar(name: c.name, size: 38),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.bodyStrong),
                          if (c.note.isNotEmpty)
                            Text(
                              c.note,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppText.caption.copyWith(fontSize: 13),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(Phone.format(c.phone), style: AppText.mono.copyWith(fontWeight: FontWeight.w500)),
              ),
              Expanded(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: GroupBadge(group: widget.group),
                ),
              ),
              if (widget.showDate)
                Expanded(flex: 3, child: Text(Fmt.date(c.createdAt), style: AppText.bodyMuted.copyWith(fontSize: 15))),
              SizedBox(
                width: 100,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    AppIconButton(
                      icon: AppIcons.editOutlined,
                      tooltip: context.l10n.edit,
                      hoverColor: AppColors.primary,
                      onPressed: widget.onEdit,
                    ),
                    AppIconButton(
                      icon: AppIcons.deleteOutlineRounded,
                      tooltip: context.l10n.delete,
                      hoverColor: AppColors.danger,
                      onPressed: widget.onDelete,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One number. Tap to edit, tap the avatar (or long-press) to select.
class _ContactCard extends StatelessWidget {
  const _ContactCard({
    required this.contact,
    required this.group,
    required this.selected,
    required this.selectionMode,
    required this.onSelect,
    required this.onSend,
    required this.onEdit,
    required this.onDelete,
  });

  final Contact contact;
  final Group? group;
  final bool selected;
  final bool selectionMode;
  final VoidCallback onSelect;
  final VoidCallback onSend;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = contact;
    final l = context.l10n;
    final color = group?.color ?? MobileUi.blue;
    final words = c.name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final initials = words.take(2).map((w) => w.characters.first.toUpperCase()).join();
    // A contact saved without a name is named after its number.
    final named = RegExp(r'[^0-9+\- ]').hasMatch(c.name);

    PopupMenuItem<VoidCallback> item(IconData icon, String label, VoidCallback run, [Color color = MobileUi.ink]) =>
        PopupMenuItem(
          value: run,
          child: Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 10),
              Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w600, fontSize: 14)),
            ],
          ),
        );

    return MobileCard(
      selected: selected,
      onTap: selectionMode ? onSelect : onEdit,
      onLongPress: onSelect,
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 4, 10).resolve(Directionality.of(context)),
      child: Row(
        children: [
          Semantics(
            button: true,
            selected: selected,
            label: l.selectContact(c.name),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onSelect,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? MobileUi.blue : color.withValues(alpha: .11),
                  borderRadius: BorderRadius.circular(15),
                ),
                child: selected
                    ? const Icon(AppIcons.checkRounded, color: Colors.white, size: 21)
                    : named
                    ? Text(initials, style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w800))
                    : Icon(AppIcons.personRounded, color: color, size: 21),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: MobileUi.ink, fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Text(
                      Phone.format(c.phone),
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        color: MobileUi.muted,
                        fontSize: 12.5,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (group != null) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            group!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: color, fontSize: 10.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: l.navSend,
            onPressed: onSend,
            style: IconButton.styleFrom(backgroundColor: MobileUi.tint, minimumSize: const Size(40, 40)),
            icon: const Icon(AppIcons.sendRounded, size: 18, color: MobileUi.blue),
          ),
          PopupMenuButton<VoidCallback>(
            onSelected: (run) => run(),
            icon: const Icon(AppIcons.moreVertRounded, size: 20, color: MobileUi.muted),
            itemBuilder: (_) => [
              item(AppIcons.editOutlined, l.edit, onEdit),
              item(AppIcons.deleteOutlineRounded, l.delete, onDelete, AppColors.danger),
            ],
          ),
        ],
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({required this.count, required this.onClear, required this.onSend, required this.onDelete});
  final int count;
  final VoidCallback onClear;
  final VoidCallback onSend;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.primaryTint,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(999)),
            child: Text(
              context.l10n.selectedCount(count),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14.5),
            ),
          ).animate(key: ValueKey(count)).scaleXY(begin: .85, end: 1, duration: 300.ms, curve: Curves.easeOutBack),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onClear,
            child: Text(context.l10n.clearSelection, style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          const Spacer(),
          AppButton(
            label: context.l10n.sendSmsShort,
            icon: AppIcons.sendRounded,
            variant: AppButtonVariant.primary,
            size: AppButtonSize.sm,
            onPressed: onSend,
          ),
          const SizedBox(width: 10),
          AppButton(
            label: context.l10n.delete,
            icon: AppIcons.deleteOutlineRounded,
            variant: AppButtonVariant.dangerOutline,
            size: AppButtonSize.sm,
            onPressed: onDelete,
          ),
        ],
      ),
    ).animate().fadeIn(duration: 200.ms);
  }
}

class _MobileSelectionBar extends StatelessWidget {
  const _MobileSelectionBar({
    super.key,
    required this.count,
    required this.onClear,
    required this.onSend,
    required this.onDelete,
  });
  final int count;
  final VoidCallback onClear;
  final VoidCallback onSend;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 8, 8, 8),
      decoration: BoxDecoration(
        color: AppColors.text,
        borderRadius: BorderRadius.circular(18),
        boxShadow: AppShadows.floating,
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: context.l10n.clearSelection,
            onPressed: onClear,
            icon: const Icon(AppIcons.closeRounded, color: Colors.white),
          ),
          Expanded(
            child: Text(
              context.l10n.selectedCount(count),
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ),
          IconButton(
            tooltip: context.l10n.delete,
            onPressed: onDelete,
            icon: const Icon(AppIcons.deleteOutlineRounded, color: Color(0xFFFCA5A5)),
          ),
          const SizedBox(width: 4),
          AppButton(label: context.l10n.sendSmsShort, icon: AppIcons.sendRounded, onPressed: onSend),
        ],
      ),
    );
  }
}

class _Fab extends StatelessWidget {
  const _Fab({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        decoration: BoxDecoration(
          gradient: AppColors.brandGradient,
          borderRadius: BorderRadius.circular(18),
          boxShadow: AppShadows.glow(AppColors.primary, strength: .45),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(AppIcons.personAddAlt1Rounded, color: Colors.white),
            SizedBox(width: 10),
            Text(
              context.l10n.navAddNumber,
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ],
        ),
      ),
    ).animate(delay: 400.ms).scaleXY(begin: 0, end: 1, duration: 500.ms, curve: Curves.easeOutBack);
  }
}

class _Pager extends StatelessWidget {
  const _Pager({required this.page, required this.pages, required this.onPage});
  final int page;
  final int pages;
  final ValueChanged<int> onPage;

  @override
  Widget build(BuildContext context) {
    final items = <int>{0, pages - 1, page - 1, page, page + 1}.where((p) => p >= 0 && p < pages).toList()..sort();
    final widgets = <Widget>[];
    int? prev;
    for (final p in items) {
      if (prev != null && p - prev > 1) {
        widgets.add(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 4),
            child: Text('…', style: AppText.caption),
          ),
        );
      }
      widgets.add(_PageBtn(label: '${p + 1}', active: p == page, onTap: () => onPage(p)));
      prev = p;
    }
    return Row(
      children: [
        AppIconButton(
          icon: AppIcons.chevronLeftRounded,
          tooltip: context.l10n.prev,
          onPressed: page > 0 ? () => onPage(page - 1) : null,
          color: page > 0 ? AppColors.text : AppColors.disabledFg,
        ),
        ...widgets,
        AppIconButton(
          icon: AppIcons.chevronRightRounded,
          tooltip: context.l10n.next,
          onPressed: page < pages - 1 ? () => onPage(page + 1) : null,
          color: page < pages - 1 ? AppColors.text : AppColors.disabledFg,
        ),
      ],
    );
  }
}

class _PageBtn extends StatelessWidget {
  const _PageBtn({required this.label, required this.active, required this.onTap});
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          margin: const EdgeInsets.symmetric(horizontal: 3),
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? AppColors.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: active ? AppColors.primary : AppColors.border),
          ),
          child: Text(
            label,
            style: TextStyle(fontWeight: FontWeight.w700, color: active ? Colors.white : AppColors.text),
          ),
        ),
      ),
    );
  }
}
