// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_dimensions.dart';
import '../../core/theme/app_motion.dart';

class AppNavigationBar extends StatelessWidget {
  const AppNavigationBar({
    super.key,
    required this.index,
    required this.onSelect,
  });
  final int index;
  final ValueChanged<int> onSelect;
  static const items = [
    (Icons.wb_twilight_outlined, 'Today'),
    (Icons.timelapse_rounded, 'Focus'),
    (Icons.tune, 'Limits'),
    (Icons.bar_chart_rounded, 'Insights'),
    (Icons.person_outline, 'Profile'),
  ];
  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Material(
      color: c.surface,
      child: SafeArea(
        top: false,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: c.highest)),
          ),
          child: Row(
            children: [
              for (final (i, item) in items.indexed)
                Expanded(
                  child: Semantics(
                    selected: index == i,
                    button: true,
                    label: item.$2,
                    onTap: () => onSelect(i),
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => onSelect(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppDimensions.xs,
                          horizontal: 2,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedContainer(
                              duration: AppMotion.duration(
                                context,
                                AppMotion.navigation,
                              ),
                              curve: AppMotion.settle,
                              width: 52,
                              height: 32,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                color: i == index
                                    ? c.secondaryContainer
                                    : Colors.transparent,
                              ),
                              child: Icon(
                                item.$1,
                                color: i == index
                                    ? c.onSecondaryContainer
                                    : c.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 4),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                item.$2,
                                maxLines: 1,
                                softWrap: false,
                                style: Theme.of(context).textTheme.labelMedium!
                                    .copyWith(
                                      color: i == index
                                          ? c.primary
                                          : c.textSecondary,
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
