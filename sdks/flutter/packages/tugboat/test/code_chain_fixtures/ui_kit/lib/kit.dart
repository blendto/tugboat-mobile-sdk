// An in-repo UI kit (a path package): composite widgets that create more
// widgets than the app that uses them.
import 'package:flutter/material.dart';

class KitButton extends StatelessWidget {
  const KitButton({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: Align(
        child: DecoratedBox(
          decoration: const BoxDecoration(),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 10),
              child: SizedBox(
                width: 200,
                child: Opacity(
                  opacity: 1,
                  child: FilledButton(onPressed: () {}, child: Text(label)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class KitSplash extends StatelessWidget {
  const KitSplash({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(child: KitButton(label: 'Buy')),
    );
  }
}
