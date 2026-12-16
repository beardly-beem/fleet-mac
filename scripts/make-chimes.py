#!/usr/bin/env python3
"""Makes Chloe's three notification chimes: square waves, a rising arpeggio each, soft and
under a second. Writes Resources/Sounds/chloe-<name>.caf. Run it again only to change them.

    python3 scripts/make-chimes.py
"""
import math
import os
import struct
import subprocess
import tempfile
import wave

RATE = 44100
VOLUME = 0.16  # soft: about -16 dB below full scale

# name: notes as (frequency in Hz, seconds). The last note rings out.
CHIMES = {
    "coin": [(987.77, 0.07), (1318.51, 0.34)],                   # B5, E6
    "rise": [(523.25, 0.08), (659.25, 0.08), (783.99, 0.32)],    # C5, E5, G5
    "level": [(783.99, 0.07), (1046.50, 0.07), (1318.51, 0.36)],  # G5, C6, E6
}

# A chime's loudness relative to VOLUME, where it differs. Rise plays about 3 dB softer.
GAIN = {"rise": 0.7}


def square(freq, seconds, last, gain):
    count = int(RATE * seconds)
    attack = int(RATE * 0.004)
    samples = []
    for i in range(count):
        phase = (i * freq / RATE) % 1.0
        value = 1.0 if phase < 0.5 else -1.0
        # A short attack and release keep the edges from clicking. The last note decays.
        envelope = min(1.0, i / attack) * min(1.0, (count - i) / attack)
        if last:
            envelope *= math.exp(-4.0 * i / count)
        samples.append(value * envelope * VOLUME * gain)
    return samples


def main():
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Resources", "Sounds")
    os.makedirs(root, exist_ok=True)
    for name, notes in CHIMES.items():
        samples = []
        for index, (freq, seconds) in enumerate(notes):
            samples += square(freq, seconds, index == len(notes) - 1, GAIN.get(name, 1.0))
        assert len(samples) / RATE < 1.0, name
        with tempfile.TemporaryDirectory() as tmp:
            wav = os.path.join(tmp, name + ".wav")
            with wave.open(wav, "wb") as out:
                out.setnchannels(1)
                out.setsampwidth(2)
                out.setframerate(RATE)
                out.writeframes(b"".join(struct.pack("<h", int(s * 32767)) for s in samples))
            caf = os.path.abspath(os.path.join(root, f"chloe-{name}.caf"))
            subprocess.run(["/usr/bin/afconvert", "-f", "caff", "-d", "LEI16", wav, caf], check=True)
            print(f"{caf}  {len(samples) / RATE:.2f} s")


if __name__ == "__main__":
    main()
