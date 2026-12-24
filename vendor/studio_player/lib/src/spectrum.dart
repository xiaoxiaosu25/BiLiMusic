import 'dart:math' as math;
import 'dart:typed_data';

/// Analysis of samples supplied by the host's existing playback output.
/// No decoder, recorder, clock, UI or synthetic samples are created here.
class PcmSpectrum {
  PcmSpectrum(List<double> samples, this.sampleRate, {this.bands = 48}) {
    if (sampleRate <= 0 || bands < 1 || bands > 128 || samples.length < 256) {
      throw ArgumentError('Invalid PCM spectrum input');
    }
    var size = 256;
    while (size * 2 <= samples.length && size < 4096) {
      size *= 2;
    }
    final real = Float64List(size), imaginary = Float64List(size);
    var energy = 0.0;
    for (var i = 0; i < size; i++) {
      final sample = samples[samples.length - size + i];
      if (!sample.isFinite) throw ArgumentError('PCM must be finite');
      energy += sample * sample;
      real[i] = sample * .5 * (1 - math.cos(2 * math.pi * i / (size - 1)));
    }
    rms = math.sqrt(energy / size);
    for (var i = 1, j = 0; i < size; i++) {
      var bit = size >> 1;
      for (; (j & bit) != 0; bit >>= 1) {
        j ^= bit;
      }
      j ^= bit;
      if (i < j) {
        final value = real[i];
        real[i] = real[j];
        real[j] = value;
      }
    }
    for (var width = 2; width <= size; width <<= 1) {
      for (var start = 0; start < size; start += width) {
        for (var k = 0; k < width ~/ 2; k++) {
          final angle = -2 * math.pi * k / width;
          final cosine = math.cos(angle), sine = math.sin(angle);
          final a = start + k, b = a + width ~/ 2;
          final r = real[b] * cosine - imaginary[b] * sine;
          final im = real[b] * sine + imaginary[b] * cosine;
          real[b] = real[a] - r;
          imaginary[b] = imaginary[a] - im;
          real[a] += r;
          imaginary[a] += im;
        }
      }
    }
    magnitudes = List.generate(
      size ~/ 2,
      (i) =>
          math.sqrt(real[i] * real[i] + imaginary[i] * imaginary[i]) * 4 / size,
    );
    var peak = 1;
    for (var i = 2; i < magnitudes.length; i++) {
      if (magnitudes[i] > magnitudes[peak]) peak = i;
    }
    dominantHz = peak * sampleRate / size;
    final upper = math.min(16000.0, sampleRate / 2);
    levels = List.generate(bands, (band) {
      final low = 40 * math.pow(upper / 40, band / bands);
      final high = 40 * math.pow(upper / 40, (band + 1) / bands);
      final first = (low * size / sampleRate).floor().clamp(
        1,
        magnitudes.length - 1,
      );
      final last = (high * size / sampleRate).ceil().clamp(
        first + 1,
        magnitudes.length,
      );
      var amplitude = 0.0;
      for (var i = first; i < last; i++) {
        amplitude = math.max(amplitude, magnitudes[i]);
      }
      final db = 20 * math.log(math.max(amplitude, 0.0000001)) / math.ln10;
      return ((db + 72) / 60).clamp(0.0, 1.0);
    });
  }
  final int sampleRate, bands;
  late final double rms, dominantHz;
  late final List<double> magnitudes, levels;
}
