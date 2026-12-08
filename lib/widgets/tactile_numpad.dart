import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_colors.dart';

class TactileNumpad extends StatelessWidget {
  final Function(String) onDigitPressed;
  final VoidCallback onDeletePressed;

  const TactileNumpad({
    super.key,
    required this.onDigitPressed,
    required this.onDeletePressed,
  });

  Widget _buildKey(
    BuildContext context, {
    required String label,
    IconData? icon,
    VoidCallback? onTap,
    bool isAction = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final baseColor = isDark
        ? (isAction ? const Color(0xFF3F1D24) : AppColors.surfaceContainerDark)
        : (isAction ? const Color(0xFFFFECEB) : const Color(0xFFF1F5F9));
    final borderColor = isDark
        ? (isAction ? const Color(0xFF652B35) : const Color(0xFF334155))
        : (isAction ? const Color(0xFFFFD1CF) : const Color(0xFFE2E8F0));
    final textColor = isDark ? AppColors.onSurfaceDark : AppColors.onSurfaceLight;
    final iconColor = isDark
        ? (isAction ? AppColors.tertiaryFixedDim : textColor)
        : (isAction ? AppColors.tertiary : textColor);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          if (onTap != null) {
            onTap();
          } else {
            onDigitPressed(label);
          }
        },
        borderRadius: BorderRadius.circular(12),
        splashColor: AppColors.primary.withValues(alpha: 0.2),
        highlightColor: AppColors.primary.withValues(alpha: 0.1),
        child: Ink(
          height: 48,
          decoration: BoxDecoration(
            color: baseColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor, width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.03),
                blurRadius: 2,
                offset: const Offset(0, 1),
              )
            ],
          ),
          child: Center(
            child: icon != null
                ? Icon(
                    icon,
                    size: 22,
                    color: iconColor,
                  )
                : Text(
                    label,
                    style: TextStyle(
                      fontFamily: 'Plus Jakarta Sans',
                      fontSize: label == '000' ? 16 : 22,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).cardTheme.color,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF334155)
              : const Color(0xFFE2E8F0),
          width: 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: _buildKey(context, label: '1')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '2')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '3')),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _buildKey(context, label: '4')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '5')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '6')),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _buildKey(context, label: '7')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '8')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '9')),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _buildKey(context, label: '000')),
              const SizedBox(width: 8),
              Expanded(child: _buildKey(context, label: '0')),
              const SizedBox(width: 8),
              Expanded(
                child: _buildKey(
                  context,
                  label: '',
                  icon: Icons.backspace_outlined,
                  isAction: true,
                  onTap: onDeletePressed,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
