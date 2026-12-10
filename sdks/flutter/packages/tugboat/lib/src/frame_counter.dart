import 'package:flutter/scheduler.dart';

/// The number of frames the scheduler has drawn since the counter was first
/// read: a persistent frame callback adds one per frame.
///
/// A capture reads it when it computes its masks and again after it awaits
/// pixels that are read outside the Dart frame (the native CPU backend). A
/// different value means a frame was drawn in between, so the pixels may not
/// be the frame the masks were computed for.
int tugboatFramesDrawn() {
  final binding = SchedulerBinding.instance;
  if (!identical(binding, _countedBinding)) {
    _countedBinding = binding;
    binding.addPersistentFrameCallback((_) => _framesDrawn++);
  }
  return _framesDrawn;
}

SchedulerBinding? _countedBinding;
var _framesDrawn = 0;
