import 'package:flutter/material.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/l10n.dart';

class NavItem {
  const NavItem(this.label, this.icon, this.activeIcon, this.path);
  final String label;
  final IconData icon;
  final IconData activeIcon;
  final String path;
}

abstract final class Nav {
  static const dashboard = NavItem(
    'Dashboard',
    AppIcons.spaceDashboardOutlined,
    AppIcons.spaceDashboardRounded,
    '/dashboard',
  );
  static const numbers = NavItem('Database', AppIcons.contactsOutlined, AppIcons.contactsRounded, '/numbers');
  static const groups = NavItem('Groups', AppIcons.folderSharedOutlined, AppIcons.folderSharedRounded, '/groups');
  static const send = NavItem('Send SMS', AppIcons.sendOutlined, AppIcons.sendRounded, '/send');
  static const queue = NavItem('Sending Queue', AppIcons.trackChangesOutlined, AppIcons.trackChangesRounded, '/queue');
  static const reports = NavItem(
    'Reports',
    AppIcons.insertChartOutlinedRounded,
    AppIcons.insertChartRounded,
    '/reports',
  );
  static const gateway = NavItem('Gateway', AppIcons.phonelinkRingOutlined, AppIcons.phonelinkRingRounded, '/gateway');
  static const settings = NavItem('Settings', AppIcons.settingsOutlined, AppIcons.settingsRounded, '/settings');

  static const sections = <(String, List<NavItem>)>[
    ('MAIN', [dashboard, numbers, groups]),
    ('MESSAGING', [send, queue, reports]),
    ('SYSTEM', [gateway, settings]),
  ];

  static const all = [dashboard, numbers, groups, send, queue, reports, gateway, settings];

  static NavItem? match(String path) {
    for (final item in all) {
      if (path == item.path || path.startsWith('${item.path}/')) return item;
    }
    return null;
  }

  /// Title for the current location (used by top bars).
  static String titleFor(String path) {
    if (path == '/numbers/add') return 'Add Number';
    if (path == '/numbers/import') return 'Bulk Import';
    if (path.startsWith('/numbers/')) return 'Edit Number';
    return match(path)?.label ?? '';
  }

  /// Sub pages hide the bottom nav on mobile and show a back arrow.
  static bool isSubPage(String path) => path.startsWith('/numbers/');
}

/// Translated label for a navigation item.
String navLabel(AppLocalizations l, NavItem item) => switch (item.path) {
  '/dashboard' => l.navDashboard,
  '/numbers' => l.navDatabase,
  '/groups' => l.navGroups,
  '/send' => l.navSend,
  '/queue' => l.navQueue,
  '/reports' => l.navReports,
  '/gateway' => l.navGateway,
  '/settings' => l.navSettings,
  _ => item.label,
};

String navSectionLabel(AppLocalizations l, String section) => switch (section) {
  'MAIN' => l.navSectionMain,
  'MESSAGING' => l.navSectionMessaging,
  'SYSTEM' => l.navSectionSystem,
  _ => section,
};

/// Translated title for the current location (top bars).
String navTitle(AppLocalizations l, String path) {
  if (path == '/numbers/add') return l.navAddNumber;
  if (path == '/numbers/import') return l.navBulkImport;
  if (path.startsWith('/numbers/')) return l.navEditNumber;
  final item = Nav.match(path);
  return item == null ? '' : navLabel(l, item);
}
