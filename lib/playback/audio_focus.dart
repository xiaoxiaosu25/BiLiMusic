import 'dart:async';

enum AudioFocusInterruption { loss, transientPause, duck }

class AudioFocusInterruptionEvent {
  const AudioFocusInterruptionEvent({required this.began, required this.type});

  final bool began;
  final AudioFocusInterruption type;
}

abstract interface class AudioFocusClient {
  Future<bool> requestFocus();
  Future<void> abandonFocus();
  Stream<AudioFocusInterruptionEvent> get interruptions;
  Stream<void> get becomingNoisy;
  Future<void> dispose();
}
