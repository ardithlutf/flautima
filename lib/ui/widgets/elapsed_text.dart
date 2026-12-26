import 'dart:async';

import 'package:flutter/material.dart';

/// Text redrawn once a second, for running times. Only this text rebuilds.
class ElapsedText extends StatefulWidget {
  const ElapsedText(this.text, {super.key, this.style});

  final String Function() text;
  final TextStyle? style;

  @override
  State<ElapsedText> createState() => _ElapsedTextState();
}

class _ElapsedTextState extends State<ElapsedText> {
  late final Timer _clock =
      Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _clock;
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Text(widget.text(), overflow: TextOverflow.ellipsis, style: widget.style);
}
