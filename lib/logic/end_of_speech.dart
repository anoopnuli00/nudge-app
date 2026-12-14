/// Decides when someone has finished talking. Speech engines (iOS especially)
/// keep sending partial results long after the person stops, so the plugin's
/// own pause timer rarely fires. This watches for the words to stop
/// *changing* instead.
class EndOfSpeech {
  /// Silence after the last new word before stopping.
  final Duration afterSpeech;

  /// How long to wait for the first word before giving up.
  final Duration beforeSpeech;

  final DateTime started;
  DateTime? _lastChange;
  String _words = '';

  EndOfSpeech({required this.afterSpeech, required this.beforeSpeech, required DateTime now}) : started = now;

  /// True once any words have been heard.
  bool get heard => _lastChange != null;

  /// Feed every recognised result. Repeats of the same words don't count as
  /// speech.
  void onWords(String words, DateTime now) {
    final w = words.trim();
    if (w.isEmpty || w == _words) return;
    _words = w;
    _lastChange = now;
  }

  bool shouldStop(DateTime now) {
    final last = _lastChange;
    if (last == null) return now.difference(started) >= beforeSpeech;
    return now.difference(last) >= afterSpeech;
  }
}
