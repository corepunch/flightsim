#!/usr/bin/env python3
"""Original short Driftline cues. No sampled recordings."""
from pathlib import Path
import array
import math
import random
import wave

ROOT = Path(__file__).resolve().parents[1] / "audio"
RATE = 22050
rng = random.Random(52)


def write(name, seconds, sample):
    ROOT.mkdir(parents=True, exist_ok=True)
    values = array.array("h", (int(max(-1, min(1, sample(i / RATE))) * 24000) for i in range(round(seconds * RATE))))
    with wave.open(str(ROOT / (name + ".wav")), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(values.tobytes())


def env(t, attack, release, length):
    return min(1.0, t / max(attack, 1e-4), max(0.0, (length - t) / max(release, 1e-4)))


write("footstep", 0.11, lambda t: (rng.uniform(-1, 1) * 0.35 + math.sin(math.tau * 78 * t) * 0.4) * math.exp(-t * 28))
write("airlock", 0.42, lambda t: (math.sin(math.tau * 180 * t) * 0.18 + rng.uniform(-1, 1) * 0.22) * env(t, 0.02, 0.12, 0.42)
      + math.sin(math.tau * 90 * t) * 0.25 * math.exp(-max(0, t - 0.22) * 18) * (t > 0.22))
write("trade", 0.16, lambda t: (math.sin(math.tau * 880 * t) * 0.28 + math.sin(math.tau * 1320 * t) * 0.16) * math.exp(-t * 14))
write("contract", 0.28, lambda t: math.sin(math.tau * (520 + 180 * t) * t) * 0.32 * env(t, 0.01, 0.1, 0.28))
write("shipyard", 0.2, lambda t: (rng.uniform(-1, 1) * 0.28 + math.sin(math.tau * 210 * t) * 0.22) * math.exp(-t * 16))
write("dock", 0.34, lambda t: math.sin(math.tau * 140 * t) * 0.3 * math.exp(-t * 8) + (math.sin(math.tau * 70 * t) * 0.35 * math.exp(-(t - 0.16) * 20) if t > 0.16 else 0))
write("scan", 0.36, lambda t: math.sin(math.tau * (640 + 420 * t) * t) * 0.26 * env(t, 0.01, 0.08, 0.36))
write("heat", 0.3, lambda t: math.sin(math.tau * 196 * t) * 0.34 * env(t, 0.01, 0.12, 0.3) + math.sin(math.tau * 247 * t) * 0.18 * (t > 0.12))
write("jettison", 0.26, lambda t: rng.uniform(-1, 1) * 0.3 * math.exp(-t * 9) + math.sin(math.tau * 110 * t) * 0.16 * math.exp(-t * 7))
write("radio", 0.18, lambda t: math.sin(math.tau * (740 + 220 * t) * t) * 0.22 * env(t, 0.005, 0.06, 0.18))
write("spray", 0.28, lambda t: rng.uniform(-1, 1) * 0.26 * env(t, 0.01, 0.1, 0.28) + math.sin(math.tau * 160 * t) * 0.12 * math.exp(-t * 10))
write("rank", 0.46, lambda t: (math.sin(math.tau * 523 * t) * 0.22 + math.sin(math.tau * 784 * t) * 0.16 + math.sin(math.tau * 1046 * t) * 0.1) * env(t, 0.01, 0.16, 0.46))
print("wrote", ROOT)
