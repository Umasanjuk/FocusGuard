// ignore: deprecated_member_use
import 'package:flutter/material.dart';

class AppToggle extends StatelessWidget {
  const AppToggle({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.contentPadding,
  });
  final Widget title;
  final Widget? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;
  @override
  Widget build(BuildContext context) => SwitchListTile(
    title: title,
    subtitle: subtitle,
    value: value,
    onChanged: onChanged,
    contentPadding: contentPadding ?? EdgeInsets.zero,
  );
}
