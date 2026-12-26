import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../routes.dart';
import '../theme.dart';
import 'glass.dart';
import 'sync_bar.dart';

const _destinations = {
  AppTab.today: (label: 'Hoje', icon: LucideIcons.wallet),
  AppTab.months: (label: 'Meses', icon: LucideIcons.calendar),
  AppTab.template: (label: 'Template', icon: LucideIcons.layoutTemplate),
};

class TabScaffold extends StatelessWidget {
  const TabScaffold({
    super.key,
    required this.tab,
    required this.actionLabel,
    required this.onAdd,
    required this.body,
    this.subtitle,
    this.extra,
  });

  final AppTab tab;
  final String actionLabel;
  final VoidCallback? onAdd;
  final Widget body;
  final String? subtitle;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      extendBody: true,
      appBar: AppBar(
        toolbarHeight: 80,
        titleSpacing: 20,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_destinations[tab]!.label, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700, letterSpacing: -1)),
            if (subtitle != null)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(subtitle!, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w400, color: palette.muted)),
              ),
          ],
        ),
        actions: [
          if (tab != AppTab.today && extra != null) extra!,
          Glass(
            interactive: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (tab == AppTab.today && extra != null) extra!,
                IconButton(
                  tooltip: 'Ajustes',
                  icon: const Icon(LucideIcons.settings, size: 20),
                  color: palette.highlighted,
                  onPressed: () => openSettings(Navigator.of(context)),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
        ],
      ),
      body: body,
      bottomNavigationBar: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColoredBox(color: palette.bg, child: const SyncBar()),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Glass(
                      child: Padding(
                        padding: const EdgeInsets.all(5),
                        child: Row(
                          children: [
                            for (final destination in AppTab.values)
                              Expanded(child: _Destination(tab: destination, selected: tab == destination)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (onAdd != null) ...[
                    const SizedBox(width: 8),
                    Glass(
                      interactive: true,
                      tint: Palette.yellow,
                      child: IconButton(
                        tooltip: actionLabel,
                        onPressed: onAdd,
                        style: IconButton.styleFrom(fixedSize: const Size.square(58), foregroundColor: Neutral.n950),
                        icon: const Icon(LucideIcons.plus, size: 28),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Destination extends StatelessWidget {
  const _Destination({required this.tab, required this.selected});

  final AppTab tab;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = selected ? palette.accent : palette.highlighted;
    final destination = _destinations[tab]!;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: () => shellTab.value = tab,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
          decoration: selected
              ? ShapeDecoration(
                  color: palette.bgInverted.withValues(alpha: 0.10),
                  shape: StadiumBorder(side: BorderSide(color: palette.bgInverted.withValues(alpha: 0.12))),
                )
              : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(destination.icon, size: 21, color: color),
              const SizedBox(height: 3),
              FittedBox(child: Text(destination.label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color))),
            ],
          ),
        ),
      ),
    );
  }
}
