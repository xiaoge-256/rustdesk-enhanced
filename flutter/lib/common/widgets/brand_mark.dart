import 'package:flutter/material.dart';

import '../../common.dart';

/// Compact RustDesk product mark used by the desktop and mobile shells.
class BrandMark extends StatelessWidget {
  final double size;
  final bool showWordmark;
  final bool showBadge;
  final bool light;

  const BrandMark({
    Key? key,
    this.size = 28,
    this.showWordmark = true,
    this.showBadge = false,
    this.light = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final isDark = light || Theme.of(context).brightness == Brightness.dark;
    final foreground = isDark ? Colors.white : MyTheme.brandInk;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        loadIcon(size),
        if (showWordmark)
          Padding(
            padding: EdgeInsets.only(left: size * 0.3),
            child: Text(
              'RustDesk',
              style: TextStyle(
                color: foreground,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
              ),
            ),
          ),
      ],
    );
  }
}
