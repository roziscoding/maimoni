import 'package:flutter/material.dart';

import '../routes.dart';
import 'months_screen.dart';
import 'template_screen.dart';
import 'today_screen.dart';

/// The signed in app: one screen per [AppTab] under a bottom bar. Months and the history open as
/// pages above it.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  /// Tabs opened so far. A tab is built on its first visit and kept from then on.
  final _visited = <AppTab>{};

  Widget _screen(AppTab tab) {
    if (!_visited.contains(tab)) return const SizedBox();
    return switch (tab) {
      AppTab.today => const TodayScreen(),
      AppTab.months => const MonthsScreen(),
      AppTab.template => const TemplateScreen(),
    };
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: shellTab,
      builder: (context, current, _) {
        _visited.add(current);
        return IndexedStack(
          index: current.index,
          children: [for (final tab in AppTab.values) _screen(tab)],
        );
      },
    );
  }
}
