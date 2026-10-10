import 'package:flutter/material.dart';

const brandPink = Color(0xFFFF2E7E);
const brandPurple = Color(0xFF7C4DFF);
const brandGradient = LinearGradient(
  colors: [brandPink, brandPurple],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);
const panelColor = Color(0xFF16161D);
const surfaceColor = Color(0xFF1E1E27);

class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.dense = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.5 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: brandGradient,
          borderRadius: BorderRadius.circular(dense ? 8 : 14),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(dense ? 8 : 14),
            onTap: onPressed,
            child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: dense ? 14 : 22, vertical: dense ? 8 : 14),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (icon != null) ...[
                  Icon(icon, size: dense ? 16 : 20, color: Colors.white),
                  const SizedBox(width: 6),
                ],
                Text(label,
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: dense ? 13 : 16)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class GradientText extends StatelessWidget {
  const GradientText(this.text, {super.key, required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => ShaderMask(
        shaderCallback: (r) => brandGradient.createShader(r),
        blendMode: BlendMode.srcIn,
        child: Text(text, style: style),
      );
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      // Float above the editor's bottom toolbar instead of covering it.
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      duration: const Duration(seconds: 2),
    ));
}
