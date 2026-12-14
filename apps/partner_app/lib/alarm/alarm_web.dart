import 'dart:js_interop';

@JS('AudioContext')
extension type _AudioContext._(JSObject _) implements JSObject {
  external factory _AudioContext();
  external double get currentTime;
  external JSObject get destination;
  external _Oscillator createOscillator();
  external JSPromise<JSAny?> resume();
}

extension type _Oscillator._(JSObject _) implements JSObject {
  external _Param get frequency;
  external void connect(JSObject target);
  external void start(double when);
  external void stop(double when);
}

extension type _Param._(JSObject _) implements JSObject {
  external set value(double v);
}

_AudioContext? _context;

/// Hai tiếng bíp. Trình duyệt chỉ cho phát sau khi người dùng đã bấm vào trang.
void playAlarm() {
  final context = _context ??= _AudioContext();
  context.resume();
  final now = context.currentTime;
  for (final (delay, hz) in [(0.0, 880.0), (0.25, 1175.0)]) {
    final tone = context.createOscillator()
      ..frequency.value = hz
      ..connect(context.destination);
    tone
      ..start(now + delay)
      ..stop(now + delay + 0.18);
  }
}
