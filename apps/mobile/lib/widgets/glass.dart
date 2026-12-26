import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.sheet = false, this.interactive = false, this.tint});

  final Widget child;
  final bool sheet;
  final bool interactive;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final native = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final contrast = MediaQuery.highContrastOf(context);
    final radius = sheet ? const BorderRadius.vertical(top: Radius.circular(32)) : BorderRadius.circular(100);
    final base = sheet ? palette.bg : palette.bgAccented;

    return ClipRRect(
      borderRadius: radius,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: native
                  ? UiKitView(
                      key: ValueKey((dark, sheet, tint, interactive)),
                      viewType: 'maimoni/glass',
                      creationParamsCodec: const StandardMessageCodec(),
                      creationParams: {
                        'dark': dark,
                        'sheet': sheet,
                        'interactive': interactive,
                        'tint': tint?.toARGB32(),
                      },
                    )
                  : BackdropFilter(
                      enabled: !contrast && tint == null,
                      filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          color: tint ?? base.withValues(alpha: contrast ? 1 : (sheet ? 0.64 : 0.42)),
                          border: Border.all(color: palette.bgInverted.withValues(alpha: 0.22)),
                        ),
                      ),
                    ),
            ),
          ),
          Material(type: MaterialType.transparency, child: child),
        ],
      ),
    );
  }
}
