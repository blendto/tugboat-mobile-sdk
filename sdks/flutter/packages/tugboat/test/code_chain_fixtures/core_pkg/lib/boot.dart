// A bootstrap package: wraps the real app in a couple of widgets of its own.
import 'package:flutter/material.dart';

Widget bootstrap(Widget app) => Padding(
  padding: EdgeInsets.zero,
  child: ColoredBox(color: const Color(0x00000000), child: app),
);
