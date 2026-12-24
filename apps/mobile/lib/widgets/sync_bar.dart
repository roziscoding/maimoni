import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../data/account_repository.dart';
import '../format.dart';
import '../screens/conflicts_screen.dart';
import '../theme.dart';

/// Over the bottom bar, only when there is something to tell: edits waiting for a connection, and
/// edits that lost to the server, which open [ConflictsScreen].
class SyncBar extends StatelessWidget {
  const SyncBar({super.key});

  @override
  Widget build(BuildContext context) {
    final account = AccountRepository.instance;
    return ListenableBuilder(
      listenable: account,
      builder: (context, _) {
        final palette = context.palette;
        final AccountRepository(:pending, :conflicts, :stalled) = account;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (stalled)
              _Line(
                icon: LucideIcons.cloudOff,
                color: palette.muted,
                label: '$pending ${plural(pending, 'alteração não enviada', 'alterações não enviadas')}',
              ),
            if (conflicts > 0)
              _Line(
                icon: LucideIcons.triangleAlert,
                color: palette.warning,
                label: '$conflicts ${plural(conflicts, 'alteração para revisar', 'alterações para revisar')}',
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ConflictsScreen())),
              ),
          ],
        );
      },
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.color, required this.label, this.onTap});

  final IconData icon;
  final Color color;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color.withValues(alpha: 0.1),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: color))),
              if (onTap != null) Icon(LucideIcons.chevronRight, size: 16, color: color),
            ],
          ),
        ),
      ),
    );
  }
}
