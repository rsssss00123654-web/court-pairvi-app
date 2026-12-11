enum HandwritingBaseline {
  devanagari('ML Kit Devanagari'),
  latin('ML Kit Latin'),
  htrDevanagari('स्थानीय Hindi HTR'),
  htrLatin('स्थानीय English HTR');

  const HandwritingBaseline(this.label);
  final String label;
}

class HandwritingSample {
  final String text;
  final int inferenceMs;
  const HandwritingSample(this.text, this.inferenceMs);
}

/// Experimental, local-only measurement. Rates are edit errors divided by
/// reference length, not model confidence, and may exceed 100%.
class HandwritingMetrics {
  final int characterErrors, referenceCharacters, wordErrors, referenceWords;
  const HandwritingMetrics(this.characterErrors, this.referenceCharacters,
      this.wordErrors, this.referenceWords);
  double get cer => characterErrors / referenceCharacters;
  double get wer => wordErrors / referenceWords;
  static const maxCodeUnits = 4000;

  static String normalize(String text) =>
      text.trim().replaceAll(RegExp(r'\s+', unicode: true), ' ');

  static HandwritingMetrics compare(String reference, String recognized) {
    if (reference.length > maxCodeUnits || recognized.length > maxCodeUnits) {
      throw ArgumentError('Sample too long');
    }
    final ref = normalize(reference);
    final hyp = normalize(recognized);
    if (ref.isEmpty) throw ArgumentError('Reference is required');
    final rc = ref.runes.toList();
    final hc = hyp.runes.toList();
    final rw = ref.split(' ');
    final hw = hyp.isEmpty ? <String>[] : hyp.split(' ');
    return HandwritingMetrics(_distance(rc, hc), rc.length,
        _distance(rw, hw), rw.length);
  }

  // Two-row Levenshtein, bounded input; Unicode scalar values for CER,
  // whitespace-delimited words for WER. No case/digit/punctuation folding.
  static int _distance<T>(List<T> reference, List<T> observed) {
    var prev = List<int>.generate(observed.length + 1, (i) => i);
    var curr = List<int>.filled(observed.length + 1, 0);
    for (var i = 1; i <= reference.length; i++) {
      curr[0] = i;
      for (var j = 1; j <= observed.length; j++) {
        final deletion = prev[j] + 1;
        final insertion = curr[j - 1] + 1;
        final substitution = prev[j - 1] + (reference[i - 1] == observed[j - 1] ? 0 : 1);
        final min = deletion < insertion ? deletion : insertion;
        curr[j] = min < substitution ? min : substitution;
      }
      final swap = prev;
      prev = curr;
      curr = swap;
    }
    return prev.last;
  }
}
