import 'package:flutter/material.dart';
import '../providers/finance_provider.dart';
import '../theme/app_colors.dart';
import '../utils/currency_formatter.dart';

class BarChartWidget extends StatefulWidget {
  final List<DailySpendPoint> data;

  const BarChartWidget({super.key, required this.data});

  @override
  State<BarChartWidget> createState() => _BarChartWidgetState();
}

class _BarChartWidgetState extends State<BarChartWidget> {
  int? _selectedIndex;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: [
        SizedBox(
          height: 195,
          child: LayoutBuilder(builder: (context, constraints) {
            return Stack(
              children: [
                // Horizontal guideline lines
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 42),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(
                        4,
                        (index) => Container(
                          height: 1,
                          color: (isDark ? Colors.white : Colors.black)
                              .withValues(alpha: 0.05),
                        ),
                      ),
                    ),
                  ),
                ),
                // Bars
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(widget.data.length, (index) {
                    final item = widget.data[index];
                    final isSelected = _selectedIndex == index;
                    final isPeak = item.isPeak;

                    final barHeight = (item.percentage * 105).clamp(8.0, 105.0);

                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          _selectedIndex = _selectedIndex == index ? null : index;
                        });
                      },
                      child: Container(
                        width: constraints.maxWidth / 7.5,
                        color: Colors.transparent,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            // Tooltip / Amount text (shown if amount > 0 or selected)
                            AnimatedOpacity(
                              duration: const Duration(milliseconds: 200),
                              opacity: (item.amount > 0 || isSelected) ? 1.0 : 0.0,
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    CurrencyFormatter.formatCompact(item.amount),
                                    style: TextStyle(
                                      fontFamily: 'Plus Jakarta Sans',
                                      fontSize: 10.5,
                                      fontWeight: (isPeak || isSelected) ? FontWeight.w700 : FontWeight.w600,
                                      color: isPeak
                                          ? AppColors.primary
                                          : (isSelected
                                              ? (isDark ? AppColors.primaryFixedDim : AppColors.primary)
                                              : (isDark ? AppColors.onSurfaceVariantDark : AppColors.onSurfaceVariantLight)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // Bar
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 300),
                              width: 14,
                              height: barHeight,
                              decoration: BoxDecoration(
                                color: isPeak
                                    ? AppColors.primary
                                    : (isSelected
                                        ? AppColors.primaryFixedDim
                                        : (isDark
                                            ? AppColors.surfaceContainerHighestDark
                                            : AppColors.surfaceContainerHighestLight)),
                                borderRadius: const BorderRadius.vertical(
                                  top: Radius.circular(8),
                                ),
                                boxShadow: isPeak
                                    ? [
                                        BoxShadow(
                                          color: AppColors.primary.withValues(alpha: 0.35),
                                          blurRadius: 8,
                                          offset: const Offset(0, 4),
                                        )
                                      ]
                                    : null,
                              ),
                            ),
                            const SizedBox(height: 6),
                            // Day label
                            Text(
                              item.dayName,
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 11,
                                fontWeight: (isPeak || isSelected)
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: isPeak
                                    ? AppColors.primary
                                    : (isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight),
                              ),
                            ),
                            const SizedBox(height: 2),
                            // Date label
                            Text(
                              '${item.date.day}',
                              style: TextStyle(
                                fontFamily: 'Plus Jakarta Sans',
                                fontSize: 10,
                                fontWeight: (isPeak || isSelected)
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                                color: isPeak
                                    ? AppColors.primary.withValues(alpha: 0.85)
                                    : (isDark ? AppColors.onSurfaceVariantDark : AppColors.onSurfaceVariantLight),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }
}
