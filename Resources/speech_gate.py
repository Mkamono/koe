"""Ignore isolated sound bursts before invoking the Japanese recognizer."""


def sustained(probabilities):
    # Three adjacent 32 ms windows reject isolated spikes but admit short replies.
    run = 0
    for p in probabilities:
        run = run + 1 if p >= 0.5 else 0
        if run >= 3:
            return True
    return False


class SpeechGate:
    def __init__(self, path):
        import mlx.core as mx
        from mlx_audio.vad import load
        with mx.stream(mx.cpu):
            self.model = load(str(path))
            self._detect(mx.zeros((8192,)))

    def _detect(self, samples):
        return sustained(self.model.predict_proba(samples, sample_rate=16000).tolist())

    def accepts(self, samples):
        import mlx.core as mx
        import numpy as np
        if samples.size < 4000:
            return False
        peak = np.max(np.abs(samples))
        if peak < 0.006:
            return False
        # Boost quiet voices only for detection. ASR receives the original signal.
        with mx.stream(mx.cpu):
            gain = min(6.0, 0.08 / float(peak)) if peak < 0.08 else 1.0
            first = samples[:16384]
            if self._detect(first * gain):
                return True
            # Keep context across the first-second boundary for late speech.
            return samples.size > first.size and self._detect(samples * gain)


def unstable_preview(text):
    # Truncated audio can make the decoder loop on its last syllables.
    # Skip just this preview. Never delete repetitions from the final text.
    tail = text.rstrip("。、！？.,!?")
    return any(len(tail) >= 4 * width and tail.endswith(tail[-width:] * 4)
               for width in range(1, 9))
